import CoreGraphics
import Foundation

/// What the user does in the picker.
public enum PickerInput: Equatable, Sendable {
    /// A key press: `characters` ignoring modifiers (`NSEvent.charactersIgnoringModifiers`).
    case key(keyCode: UInt16, characters: String?, modifiers: KeyModifiers)
    /// `privately`: with ⌥, in a private window.
    case click(row: Int, privately: Bool = false)
    /// The mouse is over a row, at `pointer` (screen coordinates).
    case hover(row: Int, pointer: CGPoint)
    case copyButton
    /// The "Always open … here" checkbox.
    case alwaysButton
    /// The settings button of an empty picker.
    case settingsButton
    /// The panel lost keyboard focus (click outside).
    case lostFocus
}

/// What the picker's host has to do, in order.
public enum PickerEffect: Equatable, Sendable {
    case close
    /// `privately`: in a private window.
    case open([URL], in: Target, privately: Bool = false)
    /// Add the rule that sends links to `host` to this target from now on.
    case addRule(host: String, target: Target)
    case copy(String)
    /// Show the settings window (on its targets tab).
    case openSettings
}

/// One appearance of the picker: the links waiting to be opened, the targets on offer and the
/// selection. Turns input into effects; the host only renders and performs them.
public struct PickerSession: Equatable, Sendable {
    public private(set) var links: [URL]
    public let entries: [PickerEntry]
    public private(set) var selection: Int {
        didSet {
            // The notice was about the choice before.
            if selection != oldValue { withoutPrivateWindow = nil }
        }
    }

    /// The links were copied during this session (the copy button shows a checkmark).
    public private(set) var copied = false
    /// The host "Always open … here" makes a rule for: the one all links go to. Nil hides it: links
    /// to several hosts or to none, an opener rule that would win, or an unreadable config, which
    /// saving would replace.
    public private(set) var alwaysHost: String?
    /// "Always open … here" is ticked: the next choice also becomes a rule.
    public private(set) var always = false
    /// The target last picked for a private window whose browser has none Browserdoor can open.
    public private(set) var withoutPrivateWindow: String?
    /// The rules when the picker opened.
    private let rules: [Config.Rule]
    /// The config couldn't be read and defaults are in use; the picker says so.
    public let configIsUnreadable: Bool
    /// Zen's default route for links from other apps overrides the space (SPEC 3.1); the picker
    /// says so and points to the settings.
    public let zenOverride: Bool
    /// Browsers whose data macOS didn't let Browserdoor read (SPEC 3.7); the picker names them
    /// and points to the settings.
    public let browsersWithoutAccess: [String]
    /// The row `Enter` opens until the selection moves; it carries the ↩ mark.
    public let defaultRow: Int?
    /// Profile badges by target ID (see `ProfileBadge`).
    public let badges: [String: ProfileBadge]
    /// Where the mouse was when the picker opened. Hover only selects once it has moved away, so
    /// a pointer that happens to rest on a row doesn't override the default.
    private let openingPointer: CGPoint?
    private var pointerMoved = false

    public init(links: [URL], entries: [PickerEntry], defaultIndex: Int?, configIsUnreadable: Bool = false,
                zenOverride: Bool = false, browsersWithoutAccess: [String] = [], rules: [Config.Rule] = [], openers: [Opener?] = [],
                pointer: CGPoint? = nil)
    {
        self.links = links
        self.entries = entries
        self.configIsUnreadable = configIsUnreadable
        self.zenOverride = zenOverride
        self.browsersWithoutAccess = browsersWithoutAccess
        defaultRow = defaultIndex.flatMap { entries.indices.contains($0) ? $0 : nil }
        selection = defaultRow ?? 0
        badges = ProfileBadge.badges(for: entries.map { ($0.target, $0.label) })
        openingPointer = pointer
        self.rules = rules
        alwaysHost = configIsUnreadable ? nil : Self.commonHost(of: links, openers: openers, rules: rules)
    }

