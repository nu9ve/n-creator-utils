//! Installed apps (registry §10) against data/registry-examples-v1.json and real folders.
//!
//! Unix only: the cases check file modes and symlinks. On Windows the registry has no live check yet
//! (docs/platforms/windows.md).
#![cfg(unix)]

use nu9ve_ipc::installed::{self, Found, Installed, Missing, Serve};
use serde_json::Value;
use std::path::{Path, PathBuf};

fn examples() -> Value {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../data/registry-examples-v1.json");
    serde_json::from_str(&std::fs::read_to_string(path).expect("examples")).expect("JSON")
}

#[test]
fn records_match_the_examples() {
    let examples = examples();
    let cases = examples["installed"].as_array().expect("installed");
    assert!(cases.len() >= 20);
    for case in cases {
        if case.get("stat").is_some() {
            continue; // Permissions are checked on real files below.
        }
        let got = installed::parse(
            case["file"].as_str().unwrap(),
            case["text"].as_str().unwrap().as_bytes(),
        )
        .err();
        assert_eq!(got, case["problem"].as_str(), "{}", case["name"]);
    }
}

#[test]
fn command_lines_match_the_examples() {
    for case in examples()["launch"].as_array().expect("launch") {
        let record = {
            let text = case["text"].as_str().unwrap();
            let app: Value = serde_json::from_str(text).unwrap();
            installed::parse(
                &format!("{}.json", app["app"].as_str().unwrap()),
                text.as_bytes(),
            )
            .unwrap()
        };
        let got = record.arguments(case["profile_id"].as_str());
        let want = &case["want"];
        match got {
            Ok(args) => {
                let argv = want["argv"].as_array().expect("argv");
                let executable = format!("{}/{}", record.bundle.display(), record.engine);
                assert_eq!(argv[0].as_str().unwrap(), executable, "{}", case["name"]);
                let rest: Vec<&str> = argv[1..].iter().map(|a| a.as_str().unwrap()).collect();
                let args: Vec<&str> = args.iter().map(|a| a.to_str().unwrap()).collect();
                assert_eq!(args, rest, "{}", case["name"]);
                assert_eq!(record.serve.as_str(), want["serve"], "{}", case["name"]);
                assert_eq!(record.team_id.is_some(), want["signed"], "{}", case["name"]);
            }
            Err(problem) => assert_eq!(Some(problem), want["problem"].as_str(), "{}", case["name"]),
        }
    }
}

fn private_dir() -> tempfile::TempDir {
    let dir = tempfile::tempdir().expect("temp");
    use std::os::unix::fs::PermissionsExt;
    std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
    dir
}

/// A fake app bundle with an executable engine, and its record.
fn fake_app(root: &Path, team_id: Option<&str>) -> Installed {
    use std::os::unix::fs::PermissionsExt;
    let bundle = std::fs::canonicalize(root).unwrap().join("Fake.app");
    let engine = bundle.join("Contents/Resources/backend/fake-engine");
    std::fs::create_dir_all(engine.parent().unwrap()).unwrap();
    std::fs::write(&engine, "#!/bin/sh\nexit 0\n").unwrap();
    std::fs::set_permissions(&engine, std::fs::Permissions::from_mode(0o755)).unwrap();
    Installed {
        app: "fake".into(),
        app_version: "1.0.0".into(),
        bundle,
        engine: "Contents/Resources/backend/fake-engine".into(),
        serve: Serve::Lines,
        profile_arg: true,
        team_id: team_id.map(str::to_owned),
        written_at: "2026-11-28T18:00:00Z".into(),
    }
}

fn find(dir: &Path, profile: Option<&str>) -> Result<Found, Missing> {
    installed::find(None, Some(dir), "fake", profile)
}

#[test]
fn an_installed_ad_hoc_app_gives_its_fixed_command_line() {
    let apps = private_dir();
    let root = tempfile::tempdir().unwrap();
    let record = fake_app(root.path(), None);
    assert!(installed::publish(apps.path(), &record).unwrap());
    let Found::Installed(launch) = find(apps.path(), Some("e64")).unwrap() else {
        panic!("not installed");
    };
    assert_eq!(launch.program, record.bundle.join(&record.engine));
    assert_eq!(launch.args, ["serve", "--profile", "e64"]);
    assert!(!launch.signed);
    assert!(launch.command().status().unwrap().success());
}

