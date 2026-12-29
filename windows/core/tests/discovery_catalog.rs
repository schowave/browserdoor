//! Discovery and the target catalog through their interfaces, against a fake Windows.

use std::collections::HashMap;

use browserdoor_core::config::Rule;

use browserdoor_core::{
    BrowserEnvironment, CatalogState, Config, DirectOpen, ExeInfo, Opener, PickerSession, RegisteredApp, RuleRow,
    TargetCatalog, TargetKind, ZenOverride, direct_open::Decision, mozlz4, zen_routing,
};

const LOCAL: &str = r"C:\Users\anna\AppData\Local";
const ROAMING: &str = r"C:\Users\anna\AppData\Roaming";
const ZEN_EXE: &str = r"C:\Program Files\Zen Browser\zen.exe";
const CHROME_EXE: &str = r"C:\Program Files\Google\Chrome\Application\chrome.exe";
const EDGE_EXE: &str = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe";
const FIREFOX_EXE: &str = r"C:\Program Files\Mozilla Firefox\firefox.exe";

#[derive(Default)]
struct FakeWindows {
    apps: Vec<RegisteredApp>,
    files: HashMap<String, Vec<u8>>,
    exes: HashMap<String, String>,
}

impl FakeWindows {
    fn app(&mut self, app_id: &str, name: &str, exe: &str) -> &mut Self {
        self.apps.push(RegisteredApp { app_id: app_id.into(), name: name.into(), exe: exe.into() });
        self
    }
    fn file(&mut self, path: &str, data: impl Into<Vec<u8>>) -> &mut Self {
        self.files.insert(path.to_lowercase(), data.into());
        self
    }
}

impl BrowserEnvironment for FakeWindows {
    fn local_app_data(&self) -> String {
        LOCAL.into()
    }
    fn roaming_app_data(&self) -> String {
        ROAMING.into()
    }
    fn own_app_id(&self) -> String {
        "Browserdoor".into()
    }
    fn registered_browsers(&self) -> Vec<RegisteredApp> {
        self.apps.clone()
    }
    fn contents(&self, path: &str) -> Option<Vec<u8>> {
        self.files.get(&path.to_lowercase()).cloned()
    }
    fn exe_info(&self, exe: &str) -> Option<ExeInfo> {
        self.exes.get(exe).map(|n| ExeInfo { name: n.clone() })
    }
}