    /// The one host a new rule can name for every link; nil if there is none.
    private static func commonHost(of links: [URL], openers: [Opener?], rules: [Config.Rule]) -> String? {
        let hosts = links.enumerated().map { index, link in
            rules.hostForNewRule(for: link, from: openers.indices.contains(index) ? openers[index] : nil)
        }
        guard let first = hosts.first, hosts.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    /// `openers[i]` is the app `links[i]` came from, if known.
    public init(links: [URL], catalog: CatalogState, openers: [Opener?] = [], pointer: CGPoint? = nil) {
        let entries = catalog.pickerEntries
        self.init(links: links, entries: entries, defaultIndex: catalog.defaultIndex(in: entries),
                  configIsUnreadable: catalog.configIsUnreadable, zenOverride: catalog.zenOverride != nil,
                  browsersWithoutAccess: catalog.browsersWithoutAccess, rules: catalog.rules, openers: openers,
                  pointer: pointer)
    }

    /// More links arrived from `opener` while the picker is open; one choice opens them all.
    public mutating func add(_ more: [URL], from opener: Opener? = nil) {
        let openers = Array(repeating: opener, count: more.count)
        if !more.isEmpty, alwaysHost != Self.commonHost(of: more, openers: openers, rules: rules) {
            alwaysHost = nil
            always = false
        }
        links += more.filter { !links.contains($0) }
    }

    /// Whether a key held down keeps acting: only the ones that move the selection. A repeat must
    /// never pick: ⌥ let go before the key would open a link meant to be private in a normal window.
    public static func repeats(keyCode: UInt16) -> Bool {
        [PickerKeys.upArrow, PickerKeys.downArrow, PickerKeys.tab].contains(keyCode)
    }

    /// Effects to perform, or nil if the input isn't the picker's (let the system handle it).
    public mutating func handle(_ input: PickerInput) -> [PickerEffect]? {
        switch input {
        case let .key(keyCode, characters, modifiers):
            let action = PickerKeys.action(
                keyCode: keyCode, characters: characters, modifiers: modifiers, hotkeys: entries.map(\.hotkey)
            )
            switch action {
            case .ignore: return nil
            case .cancel: return [.close]
            case .confirm: return pick(selection)
            case .confirmPrivately: return pick(selection, privately: true)
            case .moveUp: moveSelection(-1)
            case .moveDown: moveSelection(1)
            case .moveFirst: select(0)
            case .moveLast: select(entries.count - 1)
            case .copy: return copy()
            case .settings: return [.close, .openSettings]
            case .toggleAlways: toggleAlways()
            case let .pick(row): return pick(row)
            case let .pickPrivately(row): return pick(row, privately: true)
            }
            return []
        case let .click(row, privately):
            return pick(row, privately: privately)
        case let .hover(row, pointer):
            if !pointerMoved, let openingPointer {
                guard hypot(pointer.x - openingPointer.x, pointer.y - openingPointer.y) >= Self.moveThreshold else {
                    return []
                }
            }
            pointerMoved = true
            if entries.indices.contains(row) {
                selection = row
            }
            return []
        case .copyButton:
            return copy()
        case .alwaysButton:
            toggleAlways()
            return []
        case .settingsButton:
            return [.close, .openSettings]
        case .lostFocus:
            return [.close]
        }
    }

    /// How far (points) the mouse has to move before hover selects.
    static let moveThreshold: CGFloat = 2

    private mutating func select(_ row: Int) {
        if entries.indices.contains(row) {
            selection = row
        }
    }

    private mutating func moveSelection(_ delta: Int) {
        guard !entries.isEmpty else { return }
        selection = (selection + delta + entries.count) % entries.count
    }

    /// A private choice makes no rule: a rule opens a normal window. If the browser has no private
    /// window Browserdoor can open, the picker stays and says so.
    private mutating func pick(_ row: Int, privately: Bool = false) -> [PickerEffect] {
        guard entries.indices.contains(row) else { return [] }
        let entry = entries[row]
        if privately {
            guard entry.target.opensPrivately else {
                withoutPrivateWindow = entry.label
                return []
            }
            return [.close, .open(links, in: entry.target, privately: true)]
        }
        let rule = always ? alwaysHost.map { [PickerEffect.addRule(host: $0, target: entry.target)] } : nil
        return [.close, .open(links, in: entry.target)] + (rule ?? [])
    }

    private mutating func toggleAlways() {
        always = alwaysHost != nil && !always
    }

    private mutating func copy() -> [PickerEffect] {
        copied = true
        return [.copy(links.map(\.absoluteString).joined(separator: "\n"))]
    }
}