#[test]
fn publishing_the_same_record_again_does_not_rewrite_it() {
    let apps = private_dir();
    let root = tempfile::tempdir().unwrap();
    let mut record = fake_app(root.path(), None);
    assert!(installed::publish(apps.path(), &record).unwrap());
    record.written_at = "2026-11-29T08:00:00Z".into();
    assert!(!installed::publish(apps.path(), &record).unwrap());
    record.app_version = "1.0.1".into();
    assert!(installed::publish(apps.path(), &record).unwrap());
    use std::os::unix::fs::PermissionsExt;
    let mode = std::fs::metadata(apps.path().join("fake.json"))
        .unwrap()
        .permissions()
        .mode();
    assert_eq!(mode & 0o777, 0o600);
}

#[test]
fn no_record_or_a_removed_app_is_not_installed() {
    let apps = private_dir();
    assert_eq!(find(apps.path(), None), Err(Missing::NotInstalled));
    let root = tempfile::tempdir().unwrap();
    let record = fake_app(root.path(), None);
    installed::publish(apps.path(), &record).unwrap();
    std::fs::remove_dir_all(&record.bundle).unwrap();
    let missing = find(apps.path(), None).unwrap_err();
    assert_eq!(missing, Missing::NotInstalled);
    assert_eq!(missing.code(), "not_installed");
}

#[test]
fn an_engine_that_escapes_the_bundle_is_rejected() {
    let apps = private_dir();
    let root = tempfile::tempdir().unwrap();
    let record = fake_app(root.path(), None);
    let engine = record.bundle.join(&record.engine);
    let outside = root.path().join("outside");
    std::fs::copy(&engine, &outside).unwrap();
    std::fs::remove_file(&engine).unwrap();
    std::os::unix::fs::symlink(&outside, &engine).unwrap();
    installed::publish(apps.path(), &record).unwrap();
    let missing = find(apps.path(), None).unwrap_err();
    assert_eq!(missing, Missing::Rejected("engine_outside_bundle"));
    assert_eq!(missing.code(), "engine_rejected");
    assert_eq!(missing.reason(), Some("engine_outside_bundle"));
}

#[test]
fn a_missing_writable_or_plain_engine_is_rejected() {
    use std::os::unix::fs::PermissionsExt;
    let apps = private_dir();
    let root = tempfile::tempdir().unwrap();
    let record = fake_app(root.path(), None);
    installed::publish(apps.path(), &record).unwrap();
    let engine = record.bundle.join(&record.engine);
    for (mode, reason) in [
        (0o775, "engine_unsafe"),
        (0o757, "engine_unsafe"),
        (0o644, "engine_unsafe"),
    ] {
        std::fs::set_permissions(&engine, std::fs::Permissions::from_mode(mode)).unwrap();
        assert_eq!(
            find(apps.path(), None),
            Err(Missing::Rejected(reason)),
            "{mode:o}"
        );
    }
    std::fs::remove_file(&engine).unwrap();
    assert_eq!(
        find(apps.path(), None),
        Err(Missing::Rejected("engine_missing"))
    );
}

#[test]
fn a_profile_to_an_engine_without_profile_arg_is_never_launched() {
    let apps = private_dir();
    let root = tempfile::tempdir().unwrap();
    let mut record = fake_app(root.path(), None);
    record.profile_arg = false;
    installed::publish(apps.path(), &record).unwrap();
    assert_eq!(
        find(apps.path(), Some("e64")),
        Err(Missing::Rejected("profile_unsupported"))
    );
    assert!(matches!(find(apps.path(), None), Ok(Found::Installed(_))));
}

#[test]
fn an_invalid_or_unsafe_record_is_rejected() {
    use std::os::unix::fs::PermissionsExt;
    let apps = private_dir();
    let path = apps.path().join("fake.json");
    std::fs::write(&path, r#"{"contract":"nu9ve-installed/1"}"#).unwrap();
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).unwrap();
    assert_eq!(
        find(apps.path(), None),
        Err(Missing::Invalid("missing_field"))
    );
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o644)).unwrap();
    assert_eq!(
        find(apps.path(), None),
        Err(Missing::Invalid("unsafe_permissions"))
    );
}

#[cfg(target_os = "macos")]
fn codesign(bundle: &Path) {
    std::fs::create_dir_all(bundle.join("Contents/MacOS")).unwrap();
    std::fs::write(
        bundle.join("Contents/Info.plist"),
        r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>test.nu9ve.fake</string>
<key>CFBundleExecutable</key><string>fake</string>
</dict></plist>
"#,
    )
    .unwrap();
    std::fs::copy("/usr/bin/true", bundle.join("Contents/MacOS/fake")).unwrap();
    let status = std::process::Command::new("/usr/bin/codesign")
        .args(["--force", "--sign", "-"])
        .arg(bundle)
        .output()
        .unwrap();
    assert!(status.status.success(), "{status:?}");
}

