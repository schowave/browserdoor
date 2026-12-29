@testable import BrowserdoorCore
import Foundation
import Testing

struct PickerSessionTests {
    let a = URL(string: "https://a.example")!
    let b = URL(string: "https://b.example")!

    let entries: [PickerEntry] = [("w", "1"), ("c", "2"), ("p", "p"), ("s", nil)].map { id, key in
        PickerEntry(target: Target(id: id, name: id, kind: .app(URL(fileURLWithPath: "/Applications/\(id).app"))),
                    label: id, hotkey: key)
    }

    func session(default index: Int? = nil) -> PickerSession {
        PickerSession(links: [a], entries: entries, defaultIndex: index)
    }

    func key(_ code: UInt16, _ chars: String?, _ modifiers: KeyModifiers = []) -> PickerInput {
        .key(keyCode: code, characters: chars, modifiers: modifiers)
    }

    @Test func startsOnTheDefaultTarget() {
        #expect(session(default: 2).selection == 2)
        #expect(session(default: 9).selection == 0)
        #expect(session().selection == 0)
    }

    @Test func enterOpensTheSelection() {
        var s = session(default: 1)
        #expect(s.handle(key(36, "\r")) == [.close, .open([a], in: entries[1].target)])
    }

    @Test func arrowsWrapAround() {
        var s = session()
        #expect(s.handle(key(126, nil)) == [])
        #expect(s.selection == 3)
        _ = s.handle(key(125, nil))
        #expect(s.selection == 0)
    }

    @Test func hotkeysPickTheirRow() {
        var s = session()
        #expect(s.handle(key(35, "p")) == [.close, .open([a], in: entries[2].target)])
        #expect(s.handle(key(35, "P", .shift)) == [.close, .open([a], in: entries[2].target)])
        #expect(s.handle(key(0, "a")) == nil)
    }

    @Test func capsLockDoesNotBreakShortcuts() {
        var s = session()
        #expect(s.handle(key(8, "c", [.command, .ignorable])) == [.copy(a.absoluteString)])
        #expect(s.handle(key(35, "p", .ignorable)) == [.close, .open([a], in: entries[2].target)])
    }

    @Test func modifiedKeysAreNotTheSessions() {
        var s = session()
        #expect(s.handle(key(18, "1", .command)) == nil)
        #expect(s.handle(key(18, "1", .control)) == nil)
        #expect(s.handle(key(8, "c", [.command, .shift])) == nil)
    }

    @Test func escapeAndLostFocusClose() {
        var s = session()
        #expect(s.handle(key(53, "\u{1b}")) == [.close])
        #expect(s.handle(.lostFocus) == [.close])
    }

    @Test func clickAndHover() {
        var s = session()
        #expect(s.handle(.hover(row: 3, pointer: .zero)) == [])
        #expect(s.selection == 3)
        #expect(s.handle(.hover(row: 99, pointer: .zero)) == [])
        #expect(s.selection == 3)
        #expect(s.handle(.click(row: 1)) == [.close, .open([a], in: entries[1].target)])
        #expect(s.handle(.click(row: 99)) == [])
    }

    @Test func linksArrivingLaterJoinTheSession() {
        var s = session()
        s.add([b, a])
        #expect(s.links == [a, b])
        #expect(s.handle(.copyButton) == [.copy("\(a.absoluteString)\n\(b.absoluteString)")])
        #expect(s.copied)
        #expect(s.handle(.click(row: 0)) == [.close, .open([a, b], in: entries[0].target)])
    }

    @Test func emptyPickerDoesNothing() {
        var s = PickerSession(links: [a], entries: [], defaultIndex: nil)
        #expect(s.handle(key(36, "\r")) == [])
        #expect(s.handle(key(125, nil)) == [])
    }

    @Test func takesRowsDefaultAndWarningFromTheCatalog() {
        let targets = entries.map(\.target)
        let catalog = CatalogState(base: Config(defaultTarget: "p", hidden: ["c"]), targets: targets, configIsUnreadable: true)
        let s = PickerSession(links: [a], catalog: catalog)
        #expect(s.entries.map(\.id) == ["w", "p", "s"])
        #expect(s.selection == 1)
        #expect(s.configIsUnreadable)
    }

    @Test func hoverSelectsOnlyOnceTheMouseMoved() {
        var s = PickerSession(links: [a], entries: entries, defaultIndex: 2, pointer: CGPoint(x: 100, y: 100))
        _ = s.handle(.hover(row: 0, pointer: CGPoint(x: 100, y: 100)))
        _ = s.handle(.hover(row: 0, pointer: CGPoint(x: 101, y: 100)))
        #expect(s.selection == 2)
        _ = s.handle(.hover(row: 0, pointer: CGPoint(x: 100, y: 103)))
        #expect(s.selection == 0)
        // Once it has moved, the pointer may come back to where it started.
        _ = s.handle(.hover(row: 1, pointer: CGPoint(x: 100, y: 100)))
        #expect(s.selection == 1)
    }

    @Test func tabHomeAndEndMoveTheSelection() {
        var s = session(default: 1)
        _ = s.handle(key(48, "\t"))
        #expect(s.selection == 2)
        _ = s.handle(key(48, "\t", .shift))
        #expect(s.selection == 1)
        #expect(s.handle(key(48, "\t", .option)) == nil)
        _ = s.handle(key(119, nil, .ignorable))
        #expect(s.selection == 3)
        _ = s.handle(key(115, nil, .ignorable))
        #expect(s.selection == 0)
    }