fn zen_session(spaces: &str) -> Vec<u8> {
    mozlz4::compress(format!(r#"{{"spaces":[{spaces}]}}"#).as_bytes())
}

fn windows() -> FakeWindows {
    let mut w = FakeWindows::default();
    w.app("Browserdoor", "Browserdoor", r"C:\Users\anna\scoop\apps\browserdoor\current\browserdoor.exe")
        .app("Microsoft Edge", "Microsoft Edge", EDGE_EXE)
        .app("Firefox-308046B0AF4A39CB", "Firefox", FIREFOX_EXE)
        .app("Zen Browser", "Zen", ZEN_EXE)
        .app("Google Chrome", "Google Chrome", CHROME_EXE)
        .app("Opera", "Opera", r"C:\Users\anna\AppData\Local\Programs\Opera\opera.exe")
        .app("IEXPLORE.EXE", "Internet Explorer", r"C:\Program Files\Internet Explorer\iexplore.exe")
        .file(r"C:\Program Files\Zen Browser\application.ini", "[App]\nVersion=1.24.3b\n")
        .file(&format!(r"{ROAMING}\zen\profiles.ini"), "[Install1]\nDefault=Profiles/z.Default (release)\n")
        .file(
            &format!(r"{ROAMING}\zen\Profiles\z.Default (release)\zen-sessions.jsonlz4"),
            zen_session(r#"{"uuid":"{w}","name":"Work","icon":"💼"},{"uuid":"{h}","name":"Home"}"#),
        )
        .file(
            &format!(r"{LOCAL}\Google\Chrome\User Data\Local State"),
            r#"{"profile":{"info_cache":{"Default":{"name":"Anna"},"Profile 1":{"name":"Client"}}}}"#,
        )
        .file(&format!(r"{LOCAL}\Microsoft\Edge\User Data\Local State"), r#"{"profile":{"info_cache":{"Default":{"name":"Me"}}}}"#)
        .file(
            &format!(r"{ROAMING}\Mozilla\Firefox\profiles.ini"),
            "[Profile0]\nName=default-release\nPath=Profiles/a.default-release\n[Profile1]\nName=Work\nPath=Profiles/b.work\n",
        );
    w
}

fn catalog_in(env: &FakeWindows, dir: &tempfile::TempDir) -> CatalogState {
    TargetCatalog { environment: env, config_path: dir.path().join("config.json") }.load()
}

#[test]
fn discovers_spaces_profiles_and_browsers_in_default_order() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let state = catalog_in(&env, &dir);
    let ids: Vec<&str> = state.targets.iter().map(|t| t.id.as_str()).collect();
    assert_eq!(
        ids,
        [
            "zen:{w}",
            "zen:{h}",
            "chromium:Google Chrome:Default",
            "chromium:Google Chrome:Profile 1",
            "chromium:Microsoft Edge:Default",
            "firefox:Firefox-308046B0AF4A39CB:Profiles/a.default-release",
            "firefox:Firefox-308046B0AF4A39CB:Profiles/b.work",
            "app:Opera",
        ]
    );
    let names: Vec<&str> = state.targets.iter().map(|t| t.name.as_str()).collect();
    assert_eq!(names[2], "Google Chrome › Anna");
    assert_eq!(names[4], "Microsoft Edge", "a single profile shows only the app name");
    assert_eq!(names[6], "Firefox › Work");
    match &state.targets[0].kind {
        TargetKind::ZenSpace { icon, exe, .. } => {
            assert_eq!(icon.as_deref(), Some("💼"));
            assert_eq!(exe, ZEN_EXE);
        }
        k => panic!("{k:?}"),
    }
    match &state.targets[6].kind {
        TargetKind::FirefoxProfile { profile, .. } => {
            assert_eq!(profile, &format!(r"{ROAMING}\Mozilla\Firefox\Profiles\b.work"))
        }
        k => panic!("{k:?}"),
    }
}

#[test]
fn old_zen_or_missing_session_is_one_plain_entry() {
    let mut env = windows();
    env.file(r"C:\Program Files\Zen Browser\application.ini", "[App]\nVersion=1.23.9b\n");
    let dir = tempfile::tempdir().unwrap();
    let state = catalog_in(&env, &dir);
    assert_eq!(state.targets[0].id, "app:Zen Browser");

    let mut env = windows();
    env.files.retain(|k, _| !k.ends_with("zen-sessions.jsonlz4"));
    assert_eq!(catalog_in(&env, &dir).targets[0].id, "app:Zen Browser");
}

#[test]
fn zen_profile_override_reads_that_profile_and_addresses_it() {
    let mut env = windows();
    env.file(r"D:\zen\other\zen-sessions.jsonlz4", zen_session(r#"{"uuid":"{o}","name":"Other"}"#));
    let dir = tempfile::tempdir().unwrap();
    let mut state = catalog_in(&env, &dir);
    state.set_zen_profile(Some(r"D:\zen\other"));
    let catalog = TargetCatalog { environment: &env, config_path: dir.path().join("config.json") };
    let state = catalog.save(&state).unwrap();
    assert_eq!(state.targets[0].id, "zen:{o}");
    let cmd = state.targets[0].launch_commands(&["https://a.com/".into()], true);
    assert_eq!(cmd[0].args, ["--profile", r"D:\zen\other", "--space", "{o}", "https://a.com/"]);
}

#[test]
fn extra_apps_are_listed_by_path_and_unlisted_when_gone() {
    let mut env = windows();
    env.exes.insert(r"C:\Tools\Wrap\wrap.exe".into(), "Wrap".into());
    let dir = tempfile::tempdir().unwrap();
    let catalog = TargetCatalog { environment: &env, config_path: dir.path().join("config.json") };
    let mut state = catalog.load();
    state.add_extra_apps(&[r"C:\Tools\Wrap\wrap.exe".into(), r"C:\Gone\gone.exe".into()]);
    let state = catalog.save(&state).unwrap();
    assert!(state.targets.iter().any(|t| t.id == r"app:C:\Tools\Wrap\wrap.exe" && t.name == "Wrap"));
    assert_eq!(state.unlisted_extra_apps(), [r"C:\Gone\gone.exe"]);
    assert_eq!(state.extra_app_for_target(r"app:C:\Tools\Wrap\wrap.exe").as_deref(), Some(r"C:\Tools\Wrap\wrap.exe"));
    assert_eq!(state.extra_app_for_target("app:Opera"), None);
}

#[test]
fn edits_are_saved_and_survive_targets_that_are_missing_now() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("config.json");
    Config { order: Some(vec!["zen:{gone}".into()]), hidden: Some(vec!["zen:{gone}".into()]), ..Default::default() }
        .save(&path)
        .unwrap();
    let catalog = TargetCatalog { environment: &env, config_path: path.clone() };
    let mut state = catalog.load();
    state.rename("app:Opera", "O");
    state.set_hidden("zen:{h}", true);
    state.toggle_default("chromium:Google Chrome:Profile 1");
    state.move_row(7, 0);
    assert_eq!(state.set_hotkey("app:Opera", "2"), Some("Work".into()), "Work had the automatic 2");
    catalog.save(&state).unwrap();

    let config = Config::load(&path).unwrap();
    assert_eq!(config.order.as_ref().unwrap()[0], "app:Opera");
    assert_eq!(config.order.as_ref().unwrap().last().unwrap(), "zen:{gone}");
    assert_eq!(config.hidden.unwrap(), ["zen:{h}", "zen:{gone}"]);
    assert_eq!(config.targets.unwrap()["app:Opera"].label.as_deref(), Some("O"));

    let state = catalog.load();
    let entries = state.picker_entries();
    assert_eq!(entries[0].label, "O");
    assert_eq!(entries[0].hotkey, Some('2'));
    assert_eq!(entries[1].hotkey, Some('1'), "the first free number key");
    assert!(entries.iter().all(|e| e.target.id != "zen:{h}"));
    let session = PickerSession::from_catalog(vec!["https://a.com/".into()], &[], &state);
    assert_eq!(session.entries[session.selection].target.id, "chromium:Google Chrome:Profile 1");
    assert_eq!(session.badges.len(), 4, "two Chrome and two Firefox profiles");
}

#[test]
fn unreadable_config_falls_back_to_defaults_and_says_so() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    std::fs::write(dir.path().join("config.json"), "{ broken").unwrap();
    let state = catalog_in(&env, &dir);
    assert!(state.config_is_unreadable);
    assert_eq!(state.targets.len(), 8);
    let listing = browserdoor_core::listing::listing(&state, &|_| false);
    assert!(listing.starts_with("# config file unreadable"));
    assert!(listing.contains(
        "zen:{w}\tWork\tdefault\t\"C:\\Program Files\\Zen Browser\\zen.exe\" --space {w} https://example.com/"
    ));
}

// Zen's default route (SPEC 3.1)

const ROUTING_FILE: &str = r"C:\Users\anna\AppData\Roaming\zen\Profiles\z.Default (release)\zen-space-routing.jsonlz4";

#[test]
fn zen_1_25_without_a_route_opens_links_in_little_zen() {
    let dir = tempfile::tempdir().unwrap();
    let mut env = windows();
    env.file(r"C:\Program Files\Zen Browser\application.ini", "[App]\nVersion=1.25.1b\n");
    let state = catalog_in(&env, &dir);
    let zen_override = state.zen_override.clone().unwrap();
    assert_eq!(zen_override.exe, ZEN_EXE);
    assert_eq!(zen_override.routing_file.to_lowercase(), ROUTING_FILE.to_lowercase());
    assert!(PickerSession::from_catalog(vec![], &[], &state).zen_override);
}

#[test]
fn zen_1_24_and_a_route_to_the_most_recent_space_are_fine() {
    let dir = tempfile::tempdir().unwrap();
    assert!(catalog_in(&windows(), &dir).zen_override.is_none());
    let mut env = windows();
    env.file(r"C:\Program Files\Zen Browser\application.ini", "[App]\nVersion=1.25.1b\n");
    env.file(ROUTING_FILE, mozlz4::compress(br#"{"routes":[],"defaultRouteExternal":"most-recent-space"}"#));
    let state = catalog_in(&env, &dir);
    assert!(state.zen_override.is_none());
    assert!(!PickerSession::from_catalog(vec![], &[], &state).zen_override);
}

#[test]
fn without_zen_spaces_there_is_nothing_to_say() {
    let dir = tempfile::tempdir().unwrap();
    let mut env = windows();
    env.file(r"C:\Program Files\Zen Browser\application.ini", "[App]\nVersion=1.25.1b\n");
    env.files.retain(|k, _| !k.ends_with("zen-sessions.jsonlz4"));
    assert!(catalog_in(&env, &dir).zen_override.is_none());
}

#[test]
fn setting_zens_default_route_creates_the_file_keeps_what_is_in_it_and_leaves_bad_ones_alone() {
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join(zen_routing::FILE_NAME);
    let zen_override = ZenOverride { exe: ZEN_EXE.into(), routing_file: file.display().to_string() };
    let env = windows();
    let catalog = TargetCatalog { environment: &env, config_path: dir.path().join("config.json") };
    let read = || -> serde_json::Value {
        serde_json::from_slice(&mozlz4::decompress(&std::fs::read(&file).unwrap()).unwrap()).unwrap()
    };

    catalog.remove_zen_override(&zen_override).unwrap();
    assert_eq!(read(), serde_json::json!({"defaultRouteExternal": "most-recent-space", "routes": []}));

    std::fs::write(
        &file,
        mozlz4::compress(br#"{"routes":[{"reference":"x"}],"defaultRouteExternal":"little-window"}"#),
    )
    .unwrap();
    catalog.remove_zen_override(&zen_override).unwrap();
    assert_eq!(
        read(),
        serde_json::json!({"defaultRouteExternal": "most-recent-space", "routes": [{"reference": "x"}]})
    );

    std::fs::write(&file, b"not mozLz4").unwrap();
    assert!(catalog.remove_zen_override(&zen_override).is_err());
    assert_eq!(std::fs::read(&file).unwrap(), b"not mozLz4");
}

fn links(links: &[&str]) -> Vec<String> {
    links.iter().map(|l| l.to_string()).collect()
}

fn direct(state: &CatalogState, l: &[&str]) -> Option<String> {
    state.direct_target(&links(l), &[]).map(|t| t.id.clone())
}

fn rule(app: Option<&str>, host: Option<&str>, target: &str) -> Rule {
    Rule { app: app.map(str::to_string), host: host.map(str::to_string), target: target.to_string() }
}

const VAULT: &str = r"C:\Program Files\Vault\Vault.exe";

fn opened_by(exe: &str) -> Option<Opener> {
    Some(Opener { app_ids: vec![exe.to_string()], name: "Vault".into() })
}

#[test]
fn without_rules_every_link_shows_the_picker() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let state = catalog_in(&env, &dir);
    assert!(state.rules.is_empty());
    assert!(state.rule_rows().is_empty());
    assert_eq!(direct(&state, &["https://vpn.example.com/"]), None);
    assert_eq!(direct(&state, &["https://example.com/", "file:///C:/Users/anna/a.html"]), None);
    assert_eq!(direct(&state, &[]), None);
}

#[test]
fn a_ruled_batch_opens_in_its_target_and_a_mixed_one_shows_the_picker() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let mut state = catalog_in(&env, &dir);
    state.set_rule(None, "vpn.example.com", "zen:{w}");
    state.set_rule(None, "mail.example.com", "zen:{w}");
    state.set_rule(None, "wiki.example.com", "zen:{h}");
    assert_eq!(direct(&state, &["https://vpn.example.com/login"]).as_deref(), Some("zen:{w}"));
    assert_eq!(direct(&state, &["https://vpn.example.com/", "https://mail.example.com/"]).as_deref(), Some("zen:{w}"));
    assert_eq!(direct(&state, &["https://vpn.example.com/", "https://wiki.example.com/"]), None);
    assert_eq!(direct(&state, &["https://vpn.example.com/", "https://example.org/"]), None);
}

#[test]
fn a_hidden_target_still_opens() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let mut state = catalog_in(&env, &dir);
    state.set_hidden("zen:{w}", true);
    state.set_rule(None, "vpn.example.com", "zen:{w}");
    assert!(state.picker_entries().iter().all(|e| e.target.id != "zen:{w}"));
    assert_eq!(direct(&state, &["https://vpn.example.com/"]).as_deref(), Some("zen:{w}"));
}

#[test]
fn rules_for_the_opener_come_first_and_every_link_of_a_batch_must_agree() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let mut state = catalog_in(&env, &dir);
    state.set_rule(Some(VAULT), "", "zen:{w}");
    state.set_rule(None, "login.example.com", "zen:{h}");
    let target = |l: &[&str], o: &[Option<Opener>]| state.direct_target(&links(l), o).map(|t| t.id.clone());
    assert_eq!(target(&["https://example.org/"], &[opened_by(VAULT)]).as_deref(), Some("zen:{w}"));
    assert_eq!(target(&["https://login.example.com/"], &[opened_by(r"C:\chat.exe")]).as_deref(), Some("zen:{h}"));
    assert_eq!(target(&["https://login.example.com/"], &[]).as_deref(), Some("zen:{h}"));
    assert_eq!(
        target(&["https://example.org/", "https://login.example.com/"], &[opened_by(VAULT), opened_by("chat.exe")]),
        None
    );
}

#[test]
fn a_rule_for_a_target_that_is_gone_shows_the_picker_and_is_kept() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("config.json");
    let rules = vec![rule(None, Some("vpn.example.com"), "zen:{gone}")];
    Config { rules: Some(rules.clone()), ..Default::default() }.save(&path).unwrap();
    let catalog = TargetCatalog { environment: &env, config_path: path.clone() };
    let state = catalog.load();
    assert_eq!(direct(&state, &["https://vpn.example.com/"]), None);
    assert_eq!(
        state.rule_rows(),
        [RuleRow {
            index: 0,
            app: None,
            host: Some("vpn.example.com".into()),
            target_id: "zen:{gone}".into(),
            target_name: None,
            can_match: true
        }]
    );
    catalog.save(&state).unwrap();
    assert_eq!(Config::load(&path).unwrap().rules, Some(rules));
}

#[test]
fn a_hand_written_host_matches_and_is_saved_as_written() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("config.json");
    std::fs::write(&path, r#"{"rules": [{"host": "VPN.Example.com.", "target": "zen:{h}"}]}"#).unwrap();
    let catalog = TargetCatalog { environment: &env, config_path: path.clone() };
    let mut state = catalog.load();
    assert_eq!(direct(&state, &["https://vpn.example.com/"]).as_deref(), Some("zen:{h}"));
    state.rename("zen:{h}", "Zuhause");
    assert_eq!(state.rule_rows()[0].target_name.as_deref(), Some("Zuhause"));
    catalog.save(&state).unwrap();
    assert_eq!(Config::load(&path).unwrap().rules, Some(vec![rule(None, Some("VPN.Example.com."), "zen:{h}")]));
}

#[test]
fn a_hand_written_rule_that_matches_nothing_works_once_edited() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("config.json");
    std::fs::write(&path, r#"{"rules": [{"host": "*.example.com", "target": "zen:{h}"}, {"target": "zen:{w}"}]}"#)
        .unwrap();
    let mut state = TargetCatalog { environment: &env, config_path: path }.load();
    assert_eq!(direct(&state, &["https://vpn.example.com/"]), None);
    assert_eq!(state.rule_rows().iter().map(|r| r.can_match).collect::<Vec<_>>(), [false, false]);
    assert_eq!(state.set_rule(None, "*.example.com", "zen:{w}"), None);
    assert_eq!(state.edit_rule(0, None, "vpn.example.com"), Some(0));
    assert_eq!(direct(&state, &["https://vpn.example.com/"]).as_deref(), Some("zen:{h}"));
    state.remove_rule(1);
    assert_eq!(state.rules, [rule(None, Some("vpn.example.com"), "zen:{h}")]);
}

#[test]
fn of_two_rules_for_one_host_the_first_wins() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let mut state = catalog_in(&env, &dir);
    state.rules = vec![rule(None, Some("VPN.example.com"), "zen:{h}"), rule(None, Some("vpn.example.com"), "zen:{w}")];
    assert_eq!(direct(&state, &["https://vpn.example.com/"]).as_deref(), Some("zen:{h}"));
    let hosts: Vec<Option<String>> = state.rule_rows().into_iter().map(|r| r.host).collect();
    assert_eq!(hosts, [Some("VPN.example.com".to_string()), Some("vpn.example.com".to_string())]);
}

