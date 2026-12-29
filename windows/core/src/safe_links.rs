//! Microsoft Safe Links (SPEC 4.3): Outlook and Teams wrap links in
//! `https://<region>.safelinks.protection.outlook.com/?url=<the real link>&…`, so every link would
//! show and match the same host. Browserdoor reads the real link from the URL, without any
//! request, to show it and to match rules; the wrapped link is what opens, so Microsoft's check
//! when it is clicked stays in place. `fixtures/safe-links/cases.json` pins the results; the macOS
//! app reads it too.

use url::Url;

use crate::domain_rules;
use crate::link_display::percent_decode;

const HOST: &str = "safelinks.protection.outlook.com";

/// Where `link` leads: the link wrapped in it, or `link` itself if it isn't a Safe Link.
pub fn destination(link: &str) -> String {
    wrapped(link).unwrap_or_else(|| link.to_string())
}

/// Whether `link` is a Safe Link whose real link is known.
pub fn is_wrapped(link: &str) -> bool {
    wrapped(link).is_some()
}

/// The `http`/`https` link in the `url` parameter of a Safe Link; None for anything else.
fn wrapped(link: &str) -> Option<String> {
    let host = domain_rules::host_of(link)?;
    if host != HOST && !host.strip_suffix(HOST).is_some_and(|region| region.ends_with('.')) {
        return None;
    }
    let link = Url::parse(link).ok()?;
    let parameter = link.query()?.split('&').find_map(|p| p.strip_prefix("url="))?;
    let url = Url::parse(&percent_decode(parameter)).ok()?;
    (matches!(url.scheme(), "http" | "https") && url.has_host()).then(|| url.to_string())
}
