//! data/transcript-examples-v1.json against this crate, and what those cases do not reach: the edges of the numbers,
//! repeated keys, the characters §3 trims and the comparison of two documents.

use nu9ve_transcript::*;
use serde_json::{Value, json};

fn cases(group: &str, count: usize) -> Vec<Value> {
    let mut examples: Value =
        serde_json::from_str(include_str!("../../../data/transcript-examples-v1.json")).unwrap();
    let Value::Array(cases) = examples[group].take() else {
        panic!("{group} is not a list");
    };
    assert!(cases.len() >= count, "{group}: {}", cases.len());
    cases
}

fn text<'a>(case: &'a Value, key: &str) -> &'a str {
    case[key].as_str().unwrap()
}

fn bytes(doc: &Value) -> Vec<u8> {
    serde_json::to_vec(doc).unwrap()
}

/// A valid document with these words, as text, so a case can write its numbers its own way.
fn with_words(words: &str) -> String {
    format!(
        r#"{{"contract":"nu9ve-transcript/1","duration":0,"text":"a","words":{words},"segments":[{{"start":0,"end":1,"text":"a"}}]}}"#
    )
}

#[test]
fn records() {
    for case in cases("records", 45) {
        let pad = "a".repeat(case["pad"].as_u64().unwrap() as usize);
        let raw = text(&case, "text").replace("@PAD@", &pad);
        let expected = case["problem"].as_str();
        assert_eq!(problem(raw.as_bytes()), expected, "{}", case["name"]);
        // A reader takes what is valid and what only lacks the normal form.
        match (parse(raw.as_bytes()), expected) {
            (Ok(doc), None | Some("not_canonical")) => {
                assert_eq!(problem(&bytes(&doc)), None, "{}", case["name"]);
            }
            (Err(code), Some(expected)) => assert_eq!(code, expected, "{}", case["name"]),
            (got, _) => panic!("{}: {got:?}", case["name"]),
        }
    }
}

#[test]
fn normals() {
    for case in cases("normals", 19) {
        let name = text(&case, "name");
        let input: Value = serde_json::from_str(text(&case, "input")).unwrap();
        assert_eq!(shape_problem(&input), None, "{name}");
        let output = normal(&input);
        assert!(same(&output, &case["output"]), "{name}: {output}");
        assert_eq!(parse(text(&case, "input").as_bytes()), Ok(output.clone()));
        assert_eq!(normal(&output), output, "{name}");
        assert_eq!(problem(&bytes(&output)), None, "{name}");
    }
}

#[test]
fn captions_lines() {
    for case in cases("captions", 14) {
        let got = captions::problem(text(&case, "text").as_bytes());
        assert_eq!(got, case["problem"].as_str(), "{}", case["name"]);
    }
}

#[test]
fn views() {
    for case in cases("views", 7) {
        let mut view = captions::View::new();
        for line in case["lines"].as_array().unwrap() {
            view.feed(line.as_str().unwrap().as_bytes());
        }
        let shown = view.shown();
        let got = json!({"finals": shown.finals, "partial": shown.partial});
        assert_eq!(got, case["view"], "{}", case["name"]);
    }
}

