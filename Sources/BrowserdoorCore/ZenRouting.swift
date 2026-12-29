import Foundation

/// Zen's default route for external links (SPEC 3.1): from Zen 1.25, links from other apps go
/// where it points, whatever `--space` says: to a space, or without a route to a little window
/// ("Little Zen"). Only `most-recent-space` leaves the choice to `--space`. The route lives in
/// `<profile>/zen-space-routing.jsonlz4`. `fixtures/zen/routing.json` pins the results; the
/// Windows app reads it too.
public enum ZenRouting {
    public static let fileName = "zen-space-routing.jsonlz4"
    /// First Zen version whose links from other apps go to Little Zen by default.
    static let littleZenVersion = [1, 25]
    static let routeKey = "defaultRouteExternal"
    static let mostRecentSpace = "most-recent-space"

    public enum WriteError: LocalizedError, Equatable {
        /// The file is there but isn't a mozLz4 JSON object; Browserdoor leaves it alone.
        case unreadable

        /// As on Windows, for the settings' error line.
        public var errorDescription: String? {
            "\(ZenRouting.fileName) can't be read"
        }
    }

    /// Whether the default route of Zen `version` overrides the space chosen in the picker, given
    /// its routing file (nil: there is none, so Zen's default, Little Zen, applies). A file that can't be read gives false:
    /// Browserdoor can't tell, and wouldn't overwrite it.
    static func overridesSpace(version: String?, routingFile data: Data?) -> Bool {
        guard Discovery.versionAtLeast(version, littleZenVersion) else { return false }
        guard let data else { return true }
        guard let object = try? routes(data) else { return false }
        return object[routeKey] as? String != mostRecentSpace
    }

    /// The routing file with the default route for external links set to the most recent space;
    /// everything else in it (Zen's routes) kept. `data` nil: there is no file yet.
    static func settingMostRecentSpace(_ data: Data?) throws(WriteError) -> Data {
        var object = try data.map(routes) ?? [:]
        object[routeKey] = mostRecentSpace
        if object["routes"] == nil {
            object["routes"] = [Any]()
        }
        guard let json = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            throw .unreadable
        }
        return MozLz4.compress(json)
    }

    private static func routes(_ data: Data) throws(WriteError) -> [String: Any] {
        guard let json = try? MozLz4.decompress(data),
              let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any]
        else { throw .unreadable }
        return object
    }
}

/// Zen's default route sends links from other apps to Little Zen or to one space, so the space
/// chosen in the picker is ignored (SPEC 3.1). `TargetCatalog.removeZenOverride` sets Zen's route back, while Zen isn't running.
public struct ZenOverride: Equatable, Sendable {
    /// The Zen app, to tell whether it is running.
    public var app: URL
    /// `zen-space-routing.jsonlz4` in the profile Browserdoor reads the spaces from.
    public var routingFile: URL
}
