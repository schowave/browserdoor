import Foundation

/// Microsoft Safe Links (SPEC 4.3): Outlook and Teams wrap links in
/// `https://<region>.safelinks.protection.outlook.com/?url=<the real link>&…`, so every link would
/// show and match the same host. Browserdoor reads the real link from the URL, without any
/// request, to show it and to match rules; the wrapped link is what opens, so Microsoft's check
/// when it is clicked stays in place. `fixtures/safe-links/cases.json` pins the results; the
/// Windows app reads it too.
public enum SafeLinks {
    static let host = "safelinks.protection.outlook.com"

    /// Where `link` leads: the link wrapped in it, or `link` itself if it isn't a Safe Link.
    public static func destination(of link: URL) -> URL {
        wrapped(in: link) ?? link
    }

    /// Whether `link` is a Safe Link whose real link is known.
    public static func isWrapped(_ link: URL) -> Bool {
        wrapped(in: link) != nil
    }

    /// The `http`/`https` link in the `url` parameter of a Safe Link; nil for anything else.
    private static func wrapped(in link: URL) -> URL? {
        guard let host = DomainRules.host(of: link), host == Self.host || host.hasSuffix("." + Self.host),
              let query = URLComponents(url: link, resolvingAgainstBaseURL: false)?.percentEncodedQuery,
              let parameter = query.split(separator: "&").first(where: { $0.hasPrefix("url=") }),
              let text = parameter.dropFirst("url=".count).removingPercentEncoding,
              let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let wrappedHost = url.host(percentEncoded: false),
              !wrappedHost.isEmpty
        else { return nil }
        return url
    }
}
