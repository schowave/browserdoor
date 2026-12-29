import AppKit
import BrowserdoorCore
import SwiftUI

/// The picker on screen as it is after the last input; nil while it is closed.
@MainActor @Observable
final class PickerModel {
    var session: PickerSession?
    /// The apps the links came from, without repeats.
    var openers: [Opener] = []
    /// The app each link came from, if known; the first one for a link that came twice.
    private var linkOpeners: [URL: Opener] = [:]

    /// `links` arrived from `new`, by index.
    func add(_ links: [URL], from new: [Opener?]) {
        for (link, opener) in zip(links, new) where linkOpeners[link] == nil {
            linkOpeners[link] = opener
        }
        for opener in new.compactMap(\.self) where !openers.contains(where: { $0.bundleIds == opener.bundleIds && $0.name == opener.name }) {
            openers.append(opener)
        }
    }

    func reset() {
        openers = []
        linkOpeners = [:]
    }

    /// The session's links in runs that came from the same app, in order, so they can arrive again
    /// as they did.
    var linksByOpener: [(links: [URL], opener: Opener?)] {
        var runs: [(links: [URL], opener: Opener?)] = []
        for link in session?.links ?? [] {
            let opener = linkOpeners[link]
            if let last = runs.indices.last, runs[last].opener == opener {
                runs[last].links.append(link)
            } else {
                runs.append(([link], opener))
            }
        }
        return runs
    }
}