#[test]
fn a_repeated_key_is_the_last_one() {
    let raw = with_words("[]").replace(r#""duration":0"#, r#""duration":"x","duration":0"#);
    assert_eq!(problem(raw.as_bytes()), None);
    let raw = with_words("[]").replace(r#""duration":0"#, r#""duration":0,"duration":"x""#);
    assert_eq!(problem(raw.as_bytes()), Some("bad_duration"));
}

#[test]
fn numbers() {
    let doc = |from: &str, to: &str| with_words("[]").replace(from, to);
    for constant in ["NaN", "Infinity", "-Infinity"] {
        let raw = doc(
            r#""duration":0"#,
            &format!(r#""duration":0,"x":{constant}"#),
        );
        assert_eq!(problem(raw.as_bytes()), Some("not_json"), "{constant}");
    }
    for (epoch, expected) in [
        ("null", None),
        ("9007199254740991", None),
        ("9007199254740992", Some("bad_epoch")),
        ("1.0", Some("bad_epoch")),
        ("1e3", Some("bad_epoch")),
        ("true", Some("bad_epoch")),
    ] {
        let raw = doc(
            r#""duration":0"#,
            &format!(r#""duration":0,"epoch_us":{epoch}"#),
        );
        assert_eq!(problem(raw.as_bytes()), expected, "{epoch}");
    }
    // The nearest double of every decimal, or the text a normal form writes is not the one it reads.
    let raw = with_words(r#"[{"start":0.5914077758789062,"end":0.7299999999999999,"word":"a"}]"#);
    assert_eq!(problem(raw.as_bytes()), None);
    let words = &parse(raw.as_bytes()).unwrap()["words"];
    assert_eq!(
        words[0]["end"].as_f64().unwrap().to_bits(),
        0x3FE7_5C28_F5C2_8F5B
    );
    // -0.0 clamps to 0.0, and is equal to it.
    let raw = with_words(r#"[{"start":-0.0,"end":1,"word":"a"}]"#);
    assert_eq!(problem(raw.as_bytes()), None);
    let words = &parse(raw.as_bytes()).unwrap()["words"];
    assert!(words[0]["start"].as_f64().unwrap().is_sign_positive());
    // A time that no double holds is not in normal form.
    let raw = with_words(r#"[{"start":0,"end":9007199254740993,"word":"a"}]"#);
    assert_eq!(problem(raw.as_bytes()), Some("not_canonical"));
}

#[test]
fn only_white_space_is_trimmed() {
    let word = |word: &str| {
        let words = json!([{"start": 0, "end": 1, "word": word}]).to_string();
        parse(with_words(&words).as_bytes()).unwrap()["words"].clone()
    };
    for c in "\t\n\u{b}\u{c}\r \u{85}\u{a0}\u{1680}\u{2000}\u{200a}\u{2028}\u{2029}\u{202f}\u{205f}\u{3000}".chars() {
        assert_eq!(word(&format!("{c}a{c}"))[0]["word"], "a", "{c:?}");
    }
    for c in ['\u{180e}', '\u{200b}', '\u{2060}', '\u{feff}'] {
        assert_eq!(word(&format!("{c}a"))[0]["word"], format!("{c}a"), "{c:?}");
    }
    assert_eq!(word("a\u{0}\u{7f}\u{9f}b")[0]["word"], "a   b");
}

#[test]
fn same_compares_numbers_by_value() {
    assert!(same(
        &json!({"a": [1, {"b": 2.0}]}),
        &json!({"a": [1.0, {"b": 2}]})
    ));
    assert!(same(&json!(0), &json!(-0.0)));
    assert!(same(&json!({"events": [], "a": 1}), &json!({"a": 1})));
    for (a, b) in [
        (json!({"a": 1}), json!({"a": 1, "b": 1})),
        (json!({"a": 1, "events": [1]}), json!({"a": 1})),
        (json!({"events": null}), json!({})),
        (json!({"a": {"events": []}}), json!({"a": {}})),
        (json!(1), json!(true)),
        (json!(1), json!("1")),
        (
            json!(9_007_199_254_740_993_u64),
            json!(9_007_199_254_740_992.0),
        ),
        (json!(u64::MAX), json!(18_446_744_073_709_551_615.0)),
    ] {
        assert!(!same(&a, &b) && !same(&b, &a), "{a} {b}");
    }
}

#[test]
fn a_null_events_is_valid_but_not_normal() {
    let raw = with_words("[]").replace(r#""words""#, r#""events":null,"words""#);
    assert_eq!(problem(raw.as_bytes()), Some("not_canonical"));
    assert_eq!(parse(raw.as_bytes()).unwrap()["events"], json!([]));
}

#[test]
fn a_value_with_a_problem_has_no_normal_form() {
    for value in [json!([]), json!({"text": " a "})] {
        assert!(shape_problem(&value).is_some());
        assert_eq!(normal(&value), value);
    }
}

#[test]
fn a_line_of_captions_at_its_limit() {
    let line = |size: usize| {
        let empty = r#"{"t":0,"u":0,"kind":"final","text":""}"#;
        empty.replace(r#""""#, &format!(r#""{}""#, "a".repeat(size - empty.len())))
    };
    assert_eq!(captions::problem(line(captions::MAX_LINE).as_bytes()), None);
    assert_eq!(
        captions::problem(line(captions::MAX_LINE + 1).as_bytes()),
        Some("too_large")
    );
}
