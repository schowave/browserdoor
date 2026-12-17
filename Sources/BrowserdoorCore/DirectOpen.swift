import Foundation

/// A direct open (SPEC 4.1): links the rules send to one target, held for `window` so
/// links that follow join them before they open. The app feeds it links that arrive while no
/// picker is open, starts a timer for each hold and opens what `expire` hands back.
public struct DirectOpen {
    /// How long a direct open waits for links that follow.
    public static let window: Duration = .milliseconds(300)

    /// Links waiting to open in `target`. `number` tells this hold from a later one.
    public struct Held {
        public let number: UInt64
        public let links: [URL]
        public let target: Target
        /// The app each link came from (if known), by index.
        public let openers: [Opener?]
        /// The catalog the links were matched against, so links that follow don't discover again.
        let catalog: CatalogState
    }

    /// What to do with links that arrived.
    public enum Decision {
        /// Start a timer for `window`, then call `expire(number)`.
        case hold(number: UInt64)
        /// Show the picker with these links (held ones first) and this catalog.
        /// `openers` are the apps they came from, by index.
        case picker(links: [URL], openers: [Opener?], catalog: CatalogState)
    }

    public private(set) var held: Held?
    private var holds: UInt64 = 0

    public init() {}

    /// Links arrived while no picker is open. Held links join them, ahead of them, and the rules
    /// decide again for all; `discover` runs only when nothing is held.
    /// `opener` is the app the links came from, if known.
    public mutating func arrive(_ urls: [URL], from opener: Opener? = nil, discover: () -> CatalogState) -> Decision {
        let joined = held.take()
        let links = (joined?.links ?? []) + urls
        let openers = (joined?.openers ?? []) + Array(repeating: opener, count: urls.count)
        let catalog = joined?.catalog ?? discover()
        guard let target = catalog.directTarget(for: links, openers: openers) else {
            return .picker(links: links, openers: openers, catalog: catalog)
        }
        holds += 1
        held = Held(number: holds, links: links, target: target, openers: openers, catalog: catalog)
        return .hold(number: holds)
    }

    /// The timer of hold `number` ran out: the links to open now, or nil if links joined since.
    public mutating func expire(_ number: UInt64) -> Held? {
        guard held?.number == number else { return nil }
        return held.take()
    }

    /// Browserdoor quits: the held links, to open now instead of losing them.
    public mutating func flush() -> Held? {
        held.take()
    }
}

private extension Optional {
    mutating func take() -> Wrapped? {
        defer { self = nil }
        return self
    }
}