#[test]
fn setting_a_rule_normalizes_replaces_the_same_app_and_host_in_place_and_refuses_what_is_no_host() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let mut state = catalog_in(&env, &dir);
    state.rules = vec![
        rule(None, Some("VPN.Example.com."), "zen:{w}"),
        rule(None, Some("mail.example.com"), "zen:{w}"),
        rule(Some(VAULT), Some("vpn.example.com"), "zen:{w}"),
        rule(None, Some("vpn.example.com"), "zen:{w}"),
    ];
    assert_eq!(state.set_rule(None, " https://vpn.example.com:8443/login ", "zen:{h}"), Some(0));
    let expected = vec![
        rule(None, Some("vpn.example.com"), "zen:{h}"),
        rule(None, Some("mail.example.com"), "zen:{w}"),
        rule(Some(VAULT), Some("vpn.example.com"), "zen:{w}"),
    ];
    assert_eq!(state.rules, expected);
    for input in ["", "  ", "*.example.com", "10.0.0.1", "[::1]", "ftp://vpn.example.com", "vpn example.com"] {
        assert_eq!(state.set_rule(None, input, "zen:{w}"), None, "{input}");
    }
    assert_eq!(state.set_rule(Some(VAULT), "*.example.com", "zen:{w}"), None);
    assert_eq!(state.rules, expected);
    assert_eq!(state.set_rule(Some(&VAULT.to_lowercase()), "", "zen:{h}"), Some(3));
}

