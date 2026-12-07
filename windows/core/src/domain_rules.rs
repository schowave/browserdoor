//! Domain rules (SPEC 4.1): the host a link goes to, and the host a rule typed in the settings
//! stands for. A rule names one exact host, so only a host name qualifies: no IP address (the
//! URL parsers of the two apps read IPv4 forms differently), no IPv6, no pattern.
//! `fixtures/domain-rules/cases.json` pins the results; the macOS app reads it too.

use url::{Host, Url};

/// The host a rule stands for, from what was typed (or a key in the config file): trimmed,
/// read as a URL (`https://` in front if it has no scheme, so `host:port/path` gives the host),
/// then taken as a link's host is. None if that is no host name or the scheme isn't
/// `http`/`https`. A normalized host normalizes to itself.
pub fn normalize(input: &str) -> Option<String> {
    let input = input.trim();
    if input.contains("://") { host_of(input) } else { host_of(&format!("https://{input}")) }
}

/// The host a rule has to name for `link` to match it: an `http`/`https` link's host as the URL
/// parser gives it (lowercase, Punycode for non-ASCII), without one trailing dot. None for other
/// links, IP addresses and anything else that is no host name.
pub fn host_of(link: &str) -> Option<String> {
    let url = Url::parse(link).ok()?;
    if !matches!(url.scheme(), "http" | "https") {
        return None;
    }
    let Some(Host::Domain(domain)) = url.host() else { return None };
    let host = domain.strip_suffix('.').unwrap_or(domain).to_ascii_lowercase();
    is_host_name(&host).then_some(host)
}

/// Labels of host-name characters, none of them empty, the last no number (which would make the
/// host an IPv4 address to a browser: `127.1`, `0x7f.0.0.1`).
fn is_host_name(host: &str) -> bool {
    host.chars().all(is_host_character)
        && !host.split('.').any(str::is_empty)
        && host.rsplit('.').next().is_some_and(|last| !is_number(last))
}

/// What a host name consists of after IDNA: ASCII letters, digits, `-`, `.` and `_` (the macOS
/// app's `LinkDisplay.hostCharacters` without IPv6's `:`).
fn is_host_character(c: char) -> bool {
    c.is_ascii_alphanumeric() || matches!(c, '-' | '.' | '_')
}

/// What the URL standard reads as one part of an IPv4 address: decimal digits, or `0x` and hex
/// digits.
fn is_number(label: &str) -> bool {
    match label.strip_prefix("0x") {
        Some(hex) => hex.chars().all(|c| c.is_ascii_hexdigit()),
        None => label.chars().all(|c| c.is_ascii_digit()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn typed_hosts_and_pasted_urls_give_the_host() {
        assert_eq!(normalize(" VPN.Example.com. ").as_deref(), Some("vpn.example.com"));
        assert_eq!(normalize("vpn.example.com:8443/login").as_deref(), Some("vpn.example.com"));
        assert_eq!(normalize("https://vpn.example.com/x?y=1").as_deref(), Some("vpn.example.com"));
        assert_eq!(normalize("äpple.com").as_deref(), Some("xn--pple-koa.com"));
        assert_eq!(normalize("wiki").as_deref(), Some("wiki"));
        for host in ["vpn.example.com", "xn--pple-koa.com", "wiki"] {
            assert_eq!(normalize(host).as_deref(), Some(host), "normalizing {host} again");
        }
    }

    #[test]
    fn patterns_addresses_and_other_schemes_are_refused() {
        for input in
            ["", "*.example.com", "vpn example.com", "[::1]", "10.0.0.1", "127.1", "0x7f.0.0.1", "example.0x10"]
        {
            assert_eq!(normalize(input), None, "{input}");
        }
        for input in ["example.com..", ".example.com", "example..com", "ftp://example.com", "file://example.com/x"] {
            assert_eq!(normalize(input), None, "{input}");
        }
    }

    #[test]
    fn a_link_has_the_host_it_goes_to() {
        assert_eq!(host_of("https://user@VPN.example.com.:8443/x").as_deref(), Some("vpn.example.com"));
        assert_eq!(host_of("https://bank.com@evil.io/").as_deref(), Some("evil.io"));
        assert_eq!(host_of("file:///C:/x.html"), None);
        assert_eq!(host_of("https://127.0.0.1/"), None);
        assert_eq!(host_of("not a link"), None);
    }
}
