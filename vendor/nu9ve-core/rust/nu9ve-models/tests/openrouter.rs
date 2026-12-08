//! The OpenRouter client against replies kept in tests/data (the shape of OpenRouter's documented replies),
//! served by a fake provider on 127.0.0.1: no network, no key. Each fake connection answers one request and
//! keeps what it was sent.

use nu9ve_models::openrouter::{Call, Client, ErrorKind, model_allowed};
use serde_json::{Value, json};
use std::io::{Read, Write};
use std::net::TcpListener;
use std::path::Path;
use std::sync::mpsc::{Receiver, channel};
use std::time::Duration;

fn data(name: &str) -> String {
    std::fs::read_to_string(
        Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("tests/data")
            .join(name),
    )
    .unwrap()
}

enum Answer {
    /// Status, extra headers, body, chunked or not.
    Reply(u16, Vec<(&'static str, &'static str)>, String, bool),
    /// Read the request and never answer.
    Silent,
}

/// A fake provider for one request: its base URL and what it received (head and body).
fn fake(answer: Answer) -> (String, Receiver<(String, Value)>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let base = format!("http://{}/api/v1", listener.local_addr().unwrap());
    let (send, got) = channel();
    std::thread::spawn(move || {
        let (mut stream, _) = listener.accept().unwrap();
        let mut buf = Vec::new();
        let mut chunk = [0u8; 4096];
        let (head, body) = loop {
            let n = stream.read(&mut chunk).unwrap();
            buf.extend_from_slice(&chunk[..n]);
            if let Some(i) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                let head = String::from_utf8(buf[..i].to_vec()).unwrap();
                let len: usize = head
                    .lines()
                    .find_map(|l| {
                        l.to_ascii_lowercase()
                            .strip_prefix("content-length:")
                            .map(|v| v.trim().parse().unwrap())
                    })
                    .unwrap_or(0);
                while buf.len() < i + 4 + len {
                    let n = stream.read(&mut chunk).unwrap();
                    buf.extend_from_slice(&chunk[..n]);
                }
                let body = serde_json::from_slice(&buf[i + 4..i + 4 + len]).unwrap_or(Value::Null);
                break (head, body);
            }
        };
        let _ = send.send((head, body));
        match answer {
            Answer::Silent => std::thread::sleep(Duration::from_secs(3)),
            Answer::Reply(status, headers, body, chunked) => {
                let mut out = format!("HTTP/1.1 {status} X\r\nContent-Type: application/json\r\n");
                for (n, v) in headers {
                    out.push_str(&format!("{n}: {v}\r\n"));
                }
                if chunked {
                    out.push_str("Transfer-Encoding: chunked\r\n\r\n");
                    for part in body.as_bytes().chunks(7) {
                        out.push_str(&format!("{:x};x=y\r\n", part.len()));
                        out.push_str(std::str::from_utf8(part).unwrap_or(""));
                        out.push_str("\r\n");
                    }
                    out.push_str("0\r\n\r\n");
                } else {
                    out.push_str(&format!("Content-Length: {}\r\n\r\n{body}", body.len()));
                }
                stream.write_all(out.as_bytes()).unwrap();
            }
        }
    });
    (base, got)
}

fn messages() -> Value {
    json!([{"role": "system", "content": "Eres breve."}, {"role": "user", "content": "Hola"}])
}

fn plain_call(messages: &Value) -> Call<'_> {
    Call {
        model: "openai/gpt-5.6-terra",
        messages,
        tools: None,
        response_schema: None,
        max_output_tokens: 1024,
        reasoning_effort: Some("medium"),
    }
}

const T: Duration = Duration::from_secs(5);

