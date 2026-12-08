//! data/usage-examples-v1.json, the examples of nu9ve-usage-v1, against this crate: the same entry problems,
//! the same money results and errors, the same paths and the same totals as the Python reference.

use nu9ve_models::money::{Decimal, MoneyError, Round};
use nu9ve_models::usage::{self, Ledger};
use serde_json::{Value, json};
use std::path::Path;

fn examples() -> Value {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../data/usage-examples-v1.json");
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

#[test]
fn entries_valid_and_invalid() {
    let doc = examples();
    for case in doc["valid"].as_array().unwrap() {
        let text = case["text"].as_str().unwrap();
        assert_eq!(usage::problem(text), None, "{}", case["why"]);
    }
    for case in doc["invalid"].as_array().unwrap() {
        let text = case["text"].as_str().unwrap();
        assert_eq!(
            usage::problem(text).as_deref(),
            case["problem"].as_str(),
            "{}",
            case["why"]
        );
    }
}

fn run(case: &Value) -> Result<String, MoneyError> {
    let s = |k: &str| case[k].as_str().unwrap();
    let op = s("op");
    if op == "provider_number" {
        let v: Value = serde_json::from_str(s("a")).unwrap();
        let x = v.as_f64().ok_or(MoneyError::BadDecimal)?;
        return Decimal::from_provider_number(x, 12).map(|d| d.to_string());
    }
    let a = Decimal::parse(s("a"))?;
    if op == "parse" {
        return Ok(a.to_string());
    }
    let scale = case["scale"].as_u64().unwrap() as u8;
    let round = match s("round") {
        "half_away" => Round::HalfAway,
        "ceiling" => Round::Ceiling,
        other => panic!("{other}"),
    };
    if op == "rescale" {
        return a.rescale(scale, round).map(|d| d.to_string());
    }
    let b = Decimal::parse(s("b"))?;
    let out = match op {
        "add" => a.add(&b, scale, round),
        "sub" => a.sub(&b, scale, round),
        "mul" => a.mul(&b, scale, round),
        "div" => a.div(&b, scale, round),
        other => panic!("{other}"),
    };
    out.map(|d| d.to_string())
}

#[test]
fn money() {
    for case in examples()["money"].as_array().unwrap() {
        let got = match run(case) {
            Ok(text) => json!({"result": text}),
            Err(e) => json!({"error": e.code()}),
        };
        let want = match case.get("result") {
            Some(r) => json!({"result": r}),
            None => json!({"error": case["error"]}),
        };
        assert_eq!(got, want, "{case}");
    }
}

#[test]
fn ledger_paths() {
    for case in examples()["ledger"].as_array().unwrap() {
        let got = usage::path_in(
            case["folder"].as_str().unwrap(),
            case["occurred_at"].as_str().unwrap(),
        )
        .map(|p| p.to_string_lossy().replace('\\', "/"));
        assert_eq!(got.as_deref(), case["path"].as_str(), "{case}");
    }
}

#[test]
fn totals_of_a_folder() {
    let doc = examples();
    let lines: Vec<&str> = doc["totals"]["lines"]
        .as_array()
        .unwrap()
        .iter()
        .map(|l| l.as_str().unwrap())
        .collect();
    let text = lines.join("\n") + "\n";
    let read = usage::parse_lines(text.as_bytes());
    let mut got = usage::totals(usage::current(&read.entries));
    got["invalid_lines"] = json!(read.invalid_lines);
    assert_eq!(got, doc["totals"]["expected"]);
}

#[test]
fn the_writer_appends_and_closes_a_cut_line() {
    let dir = tempfile::tempdir().unwrap();
    let ledger = Ledger::new(dir.path().join("usage"));
    let doc = examples();
    let first: Value = serde_json::from_str(doc["valid"][0]["text"].as_str().unwrap()).unwrap();
    let folder = first["device_id"].as_str().unwrap().to_owned();
    let path = ledger.append(&folder, &first).unwrap();
    // A writer that died in the middle of a line.
    let mut bytes = std::fs::read(&path).unwrap();
    bytes.extend_from_slice(b"{\"contract\":\"nu9ve-us");
    std::fs::write(&path, &bytes).unwrap();
    let mut second = first.clone();
    second["id"] = json!("9a8b7c6d-5e4f-4a3b-8c2d-1e0f9a8b7c6d");
    ledger.append(&folder, &second).unwrap();
    let read = ledger.read_month(&folder, "2026-12").unwrap();
    assert_eq!(read.entries.len(), 2);
    assert_eq!(read.invalid_lines, 1);
    assert_eq!(ledger.folders().unwrap(), vec![folder.clone()]);
    assert_eq!(ledger.months(&folder).unwrap(), vec!["2026-12".to_owned()]);
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mode = std::fs::metadata(&path).unwrap().permissions().mode();
        assert_eq!(mode & 0o777, 0o600);
        let dir_mode = std::fs::metadata(path.parent().unwrap())
            .unwrap()
            .permissions()
            .mode();
        assert_eq!(dir_mode & 0o777, 0o700);
    }
    // An invalid entry is never written.
    let mut bad = first.clone();
    bad["prompt"] = json!("hola");
    assert!(ledger.append(&folder, &bad).is_err());
    assert!(ledger.append("../x", &first).is_err());
}
