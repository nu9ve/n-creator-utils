//! models_v1 end to end: a QA agent serves the suite engine, a fake OpenRouter on 127.0.0.1 answers, and a
//! task calls through the agent as an app does (nu9ve-engine-v1 frames). No network, no real key. The call's
//! usage entry shows in model_usage with the cost the provider reported (nu9ve-usage-v1).
#![cfg(any(target_os = "macos", target_os = "linux"))]

use nu9ve_ipc::Record;
use serde_json::{Value, json};
use std::collections::VecDeque;
use std::io::{Read, Write};
use std::net::TcpListener;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

/// OpenRouter's reply shape, with cache and reasoning tokens and `usage.cost` as a JSON number.
const OK: &str = r#"{"id":"gen-1765216803-AbCdEfGhIjKlMnOp","provider":"OpenAI","model":"openai/gpt-5.6-terra","object":"chat.completion","created":1765216803,"choices":[{"finish_reason":"stop","native_finish_reason":"completed","index":0,"message":{"role":"assistant","content":"{\"score\": 7}"}}],"usage":{"prompt_tokens":18234,"completion_tokens":912,"total_tokens":19146,"cost":0.04123,"is_byok":false,"prompt_tokens_details":{"cached_tokens":12000,"cache_write_tokens":0},"completion_tokens_details":{"reasoning_tokens":640}}}"#;
const NO_CREDIT: &str = r#"{"error":{"message":"This request requires more credits.","code":402}}"#;

/// A fake provider: answers each connection with the next (status, body) and keeps the request bodies.
struct Fake {
    base: String,
    bodies: Arc<Mutex<Vec<(String, Value)>>>,
}

fn fake(answers: Vec<(u16, &'static str)>) -> Fake {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let base = format!("http://{}/api/v1", listener.local_addr().unwrap());
    let bodies = Arc::new(Mutex::new(Vec::new()));
    let kept = bodies.clone();
    let mut answers: VecDeque<_> = answers.into();
    std::thread::spawn(move || {
        for stream in listener.incoming() {
            let Ok(mut stream) = stream else { return };
            let mut buf = Vec::new();
            let mut chunk = [0u8; 8192];
            let (head, body) = loop {
                let n = stream.read(&mut chunk).unwrap_or(0);
                if n == 0 {
                    break (String::new(), Value::Null);
                }
                buf.extend_from_slice(&chunk[..n]);
                if let Some(i) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                    let head = String::from_utf8_lossy(&buf[..i]).into_owned();
                    let len: usize = head
                        .lines()
                        .find_map(|l| {
                            l.to_ascii_lowercase()
                                .strip_prefix("content-length:")
                                .and_then(|v| v.trim().parse().ok())
                        })
                        .unwrap_or(0);
                    while buf.len() < i + 4 + len {
                        let n = stream.read(&mut chunk).unwrap_or(0);
                        if n == 0 {
                            break;
                        }
                        buf.extend_from_slice(&chunk[..n]);
                    }
                    let end = buf.len().min(i + 4 + len);
                    break (
                        head,
                        serde_json::from_slice(&buf[i + 4..end]).unwrap_or(Value::Null),
                    );
                }
            };
            kept.lock().unwrap().push((head, body));
            let (status, text) = answers.pop_front().unwrap_or((500, "{}"));
            let reply = format!(
                "HTTP/1.1 {status} X\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{text}",
                text.len()
            );
            let _ = stream.write_all(reply.as_bytes());
        }
    });
    Fake { base, bodies }
}