#[test]
fn a_call_with_its_cost_cache_and_reasoning() {
    let (base, got) = fake(Answer::Reply(200, vec![], data("chat-ok.json"), true));
    let m = messages();
    let reply = Client::with_base(&base, "sk-or-v1-test")
        .title("nu9ve")
        .chat(&plain_call(&m), T)
        .unwrap();
    assert_eq!(
        reply.text.as_deref(),
        Some("{\"score\": 7, \"notes\": \"Ritmo bueno.\"}")
    );
    assert_eq!(reply.cost.unwrap().to_string(), "0.041230000000");
    assert_eq!(reply.tokens.input, 18234);
    assert_eq!(reply.tokens.output, 912);
    assert_eq!(reply.tokens.reasoning, 640);
    assert_eq!(reply.tokens.cache_read, 12000);
    assert_eq!(reply.tokens.cache_write, 0);
    assert_eq!(reply.finish.as_deref(), Some("stop"));
    assert_eq!(
        reply.provider_call_id.as_deref(),
        Some("gen-1765216803-AbCdEfGhIjKlMnOp")
    );
    assert_eq!(reply.model_actual.as_deref(), Some("openai/gpt-5.6-terra"));
    assert_eq!(reply.tool_calls, json!([]));

    let (head, body) = got.recv().unwrap();
    assert!(head.starts_with("POST /api/v1/chat/completions HTTP/1.1"));
    assert!(head.contains("Authorization: Bearer sk-or-v1-test"));
    assert!(head.contains("X-Title: nu9ve"));
    assert_eq!(body["provider"], json!({"data_collection": "deny"}));
    assert_eq!(body["reasoning"], json!({"effort": "medium"}));
    assert_eq!(body["max_tokens"], 1024);
    assert_eq!(body["usage"], json!({"include": true}));
    assert_eq!(body["stream"], false);
    assert!(body.get("tools").is_none() && body.get("response_format").is_none());
}

#[test]
fn tools_and_a_schema_require_the_parameters() {
    let (base, got) = fake(Answer::Reply(200, vec![], data("chat-tools.json"), false));
    let m = messages();
    let tools = json!([{"type": "function", "function": {"name": "lookup", "parameters": {"type": "object"}}}]);
    let schema = json!({"name": "review", "schema": {"type": "object", "properties": {"score": {"type": "integer"}}}});
    let call = Call {
        model: "anthropic/claude-sonnet-4.5",
        tools: Some(&tools),
        response_schema: Some(&schema),
        reasoning_effort: None,
        ..plain_call(&m)
    };
    let reply = Client::with_base(&base, "k").chat(&call, T).unwrap();
    assert_eq!(reply.finish.as_deref(), Some("tool_calls"));
    assert_eq!(reply.tool_calls[0]["function"]["name"], "lookup");
    // 1.2345e-7 in JSON: its shortest decimal form, at 12 decimals.
    assert_eq!(reply.cost.unwrap().to_string(), "0.000000123450");
    assert_eq!(reply.tokens.cache_write, 800);

    let (_, body) = got.recv().unwrap();
    assert_eq!(
        body["provider"],
        json!({"data_collection": "deny", "require_parameters": true})
    );
    assert_eq!(body["tools"], tools);
    assert_eq!(
        body["response_format"],
        json!({"type": "json_schema", "json_schema": {"name": "review", "strict": true, "schema": schema["schema"]}})
    );
    assert!(body.get("reasoning").is_none());
}

#[test]
fn byok_at_openrouter_adds_the_upstream_cost() {
    let (base, _) = fake(Answer::Reply(200, vec![], data("chat-byok.json"), false));
    let m = messages();
    let reply = Client::with_base(&base, "k")
        .chat(&plain_call(&m), T)
        .unwrap();
    assert_eq!(reply.cost.unwrap().to_string(), "0.000126000000");
    assert_eq!(reply.finish.as_deref(), Some("length"));
}

fn error_of(
    status: u16,
    headers: Vec<(&'static str, &'static str)>,
    body: String,
) -> nu9ve_models::openrouter::ProviderError {
    let (base, _) = fake(Answer::Reply(status, headers, body, false));
    let m = messages();
    Client::with_base(&base, "k")
        .chat(&plain_call(&m), T)
        .unwrap_err()
}

