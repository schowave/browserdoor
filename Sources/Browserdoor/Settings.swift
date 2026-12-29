import AppKit
import BrowserdoorCore
import SwiftUI
import UniformTypeIdentifiers

/// State behind the settings window. Every change is written to `config.json` right away;
/// the picker reads that file each time it opens.
@MainActor @Observable
final class SettingsModel {
    /// Loaded targets plus the edits made here; saved on every change.
    var state: CatalogState {
        // The menu bar menu shows whether browsers are refused (SPEC 3.7).
        didSet {
            BrowserDataAccess.note(state)
            if state.rules.map(\.app) != oldValue.rules.map(\.app) {
                refreshRuleApps()
            }
        }
    }

    var isDefaultBrowser = false
    var launchesAtLogin = false
    var loginItemError: String?
    var configError: String?
    /// A short note after an edit, e.g. that a key moved from another target.
    var notice: String?
    var selection: String?
    /// The row whose name field should take the focus ("Rename" in the context menu).
    var renaming: String?
    /// The selected rule (its index) in the Rules pane.
    var ruleSelection: Int?
    /// Why the last rule edit was refused; nil once one succeeds.
    var ruleError: String?
    /// Apps picked with "Choose App…" in the Rules pane, offered in its menus from then on.
    var chosenRuleApps: [String] = [] {
        didSet { refreshRuleApps() }
    }

    /// The apps the Rules pane's menus offer, with names and icons, worked out once per change
    /// (`refreshRuleApps`) instead of for every menu on every render.
    private(set) var ruleApps: [RuleApp] = []
    /// LaunchServices' answers for the apps looked up so far, by bundle ID; forgotten on `reload`.
    @ObservationIgnored private var ruleAppCache: [String: RuleApp] = [:]

    /// The picker saved a rule: an open settings window must not write its older copy over it.
    static let configChanged = Notification.Name("BrowserdoorConfigChanged")

    private let environment = SystemEnvironment.forDiscovery()
    private var catalog: TargetCatalog {
        TargetCatalog(environment: environment)
    }

    private var noticeReset: Task<Void, Never>?

