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
    }

    public var defaultTarget: String?
    public var order: [String]?
    public var hidden: [String]?
    /// Bundle IDs of non-browser apps to offer as targets too.
    public var extraApps: [String]?
    public var targets: [String: TargetOverride]?
    public var zen: Zen?
    /// The rules, in the order the file has them. Up to 0.9.0 the file had `domainRules`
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

    /// The config in `data`. A file without `rules` but with the `domainRules` of 0.9.0 gets
    /// those as rules; saving then writes only `rules`. With both, `rules` wins, so a rule
    /// removed since doesn't come back. Malformed `domainRules` make the file unreadable, as
    /// they did in 0.9.0.
    public static func decode(_ data: Data) throws -> Config {
        var config = try JSONDecoder().decode(Config.self, from: data)
        if config.rules == nil, let domainRules = try JSONDecoder().decode(LegacyRules.self, from: data).domainRules {
            config.rules = migratingDomainRules(domainRules)
        }
        return config
    }

    /// The `domainRules` of 0.9.0 as rules: one per key, host as written, in the order 0.9.0
    /// read them (`DomainRules.precedes`), so of two keys for the same host the first still wins.
    public static func migratingDomainRules(_ domainRules: [String: String]) -> [Rule] {
        domainRules.keys.sorted(by: DomainRules.precedes).map { Rule(host: $0, target: domainRules[$0]!) }
    }

    /// What 0.9.0 wrote and later versions only read.
    private struct LegacyRules: Decodable {
        var domainRules: [String: String]?
    }

    /// Writes the config as pretty, key-sorted JSON (stable diffs for dotfiles), atomically.
    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: url, options: .atomic)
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