    @Test func commandCommaAndTheEmptyStateButtonOpenTheSettings() {
        var s = session()
        #expect(s.handle(key(43, ",", .command)) == [.close, .openSettings])
        var empty = PickerSession(links: [a], entries: [], defaultIndex: nil)
        #expect(empty.handle(.settingsButton) == [.close, .openSettings])
        #expect(empty.handle(key(115, nil)) == [])
    }

    // MARK: Private window (SPEC 4.4)

    private func browsers() -> [PickerEntry] {
        [("chromium:com.google.Chrome:Default", "1"), ("app:com.apple.Safari", "2")].map { id, key in
            PickerEntry(target: Target(id: id, name: id, kind: .app(URL(fileURLWithPath: "/Applications/x.app"))),
                        label: id, hotkey: key)
        }
    }

    @Test func optionOpensPrivately() {
        let entries = browsers()
        let privately: [PickerEffect] = [.close, .open([a], in: entries[0].target, privately: true)]
        var s = PickerSession(links: [a], entries: entries, defaultIndex: 0)
        #expect(s.handle(key(18, "1", .option)) == privately)
        #expect(s.handle(key(18, "1", [.option, .shift])) == privately)
        #expect(s.handle(key(36, "\r", .option)) == privately)
        #expect(s.handle(.click(row: 0, privately: true)) == privately)
        #expect(s.handle(key(18, "1", [.option, .command])) == nil)
    }

    @Test func aBrowserWithoutAPrivateWindowKeepsThePickerOpenAndSaysSo() {
        var s = PickerSession(links: [a], entries: browsers(), defaultIndex: 0)
        #expect(s.withoutPrivateWindow == nil)
        #expect(s.handle(key(19, "2", .option)) == [])
        #expect(s.withoutPrivateWindow == "app:com.apple.Safari")
        // The notice goes with the selection.
        _ = s.handle(.key(keyCode: PickerKeys.downArrow, characters: nil, modifiers: []))
        #expect(s.withoutPrivateWindow == nil)
    }

    @Test func onlyKeysThatMoveTheSelectionRepeat() {
        #expect([125, 126, 48].allSatisfy(PickerSession.repeats))
        #expect(![36, 76, 53, 18, 2].contains(where: PickerSession.repeats))
    }

    // MARK: Always open here (SPEC 4.1)

    private func catalog(_ rules: [Config.Rule] = [], unreadable: Bool = false) -> CatalogState {
        CatalogState(base: Config(rules: rules), targets: browsers().map(\.target), configIsUnreadable: unreadable)
    }

    private func opener(_ id: String) -> Opener {
        Opener(pid: 1, executable: nil, bundleIds: [id], name: id)
    }

    @Test func aTickedAlwaysMakesTheChoiceARule() throws {
        let safe = try #require(URL(string: "https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fa.example%2Fx"))
        var s = PickerSession(links: [a, safe], catalog: catalog())
        #expect(s.alwaysHost == "a.example")
        let target = s.entries[1].target
        #expect(s.handle(.click(row: 1)) == [.close, .open([a, safe], in: target)])
        #expect(s.handle(.alwaysButton) == [])
        #expect(s.always)
        #expect(s.handle(.click(row: 1)) == [.close, .open([a, safe], in: target), .addRule(host: "a.example", target: target)])
        #expect(s.handle(.click(row: 0, privately: true))?.count == 2, "a private choice makes no rule")
        #expect(s.handle(key(2, "d", .command)) == [])
        #expect(!s.always)
    }

    @Test func alwaysIsOfferedOnlyWhereARuleForTheHostWouldDecide() {
        let file = URL(fileURLWithPath: "/x.html")
        #expect(PickerSession(links: [a, b], catalog: catalog()).alwaysHost == nil)
        #expect(PickerSession(links: [file], catalog: catalog()).alwaysHost == nil)
        #expect(PickerSession(links: [a], catalog: catalog(unreadable: true)).alwaysHost == nil)
        // A rule for the opener whose target is gone would still come before one for the host.
        let gone = catalog([Config.Rule(app: "com.chat", target: "gone")])
        #expect(PickerSession(links: [a], catalog: gone, openers: [opener("com.chat")]).alwaysHost == nil)
        #expect(PickerSession(links: [a], catalog: gone, openers: [opener("com.mail")]).alwaysHost == "a.example")
        let hostGone = catalog([Config.Rule(host: "a.example", target: "gone")])
        #expect(PickerSession(links: [a], catalog: hostGone).alwaysHost == "a.example")
    }

    @Test func aLinkToAnotherHostTakesAlwaysAway() {
        var s = PickerSession(links: [a], catalog: catalog())
        _ = s.handle(.alwaysButton)
        s.add([a.appendingPathComponent("more")])
        #expect(s.always)
        s.add([b])
        #expect(s.alwaysHost == nil)
        #expect(!s.always)
        #expect(s.handle(.click(row: 0))?.count == 2)
    }

    @Test func remembersTheDefaultRow() {
        #expect(session(default: 2).defaultRow == 2)
        #expect(session(default: 9).defaultRow == nil)
        #expect(session().defaultRow == nil)
    }
}