#[test]
fn editing_a_rule_changes_its_app_and_host_in_place() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let mut state = catalog_in(&env, &dir);
    state.rules =
        vec![rule(None, Some("VPN.Example.com."), "zen:{w}"), rule(None, Some("mail.example.com"), "zen:{h}")];
    // The same host, written another way, stays as written; the app is new.
    assert_eq!(state.edit_rule(0, Some(VAULT), "vpn.example.com"), Some(0));
    assert_eq!(state.rules[0], rule(Some(VAULT), Some("VPN.Example.com."), "zen:{w}"));
    assert_eq!(state.edit_rule(0, Some(VAULT), " https://Login.Example.com/x "), Some(0));
    assert_eq!(state.rules[0].host.as_deref(), Some("login.example.com"));
    assert_eq!(state.edit_rule(0, Some(VAULT), ""), Some(0));
    assert_eq!(state.rules[0], rule(Some(VAULT), None, "zen:{w}"));
    // Refused edits change nothing.
    for (app, host) in [(None, ""), (None, "*.example.com"), (Some(VAULT), "10.0.0.1")] {
        assert_eq!(state.edit_rule(0, app, host), None, "{app:?} {host}");
    }
    assert_eq!(state.edit_rule(5, None, "vpn.example.com"), None);
    // Editing into another rule's app and host replaces that one.
    assert_eq!(state.edit_rule(0, None, "MAIL.example.com"), Some(0));
    assert_eq!(state.rules, [rule(None, Some("mail.example.com"), "zen:{w}")]);
    state.set_rule_target(0, "zen:{h}");
    assert_eq!(state.rules[0].target, "zen:{h}");
}

