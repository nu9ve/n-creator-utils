//! data/link-examples-v1.json against this crate: the raw key, paths, offers, requests and a fetch in two
//! ranges, served from a file in a temporary folder. And the file rules of §4 on a real folder: symbolic
//! links that leave the root, files that changed, paths outside the offer.

use nu9ve_link::*;
use serde_json::{Value, json};
use std::path::Path;

fn examples() -> Value {
    serde_json::from_str(include_str!("../../../data/link-examples-v1.json")).unwrap()
}

fn hex(text: &str) -> Vec<u8> {
    (0..text.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&text[i..i + 2], 16).unwrap())
        .collect()
}

#[test]
fn the_raw_key_and_the_txt_record() {
    let e = examples();
    let public: [u8; 32] = hex(e["key"]["public_key_hex"].as_str().unwrap())
        .try_into()
        .unwrap();
    let der = spki(&public);
    assert_eq!(der, hex(e["key"]["spki_hex"].as_str().unwrap()));
    assert_eq!(key_of_spki(&der), Some(public));
    assert_eq!(key_of_spki(&der[..43]), None);
    let mut other = der.clone();
    other[5] ^= 1;
    assert_eq!(key_of_spki(&other), None);
    let record = txt(
        e["key"]["device_id"].as_str().unwrap(),
        e["key"]["fingerprint"].as_str().unwrap(),
    );
    let as_json: serde_json::Map<String, Value> = record
        .into_iter()
        .map(|(k, v)| (k.into(), json!(v)))
        .collect();
    assert_eq!(Value::Object(as_json), e["key"]["txt"]);
    assert_eq!(e["key"]["service"], SERVICE);
    assert_eq!(e["key"]["port"], PORT);
}

#[test]
fn paths_offers_and_requests() {
    let e = examples();
    for case in e["paths"].as_array().unwrap() {
        assert_eq!(
            path_problem(case["path"].as_str().unwrap()),
            case["problem"].as_str(),
            "{}",
            case["name"]
        );
    }
    for case in e["offers"].as_array().unwrap() {
        assert_eq!(
            offer_problem(&case["offer"]),
            case["problem"].as_str(),
            "{}",
            case["name"]
        );
    }
    for case in e["requests"].as_array().unwrap() {
        assert_eq!(
            request_problem(&case["request"]),
            case["problem"].as_str(),
            "{}",
            case["name"]
        );
    }
}

/// An offer entry for a file as it is now.
fn offered(root: &Path, path: &str) -> Value {
    let found = locate(root, path).unwrap();
    json!({"path": path, "bytes": found.bytes, "modified": found.modified})
}

fn served(root: &Path, file: &Value, offset: u64, length: Option<u64>) -> Vec<u8> {
    let mut out = Vec::new();
    serve_fetch(root, file, offset, length, &mut out).unwrap();
    out
}

#[test]
fn a_fetch_in_two_ranges_closes_with_the_whole_sha256() {
    let e = examples();
    let fetch = &e["fetch"];
    let content = hex(fetch["content_hex"].as_str().unwrap());
    let tmp = tempfile::tempdir().unwrap();
    let root = resolve_root(tmp.path()).unwrap();
    std::fs::create_dir_all(root.join("2026-12-18")).unwrap();
    std::fs::write(root.join("2026-12-18/cam-a.mov"), &content).unwrap();
    let mut file = offered(&root, "2026-12-18/cam-a.mov");
    file["sha256"] = fetch["sha256"].clone();

    let mut whole = Vec::new();
    for part in fetch["ranges"].as_array().unwrap() {
        let bytes = served(
            &root,
            &file,
            part["offset"].as_u64().unwrap(),
            part["length"].as_u64(),
        );
        let mut reader = bytes.as_slice();
        assert_eq!(
            read_frame(&mut reader, MAX_REQUEST).unwrap().unwrap(),
            part["header"]
        );
        let mut again = bytes.as_slice();
        let got = read_fetch(&mut again, &mut whole).unwrap();
        assert_eq!(
            got.sha256.as_deref(),
            part["closing"]["data"]["sha256"].as_str()
        );
    }
    assert_eq!(whole, content);

    // The relay of the receiving agent passes the same three parts on.
    let bytes = served(&root, &file, 0, None);
    let mut relayed = Vec::new();
    relay_fetch(&mut bytes.as_slice(), &mut relayed).unwrap();
    assert_eq!(relayed, bytes);
    let mut sink = Vec::new();
    let got = read_fetch(&mut relayed.as_slice(), &mut sink).unwrap();
    assert_eq!(got.sha256.as_deref(), fetch["sha256"].as_str());

    // Out of range.
    let bytes = served(&root, &file, content.len() as u64 + 1, None);
    assert_eq!(
        read_frame(&mut bytes.as_slice(), MAX_REQUEST)
            .unwrap()
            .unwrap(),
        fetch["out_of_range"]["header"]
    );

    // Cut in the middle: the app has what came, and resumes from there.
    let bytes = served(&root, &file, 0, None);
    let cut = &bytes[..bytes.len() / 2];
    let mut partial = Vec::new();
    let err = read_fetch(&mut &cut[..], &mut partial).unwrap_err();
    assert_eq!(err.code, "interrupted");
    assert_eq!(err.written as usize, partial.len());
    let rest = served(&root, &file, partial.len() as u64, None);
    let got = read_fetch(&mut rest.as_slice(), &mut partial).unwrap();
    assert_eq!(partial, content);
    assert_eq!(got.sha256.as_deref(), fetch["sha256"].as_str());
}