#[cfg(target_os = "macos")]
#[test]
fn a_team_is_checked_against_the_signature() {
    let apps = private_dir();
    let root = tempfile::tempdir().unwrap();
    // Unsigned, but the record claims a team.
    let record = fake_app(root.path(), Some("AB12CD34EF"));
    installed::publish(apps.path(), &record).unwrap();
    assert_eq!(
        find(apps.path(), None),
        Err(Missing::Rejected("signature_invalid"))
    );
    // Signed ad hoc: valid, but of no team.
    codesign(&record.bundle);
    assert_eq!(installed::check(&record), Err("team_mismatch"));
    // Ad hoc and honest about it: launched, unsigned.
    let honest = Installed {
        team_id: None,
        ..record.clone()
    };
    assert!(installed::check(&honest).is_ok());
    // A signed bundle changed afterwards fails its resource seal.
    std::fs::write(
        record.bundle.join(&record.engine),
        "#!/bin/sh\necho changed\n",
    )
    .unwrap();
    assert_eq!(installed::check(&record), Err("signature_invalid"));
}

/// A real app on this Mac, signed with a team: `NU9VE_TEST_INSTALLED_APP=/path/App.app:TEAMID:relative/engine`.
#[cfg(target_os = "macos")]
#[test]
#[ignore = "needs an installed signed app"]
fn a_real_signed_app_passes() {
    let spec = std::env::var("NU9VE_TEST_INSTALLED_APP").expect("NU9VE_TEST_INSTALLED_APP");
    let mut parts = spec.splitn(3, ':');
    let (bundle, team, engine) = (
        parts.next().unwrap(),
        parts.next().unwrap(),
        parts.next().unwrap(),
    );
    let record = Installed {
        app: "real".into(),
        app_version: "1".into(),
        bundle: PathBuf::from(bundle),
        engine: engine.into(),
        serve: Serve::Lines,
        profile_arg: false,
        team_id: Some(team.into()),
        written_at: "2026-11-28T18:00:00Z".into(),
    };
    assert!(installed::check(&record).is_ok());
    let wrong = Installed {
        team_id: Some("ZZZZZZZZZZ".into()),
        ..record
    };
    assert_eq!(installed::check(&wrong), Err("team_mismatch"));
}

#[test]
fn a_live_engine_comes_before_the_installed_one() {
    use nu9ve_ipc::{EngineRef, Record, Registration, Transport};
    let engines = private_dir();
    let apps = private_dir();
    let root = tempfile::tempdir().unwrap();
    installed::publish(apps.path(), &fake_app(root.path(), None)).unwrap();
    let mut me = Record::for_current_process(
        "fake",
        "1.0.0",
        Transport::Unix {
            path: "/tmp/does-not-matter.sock".into(),
        },
        EngineRef {
            contract: "nu9ve-engine/1".into(),
            protocol: "test/1".into(),
            engine: "rust".into(),
            version: "0.1.0".into(),
        },
        vec![],
    )
    .unwrap();
    me.profile_id = Some("e64".into());
    let _registration = Registration::register(engines.path(), &me).unwrap();
    let found = |profile| installed::find(Some(engines.path()), Some(apps.path()), "fake", profile);
    assert!(matches!(found(None), Ok(Found::Live(_))));
    assert!(matches!(found(Some("e64")), Ok(Found::Live(_))));
    // The live engine serves another profile: the installed one is launched for this one.
    assert!(matches!(found(Some("work")), Ok(Found::Installed(_))));
}

#[test]
fn an_app_color_is_written_read_and_an_unknown_one_ignored() {
    let apps = private_dir();
    let root = tempfile::tempdir().unwrap();
    let record = fake_app(root.path(), None);
    assert!(installed::publish(apps.path(), &record).unwrap());
    assert_eq!(installed::color(apps.path(), "fake"), None);
    assert!(installed::publish_with_color(apps.path(), &record, Some("cyan")).unwrap());
    assert_eq!(installed::color(apps.path(), "fake"), Some("cyan"));
    // The same record and color: not rewritten.
    assert!(!installed::publish_with_color(apps.path(), &record, Some("cyan")).unwrap());
    // A color that is not one of the nine is not written, and the record still reads.
    assert!(installed::publish_with_color(apps.path(), &record, Some("teal")).unwrap());
    assert_eq!(installed::color(apps.path(), "fake"), None);
    assert!(matches!(find(apps.path(), None), Ok(Found::Installed(_))));
    assert_eq!(installed::color_of(br#"{"color":"Cyan"}"#), None);
    assert_eq!(installed::color_of(br#"{"color":"pink"}"#), Some("pink"));
}
