@testable import BrowserdoorCore
import Foundation
import Testing

/// Rules for the app a link came from: the helper-in-app lookup, which rule wins, and how a
/// direct open keeps each link's opener.
struct OpenerTests {
    let configURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("browserdoor-openers-\(UUID().uuidString)/config.json")

    let onePassword = Opener(pid: 10, executable: "/Applications/1Password.app/Contents/MacOS/1Password",
                             bundleIds: ["com.1password.1password"], name: "1Password")
    let helper = Opener(pid: 11, executable: nil,
                        bundleIds: ["com.1password.browser-helper", "com.1password.1password"], name: "1Password")
    let teams = Opener(pid: 12, executable: nil, bundleIds: ["com.microsoft.teams2"], name: "Microsoft Teams")

    let login = URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize?client_id=x")!
    let site = URL(string: "https://example.com/")!

    func catalog(_ rules: Config.Rule...) throws -> CatalogState {
        try Config(rules: rules).save(to: configURL)
        return TargetCatalog(environment: sampleEnvironment(), configURL: configURL).load()
    }

    @Test func appBundlePathsAreInnermostFirst() {
        let path = "/Applications/1Password.app/Contents/Library/LoginItems/1Password Browser Helper.app/Contents/MacOS/1Password Browser Helper"
        #expect(Opener.appBundlePaths(containing: path) == [
            "/Applications/1Password.app/Contents/Library/LoginItems/1Password Browser Helper.app",
            "/Applications/1Password.app",
        ])
        #expect(Opener.appBundlePaths(containing: "/usr/bin/open").isEmpty)
    }

    @Test func theMostSpecificRuleWins() {
        let rules = [
            Config.Rule(host: "login.microsoftonline.com", target: "zen:{cccc}"),
            Config.Rule(app: "com.1password.1password", target: "zen:{bbbb}"),
            Config.Rule(app: "COM.1Password.1Password", host: "Login.MicrosoftOnline.com.", target: "zen:{aaaa}"),
        ]
        #expect(rules.target(for: login, from: onePassword) == "zen:{aaaa}")
        #expect(rules.target(for: login, from: helper) == "zen:{aaaa}")
        #expect(rules.target(for: site, from: onePassword) == "zen:{bbbb}")
        #expect(rules.target(for: login, from: teams) == "zen:{cccc}")
        #expect(rules.target(for: login, from: nil) == "zen:{cccc}")
        #expect(rules.target(for: site, from: teams) == nil)
    }

    @Test func ofEquallySpecificRulesTheFirstWins() {
        let rules = [
            Config.Rule(app: "com.1password.1password", target: "zen:{aaaa}"),
            Config.Rule(app: "com.1password.browser-helper", target: "zen:{bbbb}"),
        ]
        #expect(rules.target(for: site, from: helper) == "zen:{aaaa}")
    }

    @Test func anAppRuleNeedsAKnownOpener() throws {
        let rules = [Config.Rule(app: "com.1password.1password", target: "zen:{aaaa}")]
        let unknown = Opener(pid: 13, executable: nil, bundleIds: [], name: "pid 13")
        #expect(rules.target(for: site, from: unknown) == nil)
        #expect(try rules.target(for: #require(URL(string: "file:///Users/test/a.html")), from: onePassword) == "zen:{aaaa}")
    }

    @Test func aBatchOpensDirectlyOnlyIfEveryLinkGoesToTheSameTarget() throws {
        let state = try catalog(
            Config.Rule(app: "com.1password.1password", target: "zen:{aaaa}"),
            Config.Rule(host: "login.microsoftonline.com", target: "zen:{bbbb}")
        )
        #expect(state.directTarget(for: [site], openers: [onePassword])?.id == "zen:{aaaa}")
        #expect(state.directTarget(for: [login], openers: [teams])?.id == "zen:{bbbb}")
        #expect(state.directTarget(for: [login])?.id == "zen:{bbbb}")
        #expect(state.directTarget(for: [site, login], openers: [onePassword, teams]) == nil)
        #expect(state.directTarget(for: [site], openers: [teams]) == nil)
    }

    @Test func settingAnAppRuleWithAndWithoutHost() throws {
        var state = try catalog()
        #expect(state.setRule(app: "com.1password.1password", host: "", target: "zen:{aaaa}") == 0)
        #expect(state.setRule(app: "com.1password.1password", host: "https://login.microsoftonline.com/x", target: "zen:{bbbb}") == 1)
        #expect(state.setRule(app: "COM.1PASSWORD.1PASSWORD", host: nil, target: "zen:{cccc}") == 0)
        #expect(state.rules == [
            Config.Rule(app: "COM.1PASSWORD.1PASSWORD", target: "zen:{cccc}"),
            Config.Rule(app: "com.1password.1password", host: "login.microsoftonline.com", target: "zen:{bbbb}"),
        ])
        #expect(state.ruleRows.map(\.app) == ["COM.1PASSWORD.1PASSWORD", "com.1password.1password"])
        state.setRuleTarget(at: 1, to: "zen:{aaaa}")
        #expect(state.rules[1].target == "zen:{aaaa}")
    }

    @Test func editingARuleChangesItsAppAndHostInPlace() throws {
        var state = try catalog(
            Config.Rule(host: "VPN.Example.com.", target: "zen:{aaaa}"),
            Config.Rule(host: "mail.example.com", target: "zen:{bbbb}")
        )
        // The same host, written another way, stays as written; the app is new.
        #expect(state.editRule(at: 0, app: "com.1password.1password", host: "vpn.example.com") == 0)
        #expect(state.rules[0] == Config.Rule(app: "com.1password.1password", host: "VPN.Example.com.", target: "zen:{aaaa}"))
        // Another host is normalized; no host is any host once an app is set.
        #expect(state.editRule(at: 0, app: "com.1password.1password", host: " https://Login.MicrosoftOnline.com/x ") == 0)
        #expect(state.rules[0].host == "login.microsoftonline.com")
        #expect(state.editRule(at: 0, app: "com.1password.1password", host: "") == 0)
        #expect(state.rules[0] == Config.Rule(app: "com.1password.1password", target: "zen:{aaaa}"))
        #expect(state.rules[1] == Config.Rule(host: "mail.example.com", target: "zen:{bbbb}"))
    }

    @Test func editingIntoAnotherRulesAppAndHostReplacesThatOne() throws {
        var state = try catalog(
            Config.Rule(host: "mail.example.com", target: "zen:{bbbb}"),
            Config.Rule(app: "com.1password.1password", target: "zen:{aaaa}")
        )
        #expect(state.editRule(at: 1, app: nil, host: "MAIL.example.com") == 0)
        #expect(state.rules == [Config.Rule(host: "mail.example.com", target: "zen:{aaaa}")])
    }

    @Test func refusedEditsChangeNothing() throws {
        let rule = Config.Rule(app: "com.1password.1password", host: "vpn.example.com", target: "zen:{aaaa}")
        var state = try catalog(rule)
        #expect(state.editRule(at: 0, app: nil, host: "") == nil)
        #expect(state.editRule(at: 0, app: nil, host: "*.example.com") == nil)
        #expect(state.editRule(at: 0, app: "com.1password.1password", host: "10.0.0.1") == nil)
        #expect(state.editRule(at: 3, app: nil, host: "vpn.example.com") == nil)
        #expect(state.rules == [rule])
    }

    @Test func aRuleThatMatchedNothingWorksOnceEdited() throws {
        var state = try catalog(Config.Rule(host: "*.example.com", target: "zen:{aaaa}"))
        #expect(state.ruleRows.map(\.canMatch) == [false])
        #expect(state.editRule(at: 0, app: nil, host: "a.example.com") == 0)
        #expect(state.ruleRows.map(\.canMatch) == [true])
        #expect(try state.directTarget(for: [#require(URL(string: "https://a.example.com/"))])?.id == "zen:{aaaa}")
    }

    @Test func linksThatFollowKeepTheirOpener() throws {
        let state = try catalog(Config.Rule(app: "com.1password.1password", target: "zen:{aaaa}"))
        var direct = DirectOpen()
        guard case let .hold(first) = direct.arrive([site], from: onePassword, discover: { state }) else {
            Issue.record("a link from 1Password is held")
            return
        }
        #expect(direct.expire(first)?.target.id == "zen:{aaaa}")

        _ = direct.arrive([site], from: onePassword, discover: { state })
        guard case let .picker(links, openers, _) = direct.arrive([login], from: teams, discover: { state }) else {
            Issue.record("a link from Teams turns the batch into a picker")
            return
        }
        #expect(links == [site, login])
        #expect(openers == [onePassword, teams])
    }
}
