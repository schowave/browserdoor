import Foundation

/// Hosts for rules (SPEC 4.1): the host a link goes to, and the host a rule typed in the settings
/// stands for. A rule names one exact host, so only a host name qualifies: no IP address (the
/// URL parsers of the two apps read IPv4 forms differently), no IPv6, no pattern.
/// `fixtures/domain-rules/cases.json` pins the results; the Windows app reads it too.
enum DomainRules {
    /// The host a rule stands for, from what was typed (or a key in the config file): trimmed,
    /// read as a URL (`https://` in front if it has no scheme, so `host:port/path` gives the
    /// host), then taken as a link's host is. Nil if that is no host name or the scheme isn't
    /// `http`/`https`. A normalized host normalizes to itself.
    static func normalize(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = trimmed.contains("://") ? trimmed : "https://" + trimmed
        return URL(string: text).flatMap(host(of:))
    }

    /// The host a rule has to name for `link` to match it: an `http`/`https` link's host as
    /// Foundation parsed it (Punycode for non-ASCII; a host percent-encoded in the link stays
    /// Unicode, so it matches no rule), lowercased, without one trailing dot.
    /// Nil for other links, IP addresses and anything else that is no host name.
    static func host(of link: URL) -> String? {
        guard let scheme = link.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = link.host(percentEncoded: false)?.lowercased()
        else { return nil }
        if host.hasSuffix(".") {
            host.removeLast()
        }
        return isHostName(host) ? host : nil
    }

    /// Labels of host-name characters, none of them empty, the last no number (which would
    /// make the host an IPv4 address to a browser: `127.1`, `0x7f.0.0.1`).
    private static func isHostName(_ host: String) -> Bool {
        let characters = host.unicodeScalars.allSatisfy { $0 != ":" && LinkDisplay.hostCharacters.contains($0) }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard characters, let last = labels.last, !labels.contains(where: \.isEmpty) else { return false }
        return !isNumber(last)
    }

    /// What the URL standard reads as one part of an IPv4 address: decimal digits, or `0x`
    /// and hex digits. (`label` holds only host-name characters, all ASCII.)
    private static func isNumber(_ label: Substring) -> Bool {
        label.hasPrefix("0x") ? label.dropFirst(2).allSatisfy(\.isHexDigit) : label.allSatisfy(\.isNumber)
    }

    /// The order keys are read in, the same as on Windows (whose map sorts by UTF-8 bytes):
    /// of two keys for the same host, the first wins.
    static func precedes(_ a: String, _ b: String) -> Bool {
        a.utf8.lexicographicallyPrecedes(b.utf8)
    }
}
