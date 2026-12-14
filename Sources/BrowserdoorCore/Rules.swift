import Foundation

/// Which rule a link follows (SPEC 4.1). A rule names an app (the link's opener), a host (the
/// link's, exactly), or both. The most specific rule that fits wins: app and host, then app
/// alone, then host alone; of two equally specific ones, the first in the list.
public extension [Config.Rule] {
    /// The target ID the rules send `link` to when `opener` opened it, or nil.
    func target(for link: URL, from opener: Opener?) -> String? {
        let host = DomainRules.host(of: link)
        let apps = Set((opener?.bundleIds ?? []).map { $0.lowercased() })
        var best: (rank: Int, target: String)?
        for rule in self {
            guard let rank = rule.rank(host: host, apps: apps), rank > best?.rank ?? 0 else { continue }
            best = (rank, rule.target)
        }
        return best?.target
    }
}

extension Config.Rule {
    /// How specifically the rule fits a link to `host` from one of `apps` (lowercased bundle
    /// IDs): 3 app and host, 2 app alone, 1 host alone; nil if it doesn't fit.
    func rank(host: String?, apps: Set<String>) -> Int? {
        if let app, !apps.contains(app.lowercased()) {
            return nil
        }
        if let ruleHost = self.host {
            guard let host, DomainRules.normalize(ruleHost) == host else { return nil }
            return app == nil ? 1 : 3
        }
        return app == nil ? nil : 2
    }

    /// Whether the rule is the one for `app` and `host` (nil for any): the same app ignoring
    /// case, and a host that stands for the same one, or neither has a host.
    func isFor(app: String?, host: String?) -> Bool {
        guard self.app?.lowercased() == app?.lowercased() else { return false }
        guard let own = self.host, let host else { return self.host == nil && host == nil }
        let normalized = DomainRules.normalize(host)
        return normalized != nil && DomainRules.normalize(own) == normalized
    }

    /// Whether the rule can match a link at all: it names an app or a host, and its host (if
    /// any) is a host name. A hand-written `*.example.com` can't, until it is edited.
    public var canMatch: Bool {
        guard let host else { return app != nil }
        return DomainRules.normalize(host) != nil
    }
}
