//! Zen's default route for external links (SPEC 3.1): from Zen 1.25, links from other apps go
//! where it points, whatever `--space` says: to a space, or without a route to a little window
//! ("Little Zen"). Only `most-recent-space` leaves the choice to `--space`. The route lives in
//! `<profile>\zen-space-routing.jsonlz4`. `fixtures/zen/routing.json` pins the results; the macOS
//! app reads it too.

use serde_json::{Map, Value};

use crate::families;
use crate::mozlz4;

pub const FILE_NAME: &str = "zen-space-routing.jsonlz4";
/// First Zen version whose links from other apps go to Little Zen by default.
pub const LITTLE_ZEN_VERSION: [u32; 2] = [1, 25];
const ROUTE_KEY: &str = "defaultRouteExternal";
const MOST_RECENT_SPACE: &str = "most-recent-space";

/// Zen's default route sends links from other apps to Little Zen or to one space, so the space
/// chosen in the picker is ignored.
/// [`crate::TargetCatalog::remove_zen_override`] sets Zen's route back, while Zen isn't running.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ZenOverride {
    /// `zen.exe`, to tell whether Zen is running.
    pub exe: String,
    /// `zen-space-routing.jsonlz4` in the profile Browserdoor reads the spaces from.
    pub routing_file: String,
}

/// The routing file is there but isn't a mozLz4 JSON object; Browserdoor leaves it alone.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Unreadable;

/// Whether the default route of Zen `version` overrides the space chosen in the picker, given its
/// routing file (None: there is none, so Zen's default, Little Zen, applies). A file that can't be read gives false: Browserdoor
/// can't tell, and wouldn't overwrite it.
pub fn overrides_space(version: Option<&str>, routing_file: Option<&[u8]>) -> bool {
    if !families::version_at_least(version, &LITTLE_ZEN_VERSION) {
        return false;
    }
    let Some(data) = routing_file else { return true };
    let Ok(object) = routes(data) else { return false };
    object.get(ROUTE_KEY).and_then(Value::as_str) != Some(MOST_RECENT_SPACE)
}

/// The routing file with the default route for external links set to the most recent space;
/// everything else in it (Zen's routes) kept. `routing_file` None: there is no file yet.
pub fn setting_most_recent_space(routing_file: Option<&[u8]>) -> Result<Vec<u8>, Unreadable> {
    let mut object = match routing_file {
        Some(data) => routes(data)?,
        None => Map::new(),
    };
    object.insert(ROUTE_KEY.into(), Value::from(MOST_RECENT_SPACE));
    object.entry("routes").or_insert_with(|| Value::Array(vec![]));
    let json = serde_json::to_vec(&Value::Object(object)).map_err(|_| Unreadable)?;
    Ok(mozlz4::compress(&json))
}

fn routes(data: &[u8]) -> Result<Map<String, Value>, Unreadable> {
    let json = mozlz4::decompress(data).map_err(|_| Unreadable)?;
    match serde_json::from_slice(&json) {
        Ok(Value::Object(object)) => Ok(object),
        _ => Err(Unreadable),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_route_written_is_read_back_and_other_content_stays() {
        let before = mozlz4::compress(br#"{"routes":[{"reference":"x"}],"defaultRouteExternal":"little-window"}"#);
        assert!(overrides_space(Some("1.25.1b"), Some(&before)));
        let after = setting_most_recent_space(Some(&before)).unwrap();
        assert!(!overrides_space(Some("1.25.1b"), Some(&after)));
        let value: Value = serde_json::from_slice(&mozlz4::decompress(&after).unwrap()).unwrap();
        assert_eq!(value["routes"][0]["reference"], "x");
    }

    #[test]
    fn zen_1_24_and_unreadable_files_say_nothing() {
        assert!(!overrides_space(Some("1.24.3b"), None));
        assert!(!overrides_space(None, None));
        assert!(!overrides_space(Some("1.25b"), Some(b"not mozLz4")));
        assert_eq!(setting_most_recent_space(Some(b"not mozLz4")), Err(Unreadable));
    }
}