#[test]
fn rules_round_trip_and_can_be_removed() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("config.json");
    let catalog = TargetCatalog { environment: &env, config_path: path.clone() };
    let mut state = catalog.load();
    state.set_rule(None, "vpn.example.com", "zen:{w}");
    catalog.save(&state).unwrap();
    let mut state = catalog.load();
    assert_eq!(direct(&state, &["https://vpn.example.com/"]).as_deref(), Some("zen:{w}"));
    state.remove_rule(0);
    assert_eq!(direct(&state, &["https://vpn.example.com/"]), None);
    catalog.save(&state).unwrap();
    assert_eq!(Config::load(&path).unwrap().rules, None);
    let text = std::fs::read_to_string(&path).unwrap();
    assert!(!text.contains("rules") && !text.contains("domainRules"));
}

#[test]
fn malformed_rules_make_the_config_unreadable() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    for json in [r#"{"domainRules": {"a.com": 5}}"#, r#"{"rules": [{"host": "a.com"}]}"#] {
        std::fs::write(dir.path().join("config.json"), json).unwrap();
        let state = catalog_in(&env, &dir);
        assert!(state.config_is_unreadable, "{json}");
        assert_eq!(direct(&state, &["https://a.com/"]), None);
    }
}

#[test]
fn domain_rules_of_0_2_0_are_rules_until_the_first_save_which_writes_rules_and_a_copy_for_0_2_0() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("config.json");
    let legacy =
        r#"{"defaultTarget": "zen:{w}", "domainRules": {"vpn.example.com": "zen:{w}", "VPN.example.com": "zen:{h}"}}"#;
    std::fs::write(&path, legacy).unwrap();
    let catalog = TargetCatalog { environment: &env, config_path: path.clone() };
    let mut state = catalog.load();
    assert!(!state.config_is_unreadable);
    assert_eq!(direct(&state, &["https://vpn.example.com/"]).as_deref(), Some("zen:{h}"));
    assert_eq!(std::fs::read_to_string(&path).unwrap(), legacy);
    state.set_rule(Some(VAULT), "login.example.com", "zen:{h}");
    catalog.save(&state).unwrap();
    // 0.2.0 reads the copy: the rule for the host that wins, not the opener rule it can't express.
    let file: serde_json::Value = serde_json::from_slice(&std::fs::read(&path).unwrap()).unwrap();
    assert_eq!(file["domainRules"], serde_json::json!({ "VPN.example.com": "zen:{h}" }));
    let saved = Config::load(&path).unwrap();
    assert_eq!(saved.default_target.as_deref(), Some("zen:{w}"));
    assert_eq!(
        saved.rules,
        Some(vec![
            rule(None, Some("VPN.example.com"), "zen:{h}"),
            rule(None, Some("vpn.example.com"), "zen:{w}"),
            rule(Some(VAULT), Some("login.example.com"), "zen:{h}"),
        ])
    );
}