    init() {
        state = TargetCatalog(environment: SystemEnvironment.forDiscovery()).load()
        BrowserDataAccess.note(state)
        // After Ask Again (SPEC 3.7): show what macOS answered. Errors on screen stay.
        NotificationCenter.default.addObserver(forName: BrowserDataAccess.didRead, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadTargets() }
        }
        NotificationCenter.default.addObserver(forName: Self.configChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadTargets() }
        }
        NotificationCenter.default.addObserver(forName: DefaultBrowser.mayHaveChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isDefaultBrowser = DefaultBrowser.isBrowserdoor }
        }
        refreshRuleApps()
    }

    /// When the targets were last discovered; coming back to the front right after doesn't
    /// discover again.
    @ObservationIgnored private var loadedAt = Date.distantPast

    func reload() {
        reloadTargets()
        // Apps may have started, quit or been installed since the window was last in front.
        ruleAppCache = [:]
        refreshRuleApps()
        configError = state.configIsUnreadable ? L("config.json can't be read; saving here will replace it.") : nil
        isDefaultBrowser = DefaultBrowser.isBrowserdoor
        launchesAtLogin = CurrentInstallation.shared.launchesAtLogin
        loginItemError = nil
    }

    /// Back in front while browsers were refused: discover again to show whether access was
    /// allowed meanwhile (SPEC 3.7). Errors on screen stay.
    func recheckAccess() {
        guard !state.browsersWithoutAccess.isEmpty, Date().timeIntervalSince(loadedAt) > 1 else { return }
        reloadTargets()
    }

    private func reloadTargets() {
        state = catalog.load()
        loadedAt = Date()
        if let selected = ruleSelection, !state.rules.indices.contains(selected) {
            ruleSelection = nil
        }
    }

    /// Sets Zen's default route for external links to the most recent space, after asking
    /// (SPEC 3.1). While Zen runs it only asks to quit Zen: a running Zen would write its own
    /// copy of the setting back.
    func removeZenOverride() {
        // Decide on a fresh look at Zen's routing file, not on the state the window last showed.
        reload()
        guard let zenOverride = state.zenOverride else { return }
        let zenID = Bundle(url: zenOverride.app)?.bundleIdentifier
        let zenRuns = NSWorkspace.shared.runningApplications.contains { app in
            app.bundleURL?.standardizedFileURL == zenOverride.app.standardizedFileURL
                || (zenID != nil && app.bundleIdentifier == zenID)
        }
        let alert = NSAlert()
        if zenRuns {
            alert.messageText = L("Quit Zen First")
            alert.informativeText = L("Zen keeps this setting while it runs and would write its own back. Quit Zen, then click “Use the Space I Pick…” again.")
            alert.runModal()
            return
        }
        alert.messageText = L("Use the Space You Pick in Browserdoor?")
        alert.informativeText = L("Zen opens links from other apps where its “Default route for external links” points: in Little Zen, a small window, or always in the same space. Either way it ignores the space you pick in Browserdoor. Browserdoor sets that route to “Most recent space”; your routes in Zen stay as they are. You can change it back in Zen under Library → Routing.")
        alert.addButton(withTitle: L("Change Setting"))
        alert.addButton(withTitle: L("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try catalog.removeZenOverride(zenOverride)
            reload()
        } catch CocoaError.fileReadNoPermission, CocoaError.fileWriteNoPermission {
            // Zen's data is refused (SPEC 3.7): the warning came from the last copy.
            configError = L("Browserdoor may not change Zen's setting until you allow access to Zen's data (Allow Access…).")
        } catch {
            configError = L("Couldn't change Zen's setting: %@", error.localizedDescription)
        }
    }

    /// The selected row is an app the user added (and can remove with −).
    var selectionIsExtraApp: Bool {
        selection.flatMap(state.extraApp(forTarget:)) != nil
    }

    func removeSelectedExtraApp() {
        guard let bundleId = selection.flatMap(state.extraApp(forTarget:)) else { return }
        removeExtraApp(bundleId)
        selection = nil
    }

    /// Applies an edit to the state and saves.
    func edit(_ change: (inout CatalogState) -> Void) {
        change(&state)
        save()
    }

    func icon(for target: Target) -> EntryIcon {
        IconProvider.shared.icon(for: target)
    }

    /// Profile badges for every row, hidden ones included, as the settings list shows them.
    var badges: [String: ProfileBadge] {
        ProfileBadge.badges(for: state.rows.map { ($0.target, $0.displayName) })
    }

    // MARK: Edits

    func save() {
        do {
            state = try catalog.save(state)
            configError = nil
        } catch {
            configError = L("Couldn't save settings: %@", error.localizedDescription)
        }
    }

    func move(from source: IndexSet, to destination: Int) {
        edit { $0.move(fromOffsets: source, toOffset: destination) }
    }

    func setHotkey(_ id: String, typed: String) {
        var previous: String?
        edit { previous = $0.setHotkey(id, typed: typed) }
        if let previous, let key = TargetSetting.normalizeHotkey(typed) {
            show(notice: L("Key %@ moved here from “%@”.", String(key).uppercased(), previous))
        }
    }

    private func show(notice text: String) {
        notice = text
        noticeReset?.cancel()
        noticeReset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    func addExtraApp() {
        let panel = NSOpenPanel()
        panel.title = L("Choose an App")
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        edit { $0.addExtraApps(panel.urls.compactMap { environment.appInfo(at: $0)?.bundleId }) }
    }

    func removeExtraApp(_ id: String) {
        edit { $0.removeExtraApp(id) }
    }

    /// Sends links from `app` (nil: any app) to the host `host` names (empty: any host) to a
    /// target, in place of any rule for the same app and host.
    /// - Returns: the rule's index, or nil if refused (`ruleError` says why); then nothing
    ///   changes or is saved.
    @discardableResult
    func setRule(app: String?, host: String, target id: String) -> Int? {
        var edited = state
        guard let index = edited.setRule(app: app, host: host, target: id) else {
            ruleError = Self.refusal(app: app, host: host)
            return nil
        }
        edit { $0 = edited }
        ruleSelection = index
        ruleError = nil
        return index
    }

    /// Changes the app and host of the rule at `index`, keeping its target.
    /// - Returns: false if refused (`ruleError` says why); then nothing changes or is saved.
    @discardableResult
    func editRule(at index: Int, app: String?, host: String) -> Bool {
        var edited = state
        guard let moved = edited.editRule(at: index, app: app, host: host) else {
            ruleError = Self.refusal(app: app, host: host)
            return false
        }
        edit { $0 = edited }
        ruleSelection = moved
        ruleError = nil
        return true
    }

    /// Why a rule for `app` and `host` was refused.
    private static func refusal(app: String?, host: String) -> String {
        let typed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty && app == nil
            ? L("A rule needs an app, a host or both.")
            : L("“%@” isn't a host name. Enter one like vpn.example.com, without * or an IP address.", typed)
    }

    func setRuleTarget(at index: Int, to id: String) {
        edit { $0.setRuleTarget(at: index, to: id) }
    }

    func removeRule(at index: Int) {
        edit { $0.removeRule(at: index) }
        ruleSelection = nil
        ruleError = nil
    }

    func removeSelectedRule() {
        if let index = ruleSelection {
            removeRule(at: index)
        }
    }

    /// Works out `ruleApps`: the apps in rules or chosen, then the running ones, each once
    /// (bundle IDs ignoring case, as rules match them), by name.
    func refreshRuleApps() {
        var seen = Set<String>()
        let candidates = state.rules.compactMap(\.app) + chosenRuleApps
            + NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap(\.bundleIdentifier)
        ruleApps = candidates.filter { seen.insert($0.lowercased()).inserted }
            .map(ruleApp(_:))
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The name and icon of the app with this bundle ID, looked up once.
    func ruleApp(_ bundleId: String) -> RuleApp {
        if let known = ruleAppCache[bundleId] {
            return known
        }
        let app = RuleApp(bundleId: bundleId)
        ruleAppCache[bundleId] = app
        return app
    }

    /// Asks for an app a rule should be for; its bundle ID (offered in the menus from then on),
    /// or nil if cancelled.
    func chooseRuleApp() -> String? {
        let panel = NSOpenPanel()
        panel.title = L("Choose an App")
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url, let id = environment.appInfo(at: url)?.bundleId else { return nil }
        if !chosenRuleApps.contains(id) {
            chosenRuleApps.append(id)
        }
        return id
    }

    func chooseZenProfile() {
        let panel = NSOpenPanel()
        panel.title = L("Choose a Zen Profile Folder")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = ZenProfile.defaultRoot(home: environment.home).appendingPathComponent("Profiles")
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        edit { $0.setZenProfile(url.path) }
    }

    func resetZenProfile() {
        edit { $0.setZenProfile(nil) }
    }

    func revealConfig() {
        let url = catalog.configURL
        if !FileManager.default.fileExists(atPath: url.path) {
            save()
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func makeDefaultBrowser() {
        DefaultBrowser.makeBrowserdoor()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try CurrentInstallation.shared.setLaunchAtLogin(enabled)
            loginItemError = nil
        } catch {
            log.error("login item: \(error.localizedDescription, privacy: .public)")
            loginItemError = L("Couldn't change the login item: %@", error.localizedDescription)
        }
        launchesAtLogin = CurrentInstallation.shared.launchesAtLogin
    }
}

// MARK: - Window

/// The settings window: one pane per toolbar tab (General, Targets, Rules, Advanced), as in
/// most Mac apps. The window takes each pane's size and title; only Targets can be resized, and
/// it keeps the size it was left at.
@MainActor
final class SettingsWindowController: NSObject, NSToolbarDelegate {
    enum Tab: String, CaseIterable {
        case general, targets, rules, advanced
    }

    private struct Pane {
        var label: String
        var symbol: String
        var view: NSView
        /// Fixed content size; nil for the resizable Targets pane.
        var size: NSSize?
    }

    static let shared = SettingsWindowController()
    private static let targetsSizeKey = "SettingsTargetsSize"
    /// Where the window was; the pane decides its size.
    private static let frameName = "BrowserdoorSettings"
    private static let targetsMinSize = NSSize(width: 560, height: 400)

    private let model = SettingsModel()
    private var window: NSWindow?
    private var panes: [Tab: Pane] = [:]
    private var shown: Tab?

    var isShowing: Bool {
        window?.isVisible == true
    }

    func show(tab: Tab? = nil) {
        model.reload()
        if window == nil {
            makeWindow()
        }
        select(tab ?? shown ?? .general, animated: false)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func revealConfig() {
        model.revealConfig()
    }

    private func makeWindow() {
        panes = [
            .general: Pane(label: L("General"), symbol: "gearshape",
                           view: Self.host(GeneralTab(model: model, updates: UpdateChecker.shared)),
                           size: NSSize(width: 560, height: 300)),
            .targets: Pane(label: L("Targets"), symbol: "list.bullet", view: Self.host(TargetsTab(model: model)), size: nil),
            .rules: Pane(label: L("Rules"), symbol: "arrow.triangle.branch", view: Self.host(RulesTab(model: model)),
                         size: NSSize(width: 640, height: 440)),
            .advanced: Pane(label: L("Advanced"), symbol: "slider.horizontal.3",
                            view: Self.host(AdvancedTab(model: model)), size: NSSize(width: 560, height: 260)),
        ]
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: NSSize(width: 560, height: 300)),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        let toolbar = NSToolbar(identifier: "BrowserdoorSettings")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        window.toolbar = toolbar
        // Back from System Settings: show whether access to browser data was allowed (SPEC 3.7).
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.model.recheckAccess()
            }
        }
        for name in [NSWindow.didEndLiveResizeNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.rememberTargetsSize() }
            }
        }
        self.window = window
        let restored = window.setFrameUsingName(Self.frameName)
        window.setFrameAutosaveName(Self.frameName)
        select(.general, animated: false)
        if !restored {
            window.center()
        }
    }

    private static func host(_ view: some View) -> NSView {
        let hosting = NSHostingView(rootView: view)
        // The window's size comes from the pane, not from SwiftUI's ideal size.
        hosting.sizingOptions = []
        return hosting
    }

    /// Shows a pane, sizing the window to it with its top edge in place.
    private func select(_ tab: Tab, animated: Bool) {
        guard let window, let pane = panes[tab] else { return }
        window.toolbar?.selectedItemIdentifier = NSToolbarItem.Identifier(tab.rawValue)
        guard tab != shown else { return }
        rememberTargetsSize()
        shown = tab
        window.title = pane.label
        let size = pane.size ?? Self.storedTargetsSize
        if pane.size == nil {
            window.styleMask.insert(.resizable)
            window.contentMinSize = Self.targetsMinSize
        } else {
            window.styleMask.remove(.resizable)
            window.contentMinSize = size
        }
        // Swap the content first at its new size, so the old pane doesn't stretch while the
        // window animates.
        window.contentView = NSView()
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: true, animate: animated && window.isVisible)
        window.contentView = pane.view
    }

    private static var storedTargetsSize: NSSize {
        guard let string = UserDefaults.standard.string(forKey: targetsSizeKey) else {
            return NSSize(width: 620, height: 520)
        }
        let size = NSSizeFromString(string)
        return NSSize(width: max(size.width, targetsMinSize.width), height: max(size.height, targetsMinSize.height))
    }

    private func rememberTargetsSize() {
        guard shown == .targets, let window, window.isVisible else { return }
        let size = window.contentRect(forFrameRect: window.frame).size
        UserDefaults.standard.set(NSStringFromSize(size), forKey: Self.targetsSizeKey)
    }

    @objc private func toolbarItemClicked(_ item: NSToolbarItem) {
        if let tab = Tab(rawValue: item.itemIdentifier.rawValue) {
            select(tab, animated: true)
        }
    }

    // MARK: NSToolbarDelegate

    func toolbar(_: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar _: Bool) -> NSToolbarItem?
    {
        guard let tab = Tab(rawValue: identifier.rawValue), let pane = panes[tab] else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = pane.label
        item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.label)
        item.target = self
        item.action = #selector(toolbarItemClicked(_:))
        return item
    }

    func toolbarAllowedItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] {
        Tab.allCases.map { NSToolbarItem.Identifier($0.rawValue) }
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }
}