fn refused_code(root: &Path, file: &Value) -> String {
    let bytes = served(root, file, 0, None);
    let mut sink = Vec::new();
    read_fetch(&mut bytes.as_slice(), &mut sink)
        .unwrap_err()
        .code
}

#[test]
fn files_that_changed_or_leave_the_root_are_refused() {
    let tmp = tempfile::tempdir().unwrap();
    let base = resolve_root(tmp.path()).unwrap();
    let root = base.join("capture");
    std::fs::create_dir_all(root.join("sub")).unwrap();
    std::fs::write(base.join("secret.txt"), b"not offered").unwrap();
    std::fs::write(root.join("a.wav"), b"0123456789").unwrap();
    std::fs::write(root.join("sub/inside.txt"), b"inside").unwrap();

    // A symbolic link inside the root is fine; one that leaves it is not.
    #[cfg(unix)]
    {
        std::os::unix::fs::symlink(root.join("sub/inside.txt"), root.join("ok-link")).unwrap();
        std::os::unix::fs::symlink(base.join("secret.txt"), root.join("out-link")).unwrap();
        std::os::unix::fs::symlink(&base, root.join("up")).unwrap();
        assert!(locate(&root, "ok-link").is_ok());
        assert_eq!(locate(&root, "out-link").unwrap_err().code, "outside_root");
        assert_eq!(
            locate(&root, "up/secret.txt").unwrap_err().code,
            "outside_root"
        );
    }
    assert_eq!(
        locate(&root, "../secret.txt").unwrap_err().code,
        "invalid_params"
    );
    assert_eq!(locate(&root, "missing").unwrap_err().code, "changed");
    assert_eq!(locate(&root, "sub").unwrap_err().code, "changed");

    // Changed since the offer: size, and then only the date.
    let file = offered(&root, "a.wav");
    std::fs::write(root.join("a.wav"), b"0123456789+").unwrap();
    assert_eq!(refused_code(&root, &file), "changed");
    std::fs::write(root.join("a.wav"), b"0123456789").unwrap();
    let f = std::fs::File::options()
        .write(true)
        .open(root.join("a.wav"))
        .unwrap();
    f.set_modified(std::time::SystemTime::UNIX_EPOCH + std::time::Duration::from_secs(1))
        .unwrap();
    drop(f);
    assert_eq!(refused_code(&root, &file), "changed");

    // A file replaced by a link that leaves the root, after the offer.
    #[cfg(unix)]
    {
        let file = offered(&root, "sub/inside.txt");
        std::fs::remove_file(root.join("sub/inside.txt")).unwrap();
        std::os::unix::fs::symlink(base.join("secret.txt"), root.join("sub/inside.txt")).unwrap();
        assert_eq!(refused_code(&root, &file), "outside_root");
    }

    // A wrong SHA-256 in the offer closes as changed.
    let mut file = offered(&root, "a.wav");
    file["sha256"] = json!("0".repeat(64));
    assert_eq!(refused_code(&root, &file), "changed");
}

#[test]
fn modified_times_and_frames() {
    // Whole 100 ns: Windows keeps a SystemTime in 100 ns intervals and would drop the last two digits.
    let t = std::time::UNIX_EPOCH + std::time::Duration::new(1_797_588_000, 123_456_700);
    assert_eq!(modified_text(t), "2026-12-18T10:00:00.123456700Z");
    assert_eq!(utc_text(0), "1970-01-01T00:00:00Z");
    assert_eq!(utc_text(951_782_400), "2000-02-29T00:00:00Z");
    let mut buf = Vec::new();
    write_frame(&mut buf, &json!({"v": 1})).unwrap();
    assert_eq!(&buf[..4], &[0, 0, 0, 7]);
    assert_eq!(
        read_frame(&mut buf.as_slice(), MAX_REQUEST).unwrap(),
        Some(json!({"v": 1}))
    );
    assert_eq!(read_frame(&mut &b""[..], MAX_REQUEST).unwrap(), None);
    assert!(read_frame(&mut &[0u8, 0, 0, 0][..], MAX_REQUEST).is_err());
    assert!(read_frame(&mut &[0u8, 0x20, 0, 0][..], MAX_REQUEST).is_err());
}