/// A catalog with rules to two spaces, for the direct-open tests.
fn ruled_catalog(env: &FakeWindows, dir: &tempfile::TempDir) -> CatalogState {
    let mut state = catalog_in(env, dir);
    state.set_rule(None, "vpn.example.com", "zen:{w}");
    state.set_rule(None, "mail.example.com", "zen:{w}");
    state.set_rule(None, "wiki.example.com", "zen:{h}");
    state
}

fn hold_number(decision: Decision) -> u64 {
    match decision {
        Decision::Hold { number } => number,
        Decision::Picker { links, .. } => panic!("expected a hold, got the picker for {links:?}"),
    }
}

#[test]
fn a_direct_open_holds_its_links_until_the_window_ends() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let mut open = DirectOpen::default();
    let number = hold_number(open.arrive(links(&["https://vpn.example.com/"]), None, || ruled_catalog(&env, &dir)));
    assert!(open.held().is_some());
    let held = open.expire(number).expect("held links open");
    assert_eq!(held.links, links(&["https://vpn.example.com/"]));
    assert_eq!(held.target.id, "zen:{w}");
    assert!(open.held().is_none());
    assert!(open.expire(number).is_none(), "a hold opens once");
}

#[test]
fn links_that_follow_join_the_held_ones_and_reuse_their_catalog() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let mut open = DirectOpen::default();
    let first = hold_number(open.arrive(links(&["https://vpn.example.com/"]), None, || ruled_catalog(&env, &dir)));
    let second = hold_number(
        open.arrive(links(&["https://mail.example.com/"]), None, || panic!("held links keep their catalog")),
    );
    assert!(open.expire(first).is_none(), "the first timer is stale once links joined");
    let held = open.expire(second).expect("the joined batch opens");
    assert_eq!(held.links, links(&["https://vpn.example.com/", "https://mail.example.com/"]));
}