#[test]
fn errors_are_normalized() {
    let e = error_of(401, vec![], data("error-401.json"));
    assert_eq!(
        (e.code(), e.status, e.sent),
        ("provider_auth", Some(401), true)
    );
    assert_eq!(e.message, "No auth credentials found");

    assert_eq!(
        error_of(402, vec![], data("error-402.json")).code(),
        "provider_balance"
    );

    let e = error_of(429, vec![("Retry-After", "12")], data("error-429.json"));
    assert_eq!((e.code(), e.retry_after), ("provider_rate_limit", Some(12)));

    assert_eq!(
        error_of(503, vec![], data("error-503.json")).code(),
        "provider_unavailable"
    );
    assert_eq!(
        error_of(400, vec![], data("error-400.json")).code(),
        "provider_request"
    );
    assert_eq!(
        error_of(502, vec![], "<html>Bad gateway</html>".into()).code(),
        "provider_unavailable"
    );
    assert_eq!(
        error_of(408, vec![], "{}".into()).code(),
        "provider_timeout"
    );
    // An error inside a 200.
    assert_eq!(
        error_of(200, vec![], data("chat-error-in-choice.json")).code(),
        "provider_unavailable"
    );
    assert_eq!(
        error_of(200, vec![], data("chat-negative-cost.json")).code(),
        "invalid_provider_response"
    );
    assert_eq!(
        error_of(200, vec![], "not json".into()).code(),
        "invalid_provider_response"
    );
    assert_eq!(
        error_of(200, vec![], "{\"choices\":[]}".into()).code(),
        "invalid_provider_response"
    );
}

#[test]
fn a_provider_that_does_not_answer_is_a_timeout_after_sending() {
    let (base, _) = fake(Answer::Silent);
    let m = messages();
    let e = Client::with_base(&base, "k")
        .chat(&plain_call(&m), Duration::from_millis(400))
        .unwrap_err();
    assert_eq!((e.kind, e.sent), (ErrorKind::Timeout, true));
}

#[test]
fn nothing_listening_is_unavailable_and_never_sent() {
    let port = TcpListener::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap()
        .port();
    let m = messages();
    let e = Client::with_base(format!("http://127.0.0.1:{port}/api/v1"), "k")
        .chat(&plain_call(&m), T)
        .unwrap_err();
    assert_eq!((e.kind, e.sent), (ErrorKind::Unavailable, false));
}

#[test]
fn the_catalog_keeps_only_exact_models() {
    let (base, got) = fake(Answer::Reply(200, vec![], data("models.json"), true));
    let models = Client::with_base(&base, "k").models(T).unwrap();
    let slugs: Vec<&str> = models.iter().map(|m| m.slug.as_str()).collect();
    assert_eq!(
        slugs,
        [
            "anthropic/claude-sonnet-4.5",
            "openai/gpt-5.6-terra",
            "qwen/qwen3-235b-a22b:thinking"
        ]
    );
    let gpt = models[1].to_json();
    assert_eq!(gpt["price_per_token"]["input"], "0.000001250000");
    assert_eq!(gpt["price_per_token"]["cache_read"], "0.000000125000");
    assert_eq!(gpt["price_per_token"]["cache_write"], Value::Null);
    assert_eq!(
        gpt["supports"],
        json!({"tools": true, "response_schema": true, "reasoning": true})
    );
    assert_eq!(gpt["max_output_tokens"], 128000);
    // A variable price ("-1") is no price.
    assert_eq!(
        models[2].to_json()["price_per_token"]["reasoning"],
        Value::Null
    );
    assert!(
        got.recv()
            .unwrap()
            .0
            .starts_with("GET /api/v1/models HTTP/1.1")
    );
}

#[test]
fn model_rules() {
    for ok in [
        "openai/gpt-5.6-terra",
        "anthropic/claude-sonnet-4.5",
        "qwen/qwen3-235b-a22b:thinking",
    ] {
        assert!(model_allowed(ok), "{ok}");
    }
    for no in [
        "openrouter/auto",
        "~anthropic/claude-sonnet-latest",
        "openai/gpt-latest",
        "meta-llama/llama-3.3-70b-instruct:free",
        "deepseek/deepseek-v3.2:nitro",
        "x/y:floor",
        "x/y:online",
        "gpt-4o",
        "OpenAI/GPT-4o",
        "a/b/c",
        "",
    ] {
        assert!(!model_allowed(no), "{no}");
    }
}
