import Foundation

/// User configuration, `~/.config/browserdoor/config.json`. Every field is optional.
public struct Config: Codable, Equatable, Sendable {
    public struct TargetOverride: Codable, Equatable, Sendable {
        public var label: String?
        public var hotkey: String?
        public init(label: String? = nil, hotkey: String? = nil) {
            self.label = label
            self.hotkey = hotkey
        }
    }

    public struct Zen: Codable, Equatable, Sendable {
        public var profilePath: String?
        public init(profilePath: String? = nil) {
            self.profilePath = profilePath
        }
    }

    /// A rule (SPEC 4.1): links from an app, to a host, or both, open in a target without the
    /// picker. `app` is an App ID (a bundle ID); `host` is kept as written and normalized only for
    /// matching (`DomainRules.normalize`). A rule with neither matches nothing.
    public struct Rule: Codable, Equatable, Hashable, Sendable {
        public var app: String?
        public var host: String?
        public var target: String

        public init(app: String? = nil, host: String? = nil, target: String) {
            self.app = app
            self.host = host
            self.target = target
        }

        /// An empty `app` written by hand counts as none, as in the settings.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            app = try container.decodeIfPresent(String.self, forKey: .app).flatMap { $0.isEmpty ? nil : $0 }
            host = try container.decodeIfPresent(String.self, forKey: .host)
            target = try container.decode(String.self, forKey: .target)
        }
    }

    public var defaultTarget: String?
    public var order: [String]?
    public var hidden: [String]?
    /// Bundle IDs of non-browser apps to offer as targets too.
    public var extraApps: [String]?
    public var targets: [String: TargetOverride]?
    public var zen: Zen?
    /// The rules, in the order the file has them. Up to 0.10.2 the file had `domainRules`
    /// instead; `decode` turns them into rules (`migratingDomainRules`).
    public var rules: [Rule]?

    public init(
        defaultTarget: String? = nil,
        order: [String]? = nil,
        hidden: [String]? = nil,
        extraApps: [String]? = nil,
        targets: [String: TargetOverride]? = nil,
        zen: Zen? = nil,
        rules: [Rule]? = nil
    ) {
        self.defaultTarget = defaultTarget
        self.order = order
        self.hidden = hidden
        self.extraApps = extraApps
        self.targets = targets
        self.zen = zen
        self.rules = rules
    }

    public static func fileURL(home: URL) -> URL {
        home.appendingPathComponent(".config/browserdoor/config.json")
    }

    /// Missing file → empty config. Malformed file → throws, so the user gets told.
    public static func load(from url: URL) throws -> Config {
        guard FileManager.default.fileExists(atPath: url.path) else { return Config() }
        return try decode(Data(contentsOf: url))
    }

    /// The config in `data`. A file without `rules` but with the `domainRules` of 0.9.0–0.10.2 gets
    /// those as rules; saving then writes `rules` (and a copy for older versions, see `save`).
    /// With both, `rules` wins, so a rule removed since doesn't come back. Malformed `domainRules` make the file unreadable, as
    /// they did in 0.9.0–0.10.2.
    public static func decode(_ data: Data) throws -> Config {
        var config = try JSONDecoder().decode(Config.self, from: data)
        if config.rules == nil, let domainRules = try JSONDecoder().decode(LegacyRules.self, from: data).domainRules {
            config.rules = migratingDomainRules(domainRules)
        }
        return config
    }

    /// The `domainRules` of 0.9.0–0.10.2 as rules: one per key, host as written, in the order those versions
    /// read them (`DomainRules.precedes`), so of two keys for the same host the first still wins.
    public static func migratingDomainRules(_ domainRules: [String: String]) -> [Rule] {
        domainRules.keys.sorted(by: DomainRules.precedes).map { Rule(host: $0, target: domainRules[$0]!) }
    }

    /// The copy of `rules` that a save writes as `domainRules` for versions before `rules`
    /// (macOS 0.10.2 and older): those drop `rules` when they save, and would lose every rule.
    /// The rules without an app, host as written → target; of rules for the same host only the
    /// first, which is the one that wins. Nil without such rules. To be removed (issue #18).
    public static func domainRulesForOlderVersions(_ rules: [Rule]) -> [String: String]? {
        var hosts = Set<String>()
        var copy: [String: String] = [:]
        for rule in rules where rule.app == nil {
            if let host = rule.host, hosts.insert(DomainRules.normalize(host) ?? host).inserted {
                copy[host] = rule.target
            }
        }
        return copy.isEmpty ? nil : copy
    }

    /// What 0.9.0–0.10.2 wrote and later versions only read.
    private struct LegacyRules: Decodable {
        var domainRules: [String: String]?
    }

    /// The file's content: the config, and the copy of its rules for older versions.
    private struct Saved: Encodable {
        let config: Config

        enum Key: CodingKey { case domainRules }

        func encode(to encoder: Encoder) throws {
            try config.encode(to: encoder)
            var container = encoder.container(keyedBy: Key.self)
            try container.encodeIfPresent(Config.domainRulesForOlderVersions(config.rules ?? []), forKey: .domainRules)
        }
    }

    /// Writes the config as pretty, key-sorted JSON (stable diffs for dotfiles), atomically,
    /// with `domainRulesForOlderVersions` as `domainRules`.
    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(Saved(config: self)).write(to: url, options: .atomic)
    }
}

extension Config {
    /// A label that differs from the detected name, or nil.
    static func customLabel(_ label: String?, detected: String) -> String? {
        guard let label, !label.isEmpty, label != detected else { return nil }
        return label
    }

    /// A single-character hotkey, lowercased, or nil.
    static func customHotkey(_ hotkey: String?) -> Character? {
        guard let hotkey, hotkey.count == 1, let key = hotkey.lowercased().first else { return nil }
        return key
    }

    /// `discovered` in config order: listed IDs first, the rest in discovery order.
    func ordered(_ discovered: [Target]) -> [Target] {
        let rank = Dictionary((order ?? []).enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return discovered.enumerated().sorted { a, b in
            switch (rank[a.element.id], rank[b.element.id]) {
            case let (ra?, rb?): ra < rb
            case (.some, nil): true
            case (nil, .some): false
            case (nil, nil): a.offset < b.offset
            }
        }.map(\.element)
    }
}