fn eventually(secs: u64, mut check: impl FnMut() -> bool) -> bool {
    let deadline = Instant::now() + Duration::from_secs(secs);
    while Instant::now() < deadline {
        if check() {
            return true;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    false
}

fn command(root: &Path, base: &str, args: &[&str]) -> Command {
    let mut c = Command::new(env!("CARGO_BIN_EXE_nu9ve"));
    c.args(args)
        .env("NU9VE_AGENT_DIR", root.join("agent"))
        .env("NU9VE_DEVICE_FILE", root.join("device.json"))
        .env("NU9VE_ENGINES_DIR", root.join("engines"))
        .env("NU9VE_VOLUMES_DIR", root.join("volumes"))
        .env("NU9VE_MODELS_OPENROUTER_URL", base)
        .env_remove("NU9VE_USAGE_DIR");
    c
}

fn suite(engines: &Path) -> Option<Record> {
    match nu9ve_ipc::read_entry(engines, "suite").ok()?? {
        nu9ve_ipc::Entry {
            state: nu9ve_ipc::State::Live(r),
            ..
        } => Some(r),
        _ => None,
    }
}

fn ask(record: &Record, method: &str, params: Value) -> Result<Value, String> {
    nu9ve_ipc::request(record, method, Some(params), None, Duration::from_secs(20))
        .map_err(|e| e.code.to_string())
}

fn call_args(call_id: &str) -> Value {
    json!({"call_id": call_id, "task_key": "example-app:review:3f2a9c", "attempt": 1,
        "app": "example-app", "task": "semantic_review", "purpose": "app.task", "profile_id": "e64",
        "model": "openai/gpt-5.6-terra", "reasoning_effort": "medium",
        "messages": [{"role": "user", "content": "Un texto privado que nunca va al asiento."}],
        "response_schema": {"name": "review", "schema": {"type": "object"}},
        "max_output_tokens": 2048})
}

#[test]
fn a_task_calls_through_the_agent_and_its_usage_shows() {
    let tmp = tempfile::tempdir().unwrap();
    let root = tmp.path();
    std::fs::create_dir_all(root.join("volumes")).unwrap();
    let provider = fake(vec![(200, OK), (402, NO_CREDIT)]);
    let init = command(root, &provider.base, &["agent", "init"])
        .output()
        .unwrap();
    assert!(
        init.status.success(),
        "{}",
        String::from_utf8_lossy(&init.stderr)
    );
    let device_id = serde_json::from_slice::<Value>(&init.stdout).unwrap()["device_id"]
        .as_str()
        .unwrap()
        .to_owned();

    let mut serve = command(root, &provider.base, &["agent", "serve"])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .unwrap();
    assert!(eventually(10, || suite(&root.join("engines")).is_some()));
    let record = suite(&root.join("engines")).unwrap();
    assert!(record.has_capability("models_v1"));

    // No key yet: the call is refused before it goes out, and leaves no entry.
    assert_eq!(
        ask(&record, "model_key_state", json!({})).unwrap(),
        json!({"providers": [{"provider": "openrouter", "present": false}]})
    );
    let first = "6c1d8e2f-3a4b-4c5d-9e6f-7a8b9c0d1e2f";
    assert_eq!(
        ask(&record, "model_call", call_args(first)).unwrap_err(),
        "no_key"
    );

    let fake_key = "sk-or-v1-0000-test-not-a-real-key";
    ask(&record, "model_key_set", json!({"key": fake_key})).unwrap();
    let state = ask(
        &record,
        "model_key_state",
        json!({"provider": "openrouter"}),
    )
    .unwrap();
    assert_eq!(state["providers"][0]["present"], true);
    assert!(
        !state.to_string().contains(fake_key),
        "the key is never given back"
    );

    // What the policy refuses, before calling.
    let mut other = call_args("11111111-2222-4333-8444-555555555555");
    other["model"] = json!("openrouter/auto");
    assert_eq!(
        ask(&record, "model_call", other.clone()).unwrap_err(),
        "model_not_allowed"
    );
    other["model"] = json!("openai/gpt-5.6-terra");
    other["space"] = json!("team-1");
    assert_eq!(
        ask(&record, "model_call", other.clone()).unwrap_err(),
        "space_not_allowed"
    );
    other["space"] = Value::Null;
    other["stream"] = json!(true);
    assert_eq!(
        ask(&record, "model_call", other).unwrap_err(),
        "not_supported"
    );

    // The call.
    let reply = ask(&record, "model_call", call_args(first)).unwrap();
    assert_eq!(reply["text"], "{\"score\": 7}");
    assert_eq!(
        reply["cost"],
        json!({"status": "provider_reported", "amount": "0.041230000000", "currency": "USD"})
    );
    assert_eq!(
        reply["usage"]["tokens"],
        json!({"input": 18234, "output": 912, "reasoning": 640, "cache_read": 12000, "cache_write": 0})
    );
    assert_eq!(reply["model_actual"], "openai/gpt-5.6-terra");
    assert!(reply["usage_id"].is_string());

    // What reached the provider: the key, no data kept, the parameters required.
    let (head, body) = provider.bodies.lock().unwrap()[0].clone();
    assert!(head.contains(&format!("Authorization: Bearer {fake_key}")));
    assert_eq!(
        body["provider"],
        json!({"data_collection": "deny", "require_parameters": true})
    );
    assert_eq!(body["model"], "openai/gpt-5.6-terra");

    // The same call_id is never a second call.
    assert_eq!(
        ask(&record, "model_call", call_args(first)).unwrap_err(),
        "call_id_used"
    );
    assert_eq!(provider.bodies.lock().unwrap().len(), 1);
    let status = ask(&record, "model_call_status", json!({"call_id": first})).unwrap();
    assert_eq!(status["state"], "completed");
    assert_eq!(status["entry"]["cost"]["amount"], "0.041230000000");
    assert!(status["entry"].get("text").is_none());
    let unknown = ask(
        &record,
        "model_call_status",
        json!({"call_id": "99999999-2222-4333-8444-555555555555"}),
    )
    .unwrap();
    assert_eq!(unknown["state"], "unknown");

    // A call the provider refuses for lack of credit: an error for the app, a failed entry with its code.
    let second = "7d2e9f30-4b5c-4d6e-8f70-8b9c0d1e2f30";
    let mut args = call_args(second);
    args["attempt"] = json!(2);
    args["trigger"] = json!("retry");
    assert_eq!(
        ask(&record, "model_call", args).unwrap_err(),
        "provider_balance"
    );
    let status = ask(&record, "model_call_status", json!({"call_id": second})).unwrap();
    assert_eq!(status["state"], "failed");
    assert_eq!(status["entry"]["error"], "provider_balance");

    // model_usage: the entry with the cost OpenRouter reported, and the failure counted as unpriced.
    let usage = ask(&record, "model_usage", json!({"entries": true})).unwrap();
    assert_eq!(usage["device_id"], device_id.as_str());
    assert_eq!(usage["totals"]["calls"], 2);
    assert_eq!(usage["totals"]["unpriced"], 1);
    assert_eq!(usage["totals"]["cost"], json!({"USD": "0.041230000000"}));
    assert_eq!(usage["totals"]["tokens"]["cache_read"], 12000);
    assert_eq!(usage["by"][0]["app"], "example-app");
    assert_eq!(usage["by"][0]["model"], "openai/gpt-5.6-terra");
    let entries = usage["entries"].as_array().unwrap();
    assert_eq!(entries.len(), 2);
    let ok = entries.iter().find(|e| e["call_id"] == first).unwrap();
    assert_eq!(ok["provider_call_id"], "gen-1765216803-AbCdEfGhIjKlMnOp");
    assert_eq!(ok["route"], "byok");
    assert_eq!(ok["profile_id"], "e64");
    let filtered = ask(&record, "model_usage", json!({"task": "chat"})).unwrap();
    assert_eq!(filtered["totals"]["calls"], 0);

    // The local folder: usage/<device_id>/<YYYY-MM>.jsonl, 0600, valid entries, no content.
    let folder: PathBuf = root.join("agent/usage").join(&device_id);
    let files: Vec<PathBuf> = std::fs::read_dir(&folder)
        .unwrap()
        .map(|e| e.unwrap().path())
        .collect();
    assert_eq!(files.len(), 1);
    let text = std::fs::read_to_string(&files[0]).unwrap();
    assert!(!text.contains("privado"));
    for line in text.lines() {
        assert_eq!(nu9ve_models::usage::problem(line), None, "{line}");
    }
    use std::os::unix::fs::PermissionsExt;
    assert_eq!(
        std::fs::metadata(&files[0]).unwrap().permissions().mode() & 0o777,
        0o600
    );
    let secrets = root.join("agent/models-secrets.json");
    assert_eq!(
        std::fs::metadata(&secrets).unwrap().permissions().mode() & 0o777,
        0o600
    );

    // The key can be removed.
    ask(&record, "model_key_set", json!({"key": null})).unwrap();
    let state = ask(&record, "model_key_state", json!({})).unwrap();
    assert_eq!(state["providers"][0]["present"], false);

    ask(&record, "engine_shutdown", json!({})).unwrap();
    assert!(eventually(10, || serve.try_wait().unwrap().is_some()));
    assert!(serve.wait().unwrap().success());
}