#[test]
fn a_link_that_follows_to_elsewhere_shows_the_picker_with_every_link() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    for other in ["https://wiki.example.com/", "https://example.org/"] {
        let mut open = DirectOpen::default();
        let first = hold_number(open.arrive(links(&["https://vpn.example.com/"]), None, || ruled_catalog(&env, &dir)));
        match open.arrive(links(&[other]), None, || panic!("held links keep their catalog")) {
            Decision::Picker { links: shown, .. } => assert_eq!(shown, links(&["https://vpn.example.com/", other])),
            Decision::Hold { .. } => panic!("{other} goes elsewhere"),
        }
        assert!(open.held().is_none());
        assert!(open.expire(first).is_none(), "the picker has the links now");
    }
}

#[test]
fn links_without_rules_show_the_picker_and_quitting_flushes_held_ones() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let mut open = DirectOpen::default();
    match open.arrive(links(&["https://example.org/"]), None, || ruled_catalog(&env, &dir)) {
        Decision::Picker { links: shown, .. } => assert_eq!(shown, links(&["https://example.org/"])),
        Decision::Hold { .. } => panic!("no rule covers example.org"),
    }
    assert!(open.flush().is_none());
    hold_number(open.arrive(links(&["https://vpn.example.com/"]), None, || ruled_catalog(&env, &dir)));
    let flushed = open.flush().expect("quitting opens held links");
    assert_eq!(flushed.target.id, "zen:{w}");
    assert!(open.held().is_none());
}