/// Borderless floating panel that receives keys without activating other windows of the app.
final class PickerPanel: NSPanel {
    var keyHandler: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool {
        true
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, keyHandler?(event) == true {
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
final class PickerController: NSObject, NSWindowDelegate {
    private let model = PickerModel()
    private var panel: PickerPanel?
    /// Links that the rules send to one target, waiting for more (`hold`).
    private var direct = DirectOpen()

    /// Whether the picker is open, waiting for the user to choose.
    var isShowing: Bool {
        panel?.isVisible == true
    }

    /// Whether quitting now would lose links: the picker is open, or links wait to open directly.
    var isBusy: Bool {
        isShowing || direct.held != nil
    }

    /// Resolves all icons once so slow work (extracting Zen's icons) starts before the first link.
    func prewarm() {
        let state = TargetCatalog(environment: SystemEnvironment.forDiscovery()).load()
        BrowserDataAccess.note(state)
        for entry in state.pickerEntries {
            _ = IconProvider.shared.icon(for: entry.target)
        }
    }

    /// Shows the picker for `urls`, or adds them to the picker that is already open. Links that
    /// the rules all send to one target open there instead, without the picker (SPEC 4.1).
    /// `opener` is the app the links came from, if known.
    func show(urls: [URL], from opener: Opener? = nil) {
        guard !urls.isEmpty else { return }
        if let panel, panel.isVisible, model.session != nil {
            model.session?.add(urls, from: opener)
            model.add(urls, from: Array(repeating: opener, count: urls.count))
            resize(panel)
            return
        }

        // Discovery runs every time the picker opens, so new Zen spaces and profiles show up; links
        // that join held ones are matched against the catalog those were.
        let links: [URL], openers: [Opener?], catalog: CatalogState
        switch direct.arrive(urls, from: opener, discover: {
            let state = TargetCatalog(environment: SystemEnvironment.forDiscovery()).load()
            BrowserDataAccess.note(state)
            return state
        }) {
        case let .hold(number):
            hold(number)
            return
        case let .picker(pickerLinks, pickerOpeners, pickerCatalog):
            (links, openers, catalog) = (pickerLinks, pickerOpeners, pickerCatalog)
            model.reset()
            model.add(links, from: openers)
        }

        model.session = PickerSession(links: links, catalog: catalog, openers: openers, pointer: NSEvent.mouseLocation)

        let panel = panel ?? makePanel()
        self.panel = panel
        resize(panel)
        position(panel)
        panel.makeKeyAndOrderFront(nil)
    }

    /// Opens the held links in their target once no more links have come for `DirectOpen.window`.
    /// Links sent together arrive one at a time, and a picker shown for the next one would close as
    /// soon as the browser takes the focus, losing its links.
    private func hold(_ number: UInt64) {
        Task { [weak self] in
            try? await Task.sleep(for: DirectOpen.window)
            guard let self, let held = direct.expire(number) else { return }
            log.notice("opening \(held.links.count) link(s) in \(held.target.id, privacy: .public) without the picker")
            // As after a choice in the picker (`close`): Browserdoor doesn't stay active without a window.
            if NSApp.isActive {
                NSApp.hide(nil)
            }
            Links.opener.open(held.links, in: held.target)
        }
    }

    /// Browserdoor quits: links waiting for `hold` open now instead of being lost.
    /// - Returns: whether links were opened, so quitting can give LaunchServices a moment.
    func flush() -> Bool {
        guard let held = direct.flush() else { return false }
        Links.opener.open(held.links, in: held.target)
        return true
    }

    /// Feeds input to the session and performs the resulting effects. False: not the picker's.
    @discardableResult
    private func handle(_ input: PickerInput) -> Bool {
        guard var session = model.session, let effects = session.handle(input) else { return false }
        if session != model.session {
            model.session = session
            if let panel {
                // A notice may have appeared; SwiftUI lays it out by the next turn of the run loop.
                DispatchQueue.main.async { [weak self] in
                    if panel.isVisible {
                        self?.resize(panel)
                    }
                }
            }
        }
        let opensSettings = effects.contains(.openSettings)
        for effect in effects {
            switch effect {
            case .close:
                // The settings window takes the focus; otherwise it goes back where the click came from.
                close(returnFocus: !opensSettings)
            case .openSettings:
                SettingsWindowController.shared.show(tab: .targets)
            case let .open(links, target, privately):
                Links.opener.open(links, in: target, privately: privately)
            case let .addRule(host, target):
                addRule(host: host, target: target)
            case let .copy(text):
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
        return true
    }

    /// "Always open … here": saves the rule. The link is already open, so a failure only needs saying.
    private func addRule(host: String, target: Target) {
        do {
            try TargetCatalog(environment: SystemEnvironment.forDiscovery()).addRule(host: host, target: target.id)
            NotificationCenter.default.post(name: SettingsModel.configChanged, object: nil)
        } catch {
            log.error("adding a rule: \(error.localizedDescription, privacy: .public)")
            let alert = NSAlert()
            alert.messageText = L("Couldn't save the rule for %@", host)
            alert.informativeText = error.localizedDescription
            NSApp.activate()
            alert.runModal()
        }
    }

    private func makePanel() -> PickerPanel {
        let panel = PickerPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.keyHandler = { [weak self] event in
            // A ⌘ shortcut held down acts once: ⌘D would switch back and forth.
            if event.isARepeat, event.modifierFlags.contains(.command) {
                return true
            }
            return self?.handle(.key(
                keyCode: event.keyCode,
                characters: event.charactersIgnoringModifiers,
                modifiers: Self.modifiers(event.modifierFlags)
            )) ?? false
        }
        panel.contentView = NSHostingView(rootView: PickerView(
            model: model,
            onInput: { [weak self] input in self?.handle(input) },
            onAskAgain: { [weak self] in
                // The links come back once macOS's questions are answered, each with the app it
                // came from, so the rules decide as they would have.
                let runs = self?.model.linksByOpener ?? []
                self?.close(returnFocus: false)
                BrowserDataAccess.askAgain {
                    for run in runs {
                        self?.show(urls: run.links, from: run.opener)
                    }
                }
            }
        ))
        return panel
    }

    private func resize(_ panel: NSPanel) {
        guard let content = panel.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let visible = (panel.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        panel.setFrame(PickerPlacement.resized(panel.frame, to: content.fittingSize, visible: visible), display: true)
    }

    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        panel.setFrameOrigin(PickerPlacement.origin(mouse: mouse, size: panel.frame.size, visible: screen?.visibleFrame ?? .zero))
    }

    private static func modifiers(_ flags: NSEvent.ModifierFlags) -> KeyModifiers {
        var result: KeyModifiers = []
        if flags.contains(.command) {
            result.insert(.command)
        }
        if flags.contains(.control) {
            result.insert(.control)
        }
        if flags.contains(.option) {
            result.insert(.option)
        }
        if flags.contains(.shift) {
            result.insert(.shift)
        }
        if !flags.isDisjoint(with: [.capsLock, .function, .numericPad, .help]) {
            result.insert(.ignorable)
        }
        return result
    }

    private func close(returnFocus: Bool = true) {
        panel?.orderOut(nil)
        model.session = nil
        if returnFocus, NSApp.isActive {
            NSApp.hide(nil)
        }
    }

    func windowDidResignKey(_: Notification) {
        if panel?.isVisible == true {
            handle(.lostFocus)
        }
    }
}

struct PickerView: View {
    @Bindable var model: PickerModel
    var onInput: (PickerInput) -> Void
    /// The notice about refused browser data was clicked.
    var onAskAgain: () -> Void = {}

    var body: some View {
        if let session = model.session {
            content(session)
        }
    }

    private func content(_ session: PickerSession) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            PickerHeader(session: session, onInput: onInput)
            if !model.openers.isEmpty {
                // Where the links came from, with the bundle IDs a rule can name in the tooltip.
                Text(L("from %@", model.openers.map(\.name).joined(separator: ", ")))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 4)
                    .help(model.openers.map(\.details).joined(separator: "\n"))
            }
            Divider()
            if session.entries.isEmpty {
                EmptyPicker(onInput: onInput)
            } else {
                rows(session)
            }
            if let host = session.alwaysHost, !session.entries.isEmpty {
                // Any later choice in this picker makes the rule; it can be removed under Settings → Rules.
                Toggle(isOn: Binding(get: { session.always }, set: { _ in onInput(.alwaysButton) })) {
                    Text(L("Always open %@ in the target I pick", host))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .focusable(false)
                .padding(.horizontal, 4)
                .help(L("Makes a rule (⌘D); you can change or remove it in the settings under Rules."))
            }
            if let label = session.withoutPrivateWindow {
                Text(L("Browserdoor can't open a private window in %@.", label))
                    .font(.caption).foregroundStyle(.orange).padding(.horizontal, 4)
            } else if session.entries.contains(where: \.target.opensPrivately) {
                Text(L("Hold ⌥ to open in a private window"))
                    .font(.caption).foregroundStyle(.tertiary).padding(.horizontal, 4)
            }
            if session.configIsUnreadable {
                Text(L("config.json is invalid; using defaults")).font(.caption).foregroundStyle(.orange)
            }
            if session.zenOverride {
                // Opens the settings on the Targets pane, which can fix that (SPEC 3.1).
                Button { onInput(.settingsButton) } label: {
                    Text(L("Zen sends links elsewhere, not to the space you pick. Fix in Settings…"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
            }
            if !session.browsersWithoutAccess.isEmpty {
                // Has macOS ask again (SPEC 3.7).
                Button { onAskAgain() } label: {
                    Text(L("No access to the profiles of %@. Ask Again…",
                           ListFormatter.localizedString(byJoining: session.browsersWithoutAccess)))
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .frame(width: 320)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator))
    }

    private func rows(_ session: PickerSession) -> some View {
        VStack(spacing: 2) {
            ForEach(Array(session.entries.enumerated()), id: \.element.id) { index, entry in
                RowView(
                    entry: entry,
                    badge: session.badges[entry.id],
                    selected: index == session.selection,
                    isDefault: index == session.defaultRow,
                    onPick: { onInput(.click(row: index, privately: NSEvent.modifierFlags.contains(.option))) },
                    onAccessibilityPick: { onInput(.click(row: index, privately: $0)) }
                )
                .onContinuousHover { phase in
                    if case .active = phase {
                        onInput(.hover(row: index, pointer: NSEvent.mouseLocation))
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Targets"))
    }
}

/// The link(s) waiting: host in bold, the rest in gray; and the copy button.
private struct PickerHeader: View {
    var session: PickerSession
    var onInput: (PickerInput) -> Void

    private static let home = FileManager.default.homeDirectoryForCurrentUser

    var body: some View {
        // A Safe Link shows where it leads (SPEC 4.3); the tooltip says that it opens as it came.
        let displays = session.links.map { LinkDisplay(SafeLinks.destination(of: $0), home: Self.home) }
        let lines = zip(session.links, displays).map { link, display in
            SafeLinks.isWrapped(link) ? L("%@ (opens through Microsoft Safe Links)", display.line) : display.line
        }
        HStack(spacing: 6) {
            Group {
                if displays.count == 1, let link = displays.first {
                    // The host gets the room first and, if it doesn't fit, loses its middle, so
                    // the end that says where the link goes (…attacker.ru) stays visible.
                    HStack(spacing: 0) {
                        Text(link.primary).fontWeight(.semibold).foregroundStyle(.primary)
                            .truncationMode(.middle)
                            .layoutPriority(1)
                        Text(link.secondary).foregroundStyle(.secondary)
                            .truncationMode(.tail)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(lines[0])
                } else {
                    Text(L("%ld links", displays.count)).foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .lineLimit(1)
            .help(lines.joined(separator: "\n"))
            Spacer(minLength: 4)
            Button { onInput(.copyButton) } label: {
                Image(systemName: session.copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .focusable(false)
            .help(L("Copy URL (⌘C)"))
            .accessibilityLabel(session.copied ? L("Copied") : L("Copy URL"))
        }
        .padding(.horizontal, 4)
    }
}

/// Shown when every target is hidden.
private struct EmptyPicker: View {
    var onInput: (PickerInput) -> Void

    var body: some View {
        VStack(spacing: 8) {
            Text(L("No visible targets")).foregroundStyle(.secondary)
            Button(L("Settings…")) { onInput(.settingsButton) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}

struct RowView: View {
    var entry: PickerEntry
    var badge: ProfileBadge?
    var selected: Bool
    var isDefault: Bool
    var onPick: () -> Void
    /// Picked by VoiceOver, privately or not: its own keys include ⌥, so the modifiers say nothing.
    var onAccessibilityPick: (Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            BadgedIcon(icon: IconProvider.shared.icon(for: entry.target), badge: badge, size: 24)
            Text(entry.label).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            if isDefault {
                KeyCap(text: "↩", selected: selected)
            }
            if let key = entry.hotkey {
                KeyCap(text: String(key).uppercased(), selected: selected)
            }
        }
        .foregroundStyle(selected ? Color.white : Color.primary)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(selected ? Color(nsColor: .selectedContentBackgroundColor) : .clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onPick)
        .help(entry.label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.label)
        .accessibilityHint(accessibilityHint)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onAccessibilityPick(false) }
        .accessibilityActions {
            if entry.target.opensPrivately {
                Button(L("Open in a private window")) { onAccessibilityPick(true) }
            }
        }
    }

    private var accessibilityHint: String {
        var parts: [String] = []
        if let key = entry.hotkey {
            parts.append(L("Key %@", String(key).uppercased()))
        }
        if isDefault {
            parts.append(L("Opens with Return"))
        }
        return parts.joined(separator: ", ")
    }
}

/// A key shown as a small cap, e.g. the hotkey or ↩.
private struct KeyCap: View {
    var text: String
    var selected: Bool

    var body: some View {
        Text(text)
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(selected ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(selected ? AnyShapeStyle(Color.white.opacity(0.25)) : AnyShapeStyle(.quaternary))
            )
    }
}

/// A target's icon with its profile badge, if it has one, in the bottom-right corner.
struct BadgedIcon: View {
    var icon: EntryIcon
    var badge: ProfileBadge?
    var size: CGFloat

    var body: some View {
        IconView(icon: icon)
            .frame(width: size, height: size)
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    let diameter = (size * 0.55).rounded()
                    Text(badge.letter)
                        .font(.system(size: diameter * 0.62, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: diameter, height: diameter)
                        .background(Circle().fill(Color(rgb: badge.color)))
                        .overlay(Circle().strokeBorder(.background, lineWidth: 1))
                        .offset(x: diameter * 0.25, y: diameter * 0.2)
                        .accessibilityHidden(true)
                }
            }
    }
}

extension Color {
    init(rgb: RGB) {
        self.init(red: Double(rgb.r) / 255, green: Double(rgb.g) / 255, blue: Double(rgb.b) / 255)
    }
}

struct IconView: View {
    var icon: EntryIcon

    var body: some View {
        switch icon {
        case let .image(image):
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
        case let .zenSpace(glyph, color):
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(color)
                switch glyph {
                case let .svg(image):
                    Image(nsImage: image)
                        .renderingMode(.template)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .foregroundStyle(.black.opacity(0.75))
                        .padding(5)
                case let .text(text):
                    Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(.black.opacity(0.75))
                }
            }
        }
    }
}
