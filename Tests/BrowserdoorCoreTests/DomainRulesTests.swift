@testable import BrowserdoorCore
import Foundation
import Testing

/// Rules through the catalog, against a temporary config file and the sample machine: which
/// links skip the picker, how the settings edit the rules, and the move from the domainRules of 0.9.0–0.10.2. How hosts are read and
/// matched is pinned by the shared fixture (`SharedFixtureTests`).
struct DomainRulesTests {
    let configURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("browserdoor-domains-\(UUID().uuidString)/config.json")

    func catalog() -> TargetCatalog {
        TargetCatalog(environment: sampleEnvironment(), configURL: configURL)
    }

    func links(_ strings: String...) -> [URL] {
        strings.compactMap(URL.init(string:))
    }

    func write(_ json: String) throws {
        try FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: configURL)
    }

    @Test func withoutRulesEveryLinkShowsThePicker() {
        let state = catalog().load()
        #expect(state.rules.isEmpty)
        #expect(state.ruleRows.isEmpty)
        #expect(state.directTarget(for: links("https://vpn.example.com/")) == nil)
        #expect(state.directTarget(for: links("https://example.com/", "file:///Users/test/a.html")) == nil)
        #expect(state.directTarget(for: []) == nil)
    }

    @Test func aRuledLinkOpensInItsTarget() {
        var state = catalog().load()
        state.setRule(app: nil, host: "vpn.example.com", target: "zen:{aaaa}")
        state.setRule(app: nil, host: "mail.example.com", target: "zen:{aaaa}")
        #expect(state.directTarget(for: links("https://vpn.example.com/login"))?.id == "zen:{aaaa}")
        #expect(state.directTarget(for: links("https://vpn.example.com/", "https://mail.example.com/"))?.id == "zen:{aaaa}")
    }

    @Test func mixedBatchesShowThePicker() {
        var state = catalog().load()
        state.setRule(app: nil, host: "vpn.example.com", target: "zen:{aaaa}")
        state.setRule(app: nil, host: "mail.example.com", target: "zen:{bbbb}")
        #expect(state.directTarget(for: links("https://vpn.example.com/", "https://mail.example.com/")) == nil)
        #expect(state.directTarget(for: links("https://vpn.example.com/", "https://example.org/")) == nil)
    }

    @Test func aHiddenTargetStillOpens() {
        var state = catalog().load()
        state.setHidden("zen:{aaaa}", true)
        state.setRule(app: nil, host: "vpn.example.com", target: "zen:{aaaa}")
        #expect(!state.pickerEntries.contains { $0.id == "zen:{aaaa}" })
        #expect(state.directTarget(for: links("https://vpn.example.com/"))?.id == "zen:{aaaa}")
    }

    @Test func aRuleForATargetThatIsGoneShowsThePickerAndIsKept() throws {
        let rules = [Config.Rule(host: "vpn.example.com", target: "zen:{gone}")]
        try Config(rules: rules).save(to: configURL)
        let state = catalog().load()
        #expect(state.directTarget(for: links("https://vpn.example.com/")) == nil)
        #expect(state.ruleRows == [RuleRow(index: 0, host: "vpn.example.com", targetID: "zen:{gone}", targetName: nil, canMatch: true)])
        try catalog().save(state)
        #expect(try Config.load(from: configURL).rules == rules)
    }

    @Test func aHandWrittenHostMatchesAndIsSavedAsWritten() throws {
        try write(#"{"rules": [{"host": "VPN.Example.com.", "target": "zen:{bbbb}"}]}"#)
        var state = catalog().load()
        #expect(state.directTarget(for: links("https://vpn.example.com/"))?.id == "zen:{bbbb}")
        #expect(state.ruleRows == [RuleRow(index: 0, host: "VPN.Example.com.", targetID: "zen:{bbbb}", targetName: "Home", canMatch: true)])
        state.rename("zen:{aaaa}", to: "Kunde")
        try catalog().save(state)
        #expect(try Config.load(from: configURL).rules == [Config.Rule(host: "VPN.Example.com.", target: "zen:{bbbb}")])
    }

    @Test func aHandWrittenRuleThatMatchesNothingCanOnlyBeRemoved() throws {
        try write(#"{"rules": [{"host": "*.example.com", "target": "zen:{bbbb}"}, {"target": "zen:{aaaa}"}]}"#)
        var state = catalog().load()
        #expect(state.directTarget(for: links("https://a.example.com/")) == nil)
        #expect(state.ruleRows.map(\.canMatch) == [false, false])
        #expect(state.setRule(app: nil, host: "*.example.com", target: "zen:{aaaa}") == nil)
        state.removeRule(at: 1)
        state.removeRule(at: 0)
        #expect(state.rules.isEmpty)
    }

    @Test func ofTwoRulesForOneHostTheFirstWins() throws {
        try write(#"{"rules": [{"host": "VPN.example.com", "target": "zen:{bbbb}"}, {"host": "vpn.example.com", "target": "zen:{aaaa}"}]}"#)
        let state = catalog().load()
        #expect(state.directTarget(for: links("https://vpn.example.com/"))?.id == "zen:{bbbb}")
        #expect(state.ruleRows.map(\.host) == ["VPN.example.com", "vpn.example.com"])
    }

    @Test func settingARuleNormalizesAndReplacesTheRuleForTheSameHostInPlace() {
        var state = catalog().load()
        state.rules = [
            Config.Rule(host: "VPN.Example.com.", target: "zen:{aaaa}"),
            Config.Rule(host: "mail.example.com", target: "zen:{aaaa}"),
            Config.Rule(app: "com.1password.1password", host: "vpn.example.com", target: "zen:{aaaa}"),
            Config.Rule(host: "vpn.example.com", target: "zen:{aaaa}"),
        ]
        let index = state.setRule(app: nil, host: " https://vpn.example.com:8443/login ", target: "zen:{bbbb}")
        #expect(index == 0)
        #expect(state.rules == [
            Config.Rule(host: "vpn.example.com", target: "zen:{bbbb}"),
            Config.Rule(host: "mail.example.com", target: "zen:{aaaa}"),
            Config.Rule(app: "com.1password.1password", host: "vpn.example.com", target: "zen:{aaaa}"),
        ])
    }

    @Test func refusedInputChangesNothing() {
        var state = catalog().load()
        state.setRule(app: nil, host: "vpn.example.com", target: "zen:{aaaa}")
        for input in ["", "  ", "*.example.com", "10.0.0.1", "[::1]", "ftp://vpn.example.com", "vpn example.com"] {
            #expect(state.setRule(app: nil, host: input, target: "zen:{bbbb}") == nil, "\(input)")
            #expect(state.setRule(app: "com.1password.1password", host: input.isEmpty || input == "  " ? "x y" : input,
                                  target: "zen:{bbbb}") == nil, "\(input)")
        }
        #expect(state.rules == [Config.Rule(host: "vpn.example.com", target: "zen:{aaaa}")])
    }

    @Test func rulesRoundTripAndCanBeRemoved() throws {
        var state = catalog().load()
        state.setRule(app: nil, host: "vpn.example.com", target: "zen:{aaaa}")
        try catalog().save(state)
        var reloaded = catalog().load()
        #expect(reloaded.directTarget(for: links("https://vpn.example.com/"))?.id == "zen:{aaaa}")
        reloaded.removeRule(at: 0)
        #expect(reloaded.directTarget(for: links("https://vpn.example.com/")) == nil)
        try catalog().save(reloaded)
        #expect(try Config.load(from: configURL).rules == nil)
    }

    @Test func savingAConfigWithoutRulesWritesNoRulesKey() throws {
        var state = catalog().load()
        state.rename("zen:{aaaa}", to: "Kunde")
        try catalog().save(state)
        let text = try String(contentsOf: configURL, encoding: .utf8)
        #expect(!text.contains("rules") && !text.contains("domainRules"))
    }

    @Test func rulesThatAreMalformedMakeTheConfigUnreadable() throws {
        for json in [#"{"rules": {"a.com": "zen:{aaaa}"}}"#, #"{"rules": [{"host": "a.com"}]}"#, #"{"domainRules": {"a.com": 5}}"#] {
            try write(json)
            let state = catalog().load()
            #expect(state.configIsUnreadable, "\(json)")
            #expect(state.directTarget(for: links("https://a.com/")) == nil)
        }
    }

    // MARK: Migration from the domainRules of 0.9.0–0.10.2

    @Test func domainRulesBecomeRulesInTheOrder090ReadThem() throws {
        try write(#"{"domainRules": {"vpn.example.com": "zen:{aaaa}", "VPN.example.com": "zen:{bbbb}", "*.x.com": "zen:{aaaa}"}}"#)
        let state = catalog().load()
        #expect(!state.configIsUnreadable)
        #expect(state.rules == [
            Config.Rule(host: "*.x.com", target: "zen:{aaaa}"),
            Config.Rule(host: "VPN.example.com", target: "zen:{bbbb}"),
            Config.Rule(host: "vpn.example.com", target: "zen:{aaaa}"),
        ])
        // As in 0.9.0–0.10.2, of two keys for one host the first in sorted order wins.
        #expect(state.directTarget(for: links("https://vpn.example.com/"))?.id == "zen:{bbbb}")
    }

    @Test func theFileKeepsDomainRulesUntilTheFirstSaveWhichWritesRulesAndACopyForOlderVersions() throws {
        let legacy = #"{"defaultTarget": "zen:{aaaa}", "domainRules": {"vpn.example.com": "zen:{aaaa}"}}"#
        try write(legacy)
        var state = catalog().load()
        #expect(try String(contentsOf: configURL, encoding: .utf8) == legacy)
        state.setRule(app: "com.1password.1password", host: "login.microsoftonline.com", target: "zen:{bbbb}")
        try catalog().save(state)
        // 0.10.2 and older read the copy: the domain rule, not the opener rule they can't express.
        let file = try JSONSerialization.jsonObject(with: Data(contentsOf: configURL)) as? [String: Any]
        #expect(file?["domainRules"] as? [String: String] == ["vpn.example.com": "zen:{aaaa}"])
        let saved = try Config.load(from: configURL)
        #expect(saved.defaultTarget == "zen:{aaaa}")
        #expect(saved.rules == [
            Config.Rule(host: "vpn.example.com", target: "zen:{aaaa}"),
            Config.Rule(app: "com.1password.1password", host: "login.microsoftonline.com", target: "zen:{bbbb}"),
        ])
    }

    @Test func withBothKeysRulesWinSoARemovedRuleStaysRemoved() throws {
        try write(#"{"rules": [], "domainRules": {"vpn.example.com": "zen:{aaaa}"}}"#)
        let state = catalog().load()
        #expect(state.rules.isEmpty)
        #expect(state.directTarget(for: links("https://vpn.example.com/")) == nil)
    }

    // MARK: Direct open (the 0.3 s batch window)

    /// A catalog with rules to two spaces.
    func ruledCatalog() -> CatalogState {
        var state = catalog().load()
        state.setRule(app: nil, host: "vpn.example.com", target: "zen:{aaaa}")
        state.setRule(app: nil, host: "mail.example.com", target: "zen:{aaaa}")
        state.setRule(app: nil, host: "wiki.example.com", target: "zen:{bbbb}")
        return state
    }

    func holdNumber(_ decision: DirectOpen.Decision) -> UInt64? {
        if case let .hold(number) = decision {
            number
        } else {
            nil
        }
    }

    @Test func aDirectOpenHoldsItsLinksUntilTheWindowEnds() throws {
        var direct = DirectOpen()
        let decision = direct.arrive(links("https://vpn.example.com/"), discover: ruledCatalog)
        let number = try #require(holdNumber(decision))
        #expect(direct.held != nil)
        let expired = direct.expire(number)
        let held = try #require(expired)
        #expect(held.links == links("https://vpn.example.com/"))
        #expect(held.target.id == "zen:{aaaa}")
        #expect(direct.held == nil)
        let again = direct.expire(number)
        #expect(again == nil, "a hold opens once")
    }

    @Test func linksThatFollowJoinTheHeldOnesAndReuseTheirCatalog() throws {
        var direct = DirectOpen()
        let firstDecision = direct.arrive(links("https://vpn.example.com/"), discover: ruledCatalog)
        let first = try #require(holdNumber(firstDecision))
        let joined = direct.arrive(links("https://mail.example.com/")) {
            Issue.record("held links keep their catalog")
            return ruledCatalog()
        }
        let second = try #require(holdNumber(joined))
        let stale = direct.expire(first)
        #expect(stale == nil, "the first timer is stale once links joined")
        let expired = direct.expire(second)
        let held = try #require(expired)
        #expect(held.links == links("https://vpn.example.com/", "https://mail.example.com/"))
    }

    @Test(arguments: ["https://wiki.example.com/", "https://example.org/"])
    func aLinkThatFollowsToElsewhereShowsThePickerWithEveryLink(other: String) throws {
        var direct = DirectOpen()
        let firstDecision = direct.arrive(links("https://vpn.example.com/"), discover: ruledCatalog)
        let first = try #require(holdNumber(firstDecision))
        guard case let .picker(shown, _, _) = direct.arrive(links(other), discover: ruledCatalog) else {
            Issue.record("\(other) goes elsewhere")
            return
        }
        #expect(shown == links("https://vpn.example.com/", other))
        #expect(direct.held == nil)
        let stale = direct.expire(first)
        #expect(stale == nil, "the picker has the links now")
    }

    @Test func linksWithoutRulesShowThePickerAndQuittingFlushesHeldOnes() {
        var direct = DirectOpen()
        guard case let .picker(shown, _, _) = direct.arrive(links("https://example.org/"), discover: ruledCatalog) else {
            Issue.record("no rule covers example.org")
            return
        }
        #expect(shown == links("https://example.org/"))
        let nothing = direct.flush()
        #expect(nothing == nil)
        _ = direct.arrive(links("https://vpn.example.com/"), discover: ruledCatalog)
        let flushed = direct.flush()
        #expect(flushed?.target.id == "zen:{aaaa}")
        #expect(direct.held == nil)
    }
}