#[test]
fn links_that_follow_keep_their_opener() {
    let env = windows();
    let dir = tempfile::tempdir().unwrap();
    let mut state = catalog_in(&env, &dir);
    state.set_rule(Some(VAULT), "", "zen:{w}");
    let mut open = DirectOpen::default();
    hold_number(open.arrive(links(&["https://example.org/"]), opened_by(VAULT), || state.clone()));
    match open
        .arrive(links(&["https://example.net/"]), opened_by(r"C:\chat.exe"), || panic!("held links keep their catalog"))
    {
        Decision::Picker { links: shown, openers, .. } => {
            assert_eq!(shown, links(&["https://example.org/", "https://example.net/"]));
            assert_eq!(openers, [opened_by(VAULT), opened_by(r"C:\chat.exe")]);
        }
        Decision::Hold { .. } => panic!("a link from another app goes elsewhere"),
    }
}

#[test]
fn a_route_to_one_space_overrides_the_choice_too() {
    let dir = tempfile::tempdir().unwrap();
    let mut env = windows();
    env.file(r"C:\Program Files\Zen Browser\application.ini", "[App]\nVersion=1.25.1b\n");
    let route = mozlz4::compress(br#"{"routes":[],"defaultRouteExternal":"{b}"}"#);
    env.file(ROUTING_FILE, route);
    assert!(catalog_in(&env, &dir).zen_override.is_some());
}

// Always open here (SPEC 4.1)

#[test]
fn always_adds_a_rule_to_the_file_as_it_is_now() {
    let dir = tempfile::tempdir().unwrap();
    let env = windows();
    let path = dir.path().join("rule.json");
    let catalog = TargetCatalog { environment: &env, config_path: path.clone() };
    catalog.add_rule("a.example", "one").unwrap();
    assert_eq!(Config::load(&path).unwrap().rules, Some(vec![rule(None, Some("a.example"), "one")]));

    let edited = Config {
        default_target: Some("d".into()),
        rules: Some(vec![rule(None, Some("A.example"), "gone"), rule(Some("chat.exe"), None, "c")]),
        ..Default::default()
    };
    edited.save(&path).unwrap();
    catalog.add_rule("a.example", "two").unwrap();
    let saved = Config::load(&path).unwrap();
    assert_eq!(saved.rules, Some(vec![rule(None, Some("a.example"), "two"), rule(Some("chat.exe"), None, "c")]));
    assert_eq!(saved.default_target.as_deref(), Some("d"));

    std::fs::write(&path, "{").unwrap();
    assert!(catalog.add_rule("a.example", "two").is_err());
    assert_eq!(std::fs::read_to_string(&path).unwrap(), "{");
}
