import Foundation

/// Which rule a link follows (SPEC 4.1). A rule names an app (the link's opener), a host (the
/// link's, exactly), or both. The most specific rule that fits wins: app and host, then app
/// alone, then host alone; of two equally specific ones, the first in the list.
public extension [Config.Rule] {
    /// The target ID the rules send `link` to when `opener` opened it, or nil.
    func target(for link: URL, from opener: Opener?) -> String? {
        rule(for: link, from: opener)?.target
    }

    /// The host a new rule for `link` can name so that later links like it follow that rule
    /// ("Always open … here" in the picker, SPEC 4.1). Nil if the link has no host name, or if a
    /// rule for its opener fits, which would still win over one for the host alone.
    func hostForNewRule(for link: URL, from opener: Opener?) -> String? {
        rule(for: link, from: opener)?.app == nil ? DomainRules.host(of: SafeLinks.destination(of: link)) : nil
    }

    /// A Safe Link counts as the link wrapped in it; a rule for its own host still fits, but of
    /// two equally specific ones the rule for the wrapped link's host wins (SPEC 4.3).
    private func rule(for link: URL, from opener: Opener?) -> Config.Rule? {
        let destination = DomainRules.host(of: SafeLinks.destination(of: link))
        let own = SafeLinks.isWrapped(link) ? DomainRules.host(of: link) : nil
        let apps = Set((opener?.bundleIds ?? []).map { $0.lowercased() })
        var best: (rank: Int, rule: Config.Rule)?
        for rule in self {
            let ranks = [
                rule.rank(host: destination, apps: apps).map { $0 * 2 + 1 },
                own.flatMap { rule.rank(host: $0, apps: apps) }.map { $0 * 2 },
            ]
            guard let rank = ranks.compactMap(\.self).max(), rank > best?.rank ?? 0 else { continue }
            best = (rank, rule)
        }
        return best?.rule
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
