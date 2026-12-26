//! Answers like `nu9ve-cloud --json`, with its state in the folder `FAKE_CLOUD`: `in` when logged in, `browser` when
//! the person came back (with `deny` inside if they refused). `tests/cloud.rs` compiles it alone with `rustc`, so it
//! uses only `std` and writes its JSON by hand.

use std::fs::{OpenOptions, read_to_string, remove_file, write};
use std::io::{Read, Write};
use std::path::PathBuf;
use std::process::exit;

const THUMBPRINT: &str = "3XFzUY_0ICYvULks6h-FpKw2Mlmc67CTmi3zcR6ri-8";

fn ok(data: &str) -> ! {
    println!(r#"{{"ok":true,"data":{data}}}"#);
    exit(0)
}

fn fail(code: &str, message: &str, status: i32) -> ! {
    println!(r#"{{"ok":false,"error":{{"code":"{code}","message":"{message}"}}}}"#);
    exit(status)
}

fn device(name: &str) -> String {
    format!(
        r#"{{"name":"{name}","platform":"macos","key_thumbprint":"{THUMBPRINT}","created_at":"2026-12-14T11:04:22Z","last_seen_at":"2026-12-14T11:04:22Z","current":true}}"#
    )
}

fn stdin() -> String {
    let mut text = String::new();
    std::io::stdin().read_to_string(&mut text).unwrap();
    text
}

fn main() {
    let state = PathBuf::from(std::env::var_os("FAKE_CLOUD").unwrap());
    let file = |name: &str| state.join(name);
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.first().map(String::as_str) != Some("--json") || args.len() < 2 {
        exit(2);
    }
    let args = &args[1..];
    let all = args.join(" ");
    let arg = |i: usize| args.get(i).map_or("", String::as_str);
    write(
        file("cloud-dir"),
        std::env::var("NU9VE_CLOUD_DIR").unwrap_or_default(),
    )
    .unwrap();
    let logged_in = || {
        if !file("in").exists() {
            fail("not_logged_in", "not logged in on this machine", 3);
        }
    };
    let append = |name: &str, line: &str| {
        let mut f = OpenOptions::new()
            .create(true)
            .append(true)
            .open(file(name))
            .unwrap();
        f.write_all(format!("{line}\n").as_bytes()).unwrap();
    };
    let published = || {
        read_to_string(file("doc-published"))
            .unwrap_or_default()
            .lines()
            .count()
    };
    let doc_file = |doc: &str| format!("doc-on-{}", doc.replace('/', "_"));
    let on = |i: usize| arg(i) == "on";

    // The channel key of nu9ve-link-v1 §2.1 goes out by itself: tests/link_account.rs. Here, what the person turns on.
    if args.get(1).is_some_and(|doc| doc == "nu9ve-link-key/1") {
        return ok(r#"{"published":false,"docs":[],"refused":0}"#);
    }
    match args[0].as_str() {
        "status" => {
            logged_in();
            ok(&format!(
                r#"{{"principal":"0b5c3f9e-6a1d-4c2e-9f3a-7d8e1b2c4a5f","client_id":"nu9ve-agent","scopes":["devices:manage"],"device":{}}}"#,
                device("Mac")
            ))
        }
        "login" => {
            write(file("login-args"), args[1..].join(" ")).unwrap();
            eprintln!(r#"{{"login_url":"https://auth.example/auth?client_id=nu9ve-agent"}}"#);
            while !file("browser").exists() {
                std::thread::sleep(std::time::Duration::from_millis(50));
            }
            if read_to_string(file("browser")).unwrap().contains("deny") {
                fail("auth", "authorization server: access_denied", 1);
            }
            write(file("in"), "").unwrap();
            ok(&format!(
                r#"{{"me":{{}},"device":{},"created":true}}"#,
                device("Mac")
            ))
        }
        "devices" => {
            logged_in();
            ok(&format!(r#"{{"devices":[{}]}}"#, device("Mac")))
        }
        "licenses" => {
            logged_in();
            write(file("licenses-args"), args[1..].join(" ")).unwrap();
            ok(
                r#"{"licenses":[{"id":"1345b4a9-888f-469f-bc6d-ff77c93420ca","product":"studio","edition":"full","kind":"purchase","licensee":"Eva","issued_at":"2026-12-14T18:30:00Z","updates_until":"2027-12-14","state":"active","revoked_at":null,"source":"purchase","order":null,"file":"{}\n"}]}"#,
            )
        }
        "license-claim" => {
            logged_in();
            write(file("claim-args"), &all).unwrap();
            write(file("claim-input"), stdin()).unwrap();
            // The test may leave a refusal.
            if let Ok(code) = read_to_string(file("claim-refusal")) {
                fail(&code, "refused", 1);
            }
            ok(
                r#"{"license":{"id":"8d7e6f50-4132-4a2b-9c0d-e1f2a3b4c5d6","product":"studio","edition":"full","kind":"gift","licensee":"Eva","issued_at":"2026-12-07T18:00:00Z","updates_until":"2027-12-07","state":"active","revoked_at":null,"source":"claim","order":null,"file":"{}\n"}}"#,
            )
        }
        "rename" => {
            logged_in();
            ok(&device(args.last().unwrap()))
        }
        "revoke" => {
            logged_in();
            ok(&format!(
                r#"{{"key_thumbprint":"{}","revoked_at":"2026-12-14T12:00:00Z"}}"#,
                arg(1)
            ))
        }
        "logout" => {
            let _ = remove_file(file("in"));
            ok("{}")
        }
        "space-state" => {
            logged_in();
            ok(&format!(
                r#"{{"space_id":"k7q2m9x4b8c1d5f6g0h3j7n2p4","epoch":1,"here":"ready","rotate":false,"pending":[{{"key_thumbprint":"{THUMBPRINT}","name":"iPhone","platform":"ios","created_at":"2026-12-16T18:02:00Z","words":["uno","dos","tres","cuatro","cinco","seis"]}}],"holders":[]}}"#
            ))
        }
        "device-approve" => {
            let input = stdin();
            write(file("approve-args"), &all).unwrap();
            write(file("approve-input"), &input).unwrap();
            if input.contains(r#""uno","dos","tres","cuatro","cinco","seis""#) {
                ok(r#"{"epoch":1}"#)
            }
            fail("words_mismatch", "not the words of that key", 1)
        }
        "device-reject" => ok(&format!(
            r#"{{"key_thumbprint":"{}","state":"rejected"}}"#,
            arg(1)
        )),
        "space-recover" => {
            write(file("recover-args"), &all).unwrap();
            write(file("recover-input"), stdin()).unwrap();
            ok(r#"{"epoch":2}"#)
        }
        "sync-state" => ok(r#"{"enabled":true,"feeds":[]}"#),
        "sync-set" => ok(&format!(r#"{{"enabled":{}}}"#, on(1))),
        "sync-now" => {
            append("sync-calls", &all);
            ok(
                r#"{"changed":0,"feeds":[],"published":[{"app":"example-app","published":true,"seq":3,"compacted":false}]}"#,
            )
        }
        "publish-state" => {
            let docs: Vec<String> = std::fs::read_dir(&state)
                .unwrap()
                .flatten()
                .filter(|e| e.file_name().to_string_lossy().starts_with("doc-on-"))
                .map(|e| {
                    format!(
                        r#"{{"doc":"{}","version":{},"published_at":null}}"#,
                        read_to_string(e.path()).unwrap(),
                        published()
                    )
                })
                .collect();
            ok(&format!(r#"{{"apps":[],"docs":[{}]}}"#, docs.join(",")))
        }
        "publish-set" => {
            write(file("publish-set-args"), &all).unwrap();
            ok(&format!(
                r#"{{"app":"{}","enabled":{}}}"#,
                arg(1),
                on(2)
            ))
        }
        "doc-set" => {
            if on(2) {
                write(file(&doc_file(arg(1))), arg(1)).unwrap();
            } else {
                let _ = remove_file(file(&doc_file(arg(1))));
            }
            ok(&format!(
                r#"{{"doc":"{}","enabled":{}}}"#,
                arg(1),
                on(2)
            ))
        }
        "doc-publish" => {
            if !file(&doc_file(arg(1))).exists() {
                fail(
                    "not_enabled",
                    "this machine does not publish that document",
                    1,
                );
            }
            append("doc-published", &stdin());
            ok(&format!(
                r#"{{"doc":"{}","published":true,"version":{}}}"#,
                arg(1),
                published()
            ))
        }
        "doc-read" => ok(&format!(
            r#"{{"doc":"{}","docs":[],"refused":0}}"#,
            arg(1)
        )),
        "sync-forget" => {
            write(file("forget-args"), &all).unwrap();
            ok(r#"{"removed":true}"#)
        }
        _ => exit(2),
    }
}