// MARK: - Views

private struct GeneralTab: View {
    @Bindable var model: SettingsModel
    @Bindable var updates: UpdateChecker
    @Bindable var statusMenu = StatusMenu.shared

    var body: some View {
        Form {
            Section {
                LabeledContent(L("Default browser")) {
                    if model.isDefaultBrowser {
                        Label(L("Browserdoor handles links"), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button(L("Make Browserdoor the Default Browser")) { model.makeDefaultBrowser() }
                    }
                }
                Toggle(isOn: Binding(
                    get: { model.launchesAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                )) {
                    Text(L("Start at login"))
                    if let error = model.loginItemError {
                        Text(error).foregroundStyle(.red)
                    }
                }
                Toggle(isOn: $statusMenu.isVisible) {
                    Text(L("Show in menu bar"))
                    if !statusMenu.isVisible {
                        Text(L("To get back here, open Browserdoor again, e.g. from Spotlight."))
                    }
                }
            }
            Section(L("Updates")) {
                Toggle(L("Check for updates automatically"), isOn: $updates.automatic)
                LabeledContent(L("Version %@", RunningApp.version)) {
                    HStack {
                        statusText
                        Button(L("Check Now")) { Task { await updates.checkNow() } }
                            .disabled(updates.status == .checking)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var statusText: some View {
        switch updates.status {
        case .idle: EmptyView()
        case .checking: ProgressView().controlSize(.small)
        case .upToDate: Text(L("Up to date")).foregroundStyle(.secondary)
        case let .available(release): Text(L("%@ available", release.version.description)).foregroundStyle(.orange)
        case .failed: Text(L("Check failed")).foregroundStyle(.red)
        }
    }
}

private struct TargetsTab: View {
    @Bindable var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.state.browsersWithoutAccess.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "lock.fill").foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Text(L("Browserdoor may not read the profiles of %@. macOS asks once per browser; allow it in System Settings.",
                           ListFormatter.localizedString(byJoining: model.state.browsersWithoutAccess)))
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(L("Ask Again…")) { BrowserDataAccess.askAgain() }
                    Button(L("Allow Access…")) { BrowserDataAccess.openSystemSettings() }
                }
            }
            if model.state.zenOverride != nil {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Text(L("Zen sends links from other apps to its own default route, not to the space you pick."))
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(L("Use the Space I Pick…")) { model.removeZenOverride() }
                }
            }
            Text(L("Drag to reorder. Hidden targets don't appear in the picker. Without a custom key, targets get number keys. Right-click a target for more."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                List(selection: $model.selection) {
                    let keys = model.state.effectiveKeys
                    let badges = model.badges
                    ForEach(model.state.rows) { row in
                        TargetRow(row: row, key: keys[row.id], badge: badges[row.id], model: model)
                            .tag(row.id as String?)
                    }
                    .onMove { model.move(from: $0, to: $1) }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                Divider()
                HStack(spacing: 0) {
                    Button { model.addExtraApp() } label: {
                        Image(systemName: "plus").frame(width: 24, height: 20)
                    }
                    .help(L("Add an app that isn't a browser but can open web links, e.g. a web-app wrapper"))
                    .accessibilityLabel(L("Add App…"))
                    Divider().frame(height: 16)
                    Button { model.removeSelectedExtraApp() } label: {
                        Image(systemName: "minus").frame(width: 24, height: 20)
                    }
                    .disabled(!model.selectionIsExtraApp)
                    .help(L("Remove the selected app (only apps you added)"))
                    .accessibilityLabel(L("Remove"))
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(4)
            }
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
            ForEach(model.state.unlistedExtraApps, id: \.self) { bundleId in
                HStack {
                    Text(L("Added app %@ isn't a target (not installed, or listed by its profiles).", bundleId))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Remove")) { model.removeExtraApp(bundleId) }
                }
            }
            if let error = model.configError {
                Text(error).font(.callout).foregroundStyle(.red)
            } else if let notice = model.notice {
                Text(notice).font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(20)
    }
}

private struct TargetRow: View {
    let row: TargetSetting
    /// The key the picker shows for this row; nil when hidden or out of keys.
    let key: Character?
    let badge: ProfileBadge?
    let model: SettingsModel
    @FocusState private var nameFocused: Bool

    private var isDefault: Bool {
        model.state.defaultTarget == row.id
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).accessibilityHidden(true)
            Toggle(L("Show in picker"), isOn: Binding(
                get: { !row.hidden },
                set: { visible in model.edit { $0.setHidden(row.id, !visible) } }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .help(L("Show in picker"))
            BadgedIcon(icon: model.icon(for: row.target), badge: badge, size: 22)
                .accessibilityHidden(true)
            TextField(row.target.name, text: Binding(
                get: { row.displayName },
                set: { name in model.edit { $0.rename(row.id, to: name) } }
            ))
            .textFieldStyle(.plain)
            .focused($nameFocused)
            .opacity(row.hidden ? 0.5 : 1)
            .help(row.label == nil ? L("Click to rename") : L("Renamed from “%@”", row.target.name))
            .accessibilityLabel(L("Name"))
            Spacer(minLength: 8)
            HotkeyRecorder(
                key: row.hotkey,
                placeholder: key.map { String($0).uppercased() } ?? "–",
                targetName: row.displayName,
                onSet: { model.setHotkey(row.id, typed: $0) }
            )
            Button {
                model.edit { $0.toggleDefault(row.id) }
            } label: {
                Image(systemName: isDefault ? "star.fill" : "star")
                    .foregroundStyle(isDefault ? Color.yellow : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help(isDefault ? L("Default target (Enter)") : L("Make default target (Enter)"))
            .accessibilityLabel(L("Default target (Enter)"))
            .accessibilityValue(isDefault ? L("On") : L("Off"))
        }
        .padding(.vertical, 2)
        .contextMenu { contextMenu }
        .onChange(of: model.renaming) { _, id in
            if id == row.id {
                nameFocused = true
                model.renaming = nil
            }
        }
    }

    @ViewBuilder private var contextMenu: some View {
        Button(L("Rename")) { model.renaming = row.id }
        Button(isDefault ? L("Remove as Default Target") : L("Make Default Target")) {
            model.edit { $0.toggleDefault(row.id) }
        }
        Button(row.hidden ? L("Show in Picker") : L("Hide in Picker")) {
            model.edit { $0.setHidden(row.id, !row.hidden) }
        }
        if let bundleId = model.state.extraApp(forTarget: row.id) {
            Divider()
            Button(L("Remove App")) { model.removeExtraApp(bundleId) }
        }
    }
}

/// The key a target opens with: click, press a key. Esc cancels, ⌫ removes the custom key.
private struct HotkeyRecorder: View {
    /// The custom key, if any.
    let key: Character?
    /// What the picker shows without a custom key (the automatic number), or "–".
    let placeholder: String
    let targetName: String
    let onSet: (String) -> Void
    @State private var recording = false
    @FocusState private var focused: Bool

    var body: some View {
        Button { startRecording() } label: {
            Text(recording ? "…" : key.map { String($0).uppercased() } ?? placeholder)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(key == nil && !recording ? .secondary : .primary)
                .frame(width: 28, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(recording ? Color.accentColor : Color(nsColor: .separatorColor),
                                      lineWidth: recording ? 2 : 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Always focusable: a focus request in the same update that made it focusable can be
        // dropped, which would leave the field waiting for a key that never arrives.
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: .down) { press in handle(press) }
        .onChange(of: focused) { _, isFocused in
            if !isFocused {
                recording = false
            }
        }
        .help(recording ? L("Press a key; Esc cancels, ⌫ removes the key") : L("Shortcut key in the picker"))
        .accessibilityLabel(L("Shortcut key in the picker"))
        .accessibilityValue(key.map { String($0).uppercased() } ?? L("Automatic: %@", placeholder))
        .accessibilityHint(L("Press a key; Esc cancels, ⌫ removes the key"))
    }

    private func startRecording() {
        recording = true
        focused = true
    }

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        guard recording else { return .ignored }
        switch press.key {
        case .escape:
            break
        case .delete, .deleteForward:
            onSet("")
        default:
            guard press.modifiers.isDisjoint(with: [.command, .control, .option]),
                  let typed = press.characters.last, !typed.isWhitespace, !typed.isNewline,
                  typed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
            else { return .handled }
            onSet(String(typed))
        }
        recording = false
        focused = false
        return .handled
    }
}

/// Rules (SPEC 4.1): links from an app, to a host, or both, open in their target without the picker.
/// Each row reads as a sentence, "Links from [app] to [host] open in [target]", and every part of
/// it can be changed there: the app in its menu, the host in its field (Return or leaving the field
/// applies it), the target in its menu. **+** opens the form for a new rule below the list.
private struct RulesTab: View {
    @Bindable var model: SettingsModel
    /// Whether the form for a new rule is open.
    @State private var adding = false
    /// The app a new rule is for; nil for any app.
    @State private var draftApp: String?
    /// The host being typed; it becomes a rule only on Add or Return.
    @State private var draftHost = ""
    @State private var draftTarget: String?
    @FocusState private var draftHostFocused: Bool
    /// Whether the note under the list is about the new rule, so the form clears only its own note.
    @State private var draftRefused = false

    /// The target a new rule gets: the one chosen, else the first.
    private var newTarget: String? {
        draftTarget.flatMap { id in model.state.rows.contains { $0.id == id } ? id : nil } ?? model.state.rows.first?.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Links that fit a rule open straight in its target, without the picker."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                List(selection: $model.ruleSelection) {
                    // Rows keep their place as identity, so a host being typed survives an edit to
                    // the row's menus.
                    ForEach(model.state.ruleRows) { rule in
                        RuleView(rule: rule, model: model)
                            .tag(rule.index as Int?)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .onDeleteCommand { model.removeSelectedRule() }
                .overlay {
                    if model.state.ruleRows.isEmpty {
                        Text(L("No rules")).foregroundStyle(.secondary)
                    }
                }
                Divider()
                HStack(spacing: 0) {
                    Button(action: open) {
                        Image(systemName: "plus").frame(width: 24, height: 20)
                    }
                    .disabled(adding)
                    .help(L("Add a rule"))
                    .accessibilityLabel(L("Add a rule"))
                    Divider().frame(height: 16)
                    Button { model.removeSelectedRule() } label: {
                        Image(systemName: "minus").frame(width: 24, height: 20)
                    }
                    .disabled(model.ruleSelection == nil)
                    .help(L("Remove the selected rule"))
                    .accessibilityLabel(L("Remove"))
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(4)
            }
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
            if adding {
                newRuleForm
            }
            if let error = model.ruleError {
                Text(error).font(.callout).foregroundStyle(.red)
            } else if let error = model.configError {
                Text(error).font(.callout).foregroundStyle(.red)
            }
            Text(L("If several rules fit, the more specific one wins. A host must match exactly (www. counts)."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
    }

    private var newRuleForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("New Rule"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            HStack(spacing: 8) {
                Text(L("Links from")).foregroundStyle(.secondary)
                RuleAppMenu(app: draftApp, model: model, label: L("From")) { draftApp = $0 }
                Text(L("to")).foregroundStyle(.secondary)
                TextField(draftApp == nil ? L("e.g. vpn.example.com") : L("any host"), text: $draftHost)
                    .focused($draftHostFocused)
                    // On appearing: the field doesn't exist yet when + opens the form.
                    .onAppear { draftHostFocused = true }
                    .onSubmit(add)
                    .accessibilityLabel(L("Host"))
                Text(L("open in")).foregroundStyle(.secondary)
                Picker(L("Target"), selection: Binding(get: { newTarget }, set: { draftTarget = $0 })) {
                    ForEach(model.state.rows) { row in
                        Text(row.displayName).tag(row.id as String?)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
            }
            .onChange(of: draftHost) { clearDraftNote() }
            // No window-wide Return and Esc: they would take the keys from a row's host field.
            HStack {
                Spacer()
                Button(L("Cancel"), action: close)
                Button(L("Add"), action: add)
                    .disabled((draftApp == nil && draftHost.trimmingCharacters(in: .whitespaces).isEmpty) || newTarget == nil)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .onExitCommand(perform: close)
    }

    private func open() {
        adding = true
    }

    private func clearDraftNote() {
        if draftRefused {
            model.ruleError = nil
            draftRefused = false
        }
    }

    /// Closes the form and forgets what was in it.
    private func close() {
        adding = false
        draftApp = nil
        draftHost = ""
        draftTarget = nil
        draftHostFocused = false
        clearDraftNote()
    }

    private func add() {
        guard adding, let target = newTarget else { return }
        if model.setRule(app: draftApp, host: draftHost, target: target) != nil {
            draftRefused = false
            close()
        } else {
            draftRefused = true
        }
    }
}

/// An app a rule can be for: its bundle ID, and its name and icon from LaunchServices (the bundle
/// ID and no icon if it isn't installed).
@MainActor
struct RuleApp: Identifiable {
    let id: String
    let name: String
    /// At menu size: a menu draws an image at its own size and ignores SwiftUI's frame, and
    /// NSWorkspace's icons are 32 pt, which a pop-up button clips.
    let icon: NSImage?

    init(bundleId: String) {
        id = bundleId
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else {
            name = bundleId
            icon = nil
            return
        }
        let name = FileManager.default.displayName(atPath: url.path)
        self.name = name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        let icon = NSWorkspace.shared.icon(forFile: url.path).copy() as? NSImage
        icon?.size = NSSize(width: 16, height: 16)
        self.icon = icon
    }
}

/// A menu of the apps a rule can be for: any app, the apps `ruleApps` offers, and
/// "Choose App…", which asks for one. `onChange` gets the bundle ID, or nil for any app.
private struct RuleAppMenu: View {
    var app: String?
    let model: SettingsModel
    var label: String
    var onChange: (String?) -> Void

    /// The last item: not an app, it asks for one.
    private static let chooseTag = "\u{0}choose"

    var body: some View {
        // A closure, not `set: pick`: Swift 6.3 crashes generating the thunk for the method reference.
        let choices = choices
        // Rules match bundle IDs ignoring case, and the offered apps are each there once, in one
        // spelling: the menu shows the app it names in whichever spelling.
        let selected = app.map { app in choices.first { $0.id.caseInsensitiveCompare(app) == .orderedSame }?.id ?? app }
        Picker(label, selection: Binding(get: { selected }, set: { pick($0) })) {
            Text(L("any app")).tag(String?.none)
            Divider()
            ForEach(choices) { choice in
                Label {
                    Text(choice.name)
                } icon: {
                    if let icon = choice.icon {
                        Image(nsImage: icon)
                    }
                }
                .tag(choice.id as String?)
            }
            Divider()
            Text(L("Choose App…")).tag(Self.chooseTag as String?)
        }
        .labelsHidden()
        .frame(width: 130)
        .help(app ?? L("Links from any app"))
    }

    /// The offered apps, with this menu's own app even if no longer offered otherwise.
    private var choices: [RuleApp] {
        let offered = model.ruleApps
        guard let app, !offered.contains(where: { $0.id.caseInsensitiveCompare(app) == .orderedSame }) else { return offered }
        return [model.ruleApp(app)] + offered
    }

    private func pick(_ id: String?) {
        guard id == Self.chooseTag else {
            onChange(id)
            return
        }
        if let chosen = model.chooseRuleApp() {
            onChange(chosen)
        }
    }
}

/// One rule, every part editable: the app it is for, its host as the config has it, and the
/// target its links open in.
private struct RuleView: View {
    let rule: RuleRow
    let model: SettingsModel
    @State private var host: String
    @FocusState private var editingHost: Bool

    init(rule: RuleRow, model: SettingsModel) {
        self.rule = rule
        self.model = model
        _host = State(initialValue: rule.host ?? "")
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(L("Links from")).foregroundStyle(.secondary)
            RuleAppMenu(app: rule.app, model: model, label: L("App for this rule")) { app in
                // A host typed but not yet applied goes with the app: the menu doesn't take the focus.
                if model.editRule(at: rule.index, app: app, host: host) {
                    editingHost = false
                }
            }
            Text(L("to")).foregroundStyle(.secondary)
            TextField(rule.app == nil ? L("e.g. vpn.example.com") : L("any host"), text: $host)
                .textFieldStyle(.plain)
                .focused($editingHost)
                .onSubmit(applyHost)
                .onChange(of: editingHost) { _, editing in
                    if !editing {
                        applyHost()
                    }
                }
                .foregroundStyle(rule.canMatch ? .primary : Color.red)
                .help(hostHelp)
                .accessibilityLabel(L("Host"))
                .onChange(of: rule.host) { _, written in
                    host = written ?? ""
                }
            Spacer(minLength: 8)
            Text(L("open in")).foregroundStyle(.secondary)
            targetMenu
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button(L("Remove")) { model.removeRule(at: rule.index) }
        }
    }

    private var hostHelp: String {
        if rule.canMatch {
            return rule.host ?? L("Links to any host")
        }
        // An app can't help a host that isn't one (`*.example.com`): the host has to change.
        return rule.host == nil
            ? L("This rule matches no link. Enter a host like vpn.example.com, or choose an app.")
            : L("This rule matches no link: “%@” isn't a host name. Enter one like vpn.example.com.", rule.host ?? "")
    }

    /// Applies the typed host if it changed; a refused one goes back to the rule's.
    private func applyHost() {
        let typed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed != (rule.host ?? "") else { return }
        if !model.editRule(at: rule.index, app: rule.app, host: typed) {
            host = rule.host ?? ""
        }
    }

    private var targetMenu: some View {
        Picker(L("Target for %@", rule.host ?? rule.app.map { model.ruleApp($0).name } ?? ""), selection: Binding(
            get: { rule.targetID },
            set: { id in model.setRuleTarget(at: rule.index, to: id) }
        )) {
            if rule.targetName == nil {
                Text(L("Not found")).tag(rule.targetID)
            }
            ForEach(model.state.rows) { row in
                Text(row.displayName).tag(row.id)
            }
        }
        .labelsHidden()
        .frame(width: 130)
    }
}

private struct AdvancedTab: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section {
                LabeledContent(L("Profile")) {
                    HStack {
                        Text(model.state.zenProfilePath.map { ($0 as NSString).lastPathComponent } ?? L("Automatic (default profile)"))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button(L("Choose…")) { model.chooseZenProfile() }
                        if model.state.zenProfilePath != nil {
                            Button(L("Reset")) { model.resetZenProfile() }
                        }
                    }
                }
            } header: {
                Text("Zen")
            }
            Section {
                LabeledContent("~/.config/browserdoor/config.json") {
                    Button(L("Show in Finder")) { model.revealConfig() }
                }
            } header: {
                Text(L("Configuration file"))
            } footer: {
                Text(L("The settings live in this file, so you can keep it in your dotfiles."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
