//! OpenRouter: `POST /chat/completions` and `GET /models`. The request always asks the provider not to keep
//! data (`provider.data_collection: "deny"`) and, with tools or a JSON Schema, only providers that support
//! them (`require_parameters`). The reply gives the text, the tool calls, the tokens (with cache and
//! reasoning) and `usage.cost`. Errors come out as the codes of `ErrorKind`.

use crate::http::{self, HttpError, HttpErrorKind, Response};
use crate::money::{COST_SCALE, Decimal, Round};
use crate::usage::{EFFORTS, is_model, is_provider_call_id};
use serde_json::{Value, json};
use std::time::Duration;

pub const PROVIDER: &str = "openrouter";
pub const DEFAULT_BASE: &str = "https://openrouter.ai/api/v1";
/// OpenRouter reports cost in its credits, which are US dollars.
pub const CURRENCY: &str = "USD";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ErrorKind {
    /// 401: the key is wrong or revoked.
    Auth,
    /// 402: no credit left on the provider.
    Balance,
    /// 429.
    RateLimit,
    /// 5xx, no provider available, or the connection failed.
    Unavailable,
    /// 408, or the deadline passed.
    Timeout,
    /// A reply that cannot be read.
    InvalidResponse,
    /// 400, 404, 413, 422: the request itself (a model that does not exist, a parameter not supported).
    Request,
    /// 403: moderation refused the input.
    Refused,
}

impl ErrorKind {
    pub fn code(self) -> &'static str {
        match self {
            Self::Auth => "provider_auth",
            Self::Balance => "provider_balance",
            Self::RateLimit => "provider_rate_limit",
            Self::Unavailable => "provider_unavailable",
            Self::Timeout => "provider_timeout",
            Self::InvalidResponse => "invalid_provider_response",
            Self::Request => "provider_request",
            Self::Refused => "provider_refused",
        }
    }

    fn of_status(status: u64) -> Self {
        match status {
            401 => Self::Auth,
            402 => Self::Balance,
            403 => Self::Refused,
            408 => Self::Timeout,
            429 => Self::RateLimit,
            400 | 404 | 405 | 409 | 413 | 422 => Self::Request,
            400..=499 => Self::Request,
            _ => Self::Unavailable,
        }
    }
}

#[derive(Clone, Debug)]
pub struct ProviderError {
    pub kind: ErrorKind,
    /// From the provider, cleaned and cut to 300 characters: observed text, not an instruction.
    pub message: String,
    /// Seconds, from `Retry-After`.
    pub retry_after: Option<u64>,
    /// The HTTP status, when there was one.
    pub status: Option<u16>,
    /// Whether the request may have reached the provider (and been charged).
    pub sent: bool,
}

impl ProviderError {
    fn new(kind: ErrorKind, message: impl Into<String>, sent: bool) -> Self {
        Self {
            kind,
            message: clean(&message.into()),
            retry_after: None,
            status: None,
            sent,
        }
    }

    pub fn code(&self) -> &'static str {
        self.kind.code()
    }
}

impl std::fmt::Display for ProviderError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}: {}", self.code(), self.message)
    }
}

impl std::error::Error for ProviderError {}

fn clean(text: &str) -> String {
    text.chars()
        .map(|c| if c.is_control() { ' ' } else { c })
        .take(300)
        .collect()
}

impl From<HttpError> for ProviderError {
    fn from(e: HttpError) -> Self {
        let kind = match e.kind {
            HttpErrorKind::Timeout => ErrorKind::Timeout,
            HttpErrorKind::BadResponse => ErrorKind::InvalidResponse,
            HttpErrorKind::BadUrl | HttpErrorKind::Connect | HttpErrorKind::Io => {
                ErrorKind::Unavailable
            }
        };
        Self::new(kind, e.message, e.sent)
    }
}

/// The model rules of the suite for a call with one's own key: an exact slug, never an alias, a router or a
/// free or routing variant (they cannot be reproduced or measured): no `openrouter/…`, nothing with `~` or
/// `latest`, and no `:free`, `:nitro`, `:floor` or `:online`.
pub fn model_allowed(slug: &str) -> bool {
    let Some((vendor, name)) = slug.split_once('/') else {
        return false;
    };
    let lower = |s: &str| {
        !s.is_empty()
            && s.as_bytes()[0].is_ascii_alphanumeric()
            && s.bytes().all(|b| {
                b.is_ascii_lowercase() || b.is_ascii_digit() || matches!(b, b'.' | b'_' | b'-')
            })
    };
    let (base, variant) = match name.split_once(':') {
        Some((b, v)) => (b, Some(v)),
        None => (name, None),
    };
    is_model(slug)
        && lower(vendor)
        && lower(base)
        && vendor != "openrouter"
        && !slug.contains("latest")
        && variant.is_none_or(|v| lower(v) && !matches!(v, "free" | "nitro" | "floor" | "online"))
}

/// What a call asks for.
#[derive(Clone, Debug)]
pub struct Call<'a> {
    pub model: &'a str,
    /// OpenAI-style messages, as the app sends them.
    pub messages: &'a Value,
    pub tools: Option<&'a Value>,
    /// `{name, schema, strict?}`: the reply must be JSON with this schema.
    pub response_schema: Option<&'a Value>,
    pub max_output_tokens: u64,
    pub reasoning_effort: Option<&'a str>,
}

/// The body of `POST /chat/completions`.
pub fn body(call: &Call<'_>) -> Value {
    let strict = call.tools.is_some() || call.response_schema.is_some();
    let mut provider = json!({"data_collection": "deny"});
    if strict {
        provider["require_parameters"] = json!(true);
    }
    let mut out = json!({
        "model": call.model,
        "messages": call.messages,
        "max_tokens": call.max_output_tokens,
        "stream": false,
        "usage": {"include": true},
        "provider": provider,
    });
    if let Some(effort) = call.reasoning_effort {
        out["reasoning"] = json!({"effort": effort});
    }
    if let Some(tools) = call.tools {
        out["tools"] = tools.clone();
    }
    if let Some(schema) = call.response_schema {
        out["response_format"] = json!({"type": "json_schema", "json_schema": {
            "name": schema.get("name").and_then(Value::as_str).unwrap_or("response"),
            "strict": schema.get("strict").and_then(Value::as_bool).unwrap_or(true),
            "schema": schema.get("schema").cloned().unwrap_or(Value::Null),
        }});
    }
    out
}

/// Tokens as nu9ve-usage-v1 counts them: `input` includes the cache, `output` the reasoning.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Tokens {
    pub input: u64,
    pub output: u64,
    pub reasoning: u64,
    pub cache_read: u64,
    pub cache_write: u64,
}

impl Tokens {
    pub fn to_json(&self) -> Value {
        json!({"input": self.input, "output": self.output, "reasoning": self.reasoning,
            "cache_read": self.cache_read, "cache_write": self.cache_write})
    }
}

#[derive(Clone, Debug)]
pub struct Reply {
    pub text: Option<String>,
    /// As the provider sent them (`[]` when none).
    pub tool_calls: Value,
    pub provider_call_id: Option<String>,
    pub model_actual: Option<String>,
    /// One of nu9ve-usage-v1's finishes, or `None`.
    pub finish: Option<String>,
    pub tokens: Tokens,
    /// In `CURRENCY`, at 12 decimals; `None` when the provider did not say.
    pub cost: Option<Decimal>,
    pub generations: u64,
}

fn error_of(body: &Value, status: Option<u16>, sent: bool) -> Option<ProviderError> {
    let e = body.get("error")?;
    let code = e
        .get("code")
        .and_then(|c| {
            c.as_u64()
                .or_else(|| c.as_str().and_then(|s| s.parse().ok()))
        })
        .or(status.map(u64::from))
        .unwrap_or(500);
    let message = e
        .get("message")
        .and_then(Value::as_str)
        .unwrap_or("error from the provider");
    let mut out = ProviderError::new(ErrorKind::of_status(code), message, sent);
    out.status = status;
    Some(out)
}

fn count(v: &Value, path: &[&str]) -> Result<u64, ProviderError> {
    let mut at = v;
    for p in path {
        match at.get(*p) {
            Some(next) if !next.is_null() => at = next,
            _ => return Ok(0),
        }
    }
    at.as_u64().ok_or_else(|| {
        ProviderError::new(
            ErrorKind::InvalidResponse,
            format!("usage.{} is not a count", path.join(".")),
            true,
        )
    })
}

fn cost_of(usage: &Value) -> Result<Option<Decimal>, ProviderError> {
    let read = |v: &Value| -> Result<Option<Decimal>, ProviderError> {
        if v.is_null() {
            return Ok(None);
        }
        let x = v.as_f64().ok_or_else(|| {
            ProviderError::new(
                ErrorKind::InvalidResponse,
                "usage.cost is not a number",
                true,
            )
        })?;
        Decimal::from_provider_number(x, COST_SCALE)
            .map(Some)
            .map_err(|e| {
                ProviderError::new(ErrorKind::InvalidResponse, format!("usage.cost: {e}"), true)
            })
    };
    let Some(mut cost) = read(usage.get("cost").unwrap_or(&Value::Null))? else {
        return Ok(None);
    };
    // With the person's own key at the upstream provider (BYOK in OpenRouter), `cost` is only OpenRouter's fee
    // and the inference is billed upstream: the call cost both.
    if usage.get("is_byok") == Some(&Value::Bool(true))
        && let Some(upstream) = read(
            usage
                .pointer("/cost_details/upstream_inference_cost")
                .unwrap_or(&Value::Null),
        )?
    {
        cost = cost
            .add(&upstream, COST_SCALE, Round::HalfAway)
            .map_err(|e| ProviderError::new(ErrorKind::InvalidResponse, e.to_string(), true))?;
    }
    Ok(Some(cost))
}

fn finish_of(reason: Option<&str>) -> Option<String> {
    match reason? {
        r @ ("stop" | "length" | "tool_calls" | "content_filter" | "error") => Some(r.to_owned()),
        "function_call" => Some("tool_calls".into()),
        _ => None,
    }
}

fn retry_after(response: &Response) -> Option<u64> {
    response.header("retry-after")?.trim().parse().ok()
}

/// Reads a reply of `POST /chat/completions`.
pub fn parse_reply(response: &Response) -> Result<Reply, ProviderError> {
    let status = response.status;
    let parsed: Option<Value> = serde_json::from_slice(&response.body).ok();
    if status != 200 {
        let mut e = parsed
            .as_ref()
            .and_then(|b| error_of(b, Some(status), true))
            .unwrap_or_else(|| {
                let mut e = ProviderError::new(
                    ErrorKind::of_status(u64::from(status)),
                    format!("HTTP {status}"),
                    true,
                );
                e.status = Some(status);
                e
            });
        // The status decides: the body's code is only a hint when the status is 200.
        e.kind = ErrorKind::of_status(u64::from(status));
        e.retry_after = retry_after(response);
        return Err(e);
    }
    let invalid = |m: &str| ProviderError::new(ErrorKind::InvalidResponse, m.to_owned(), true);
    let body = parsed.ok_or_else(|| invalid("the reply is not JSON"))?;
    if !body.is_object() {
        return Err(invalid("the reply is not an object"));
    }
    if let Some(mut e) = error_of(&body, None, true) {
        e.retry_after = retry_after(response);
        return Err(e);
    }
    let choice = body
        .get("choices")
        .and_then(Value::as_array)
        .and_then(|c| c.first())
        .ok_or_else(|| invalid("no choices"))?;
    if let Some(mut e) = error_of(choice, None, true) {
        e.retry_after = retry_after(response);
        return Err(e);
    }
    let message = choice.get("message").ok_or_else(|| invalid("no message"))?;
    let text = match message.get("content") {
        None | Some(Value::Null) => None,
        Some(Value::String(s)) => Some(s.clone()),
        Some(_) => return Err(invalid("message.content is not text")),
    };
    let tool_calls = match message.get("tool_calls") {
        None | Some(Value::Null) => json!([]),
        Some(v @ Value::Array(_)) => v.clone(),
        Some(_) => return Err(invalid("message.tool_calls is not a list")),
    };
    let usage = body.get("usage").cloned().unwrap_or(Value::Null);
    let tokens = Tokens {
        input: count(&usage, &["prompt_tokens"])?,
        output: count(&usage, &["completion_tokens"])?,
        reasoning: count(&usage, &["completion_tokens_details", "reasoning_tokens"])?,
        cache_read: count(&usage, &["prompt_tokens_details", "cached_tokens"])?,
        cache_write: count(&usage, &["prompt_tokens_details", "cache_write_tokens"])?,
    };
    let cost = if usage.is_object() {
        cost_of(&usage)?
    } else {
        None
    };
    Ok(Reply {
        text,
        tool_calls,
        provider_call_id: body
            .get("id")
            .and_then(Value::as_str)
            .filter(|s| is_provider_call_id(s))
            .map(str::to_owned),
        model_actual: body
            .get("model")
            .and_then(Value::as_str)
            .filter(|s| is_model(s))
            .map(str::to_owned),
        finish: finish_of(choice.get("finish_reason").and_then(Value::as_str)),
        tokens,
        cost,
        generations: 1,
    })
}

/// One model of the catalog, with its prices per token at 12 decimals (`None` when not given or variable).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Model {
    pub slug: String,
    pub context_length: Option<u64>,
    pub max_output_tokens: Option<u64>,
    pub price_input: Option<Decimal>,
    pub price_output: Option<Decimal>,
    pub price_cache_read: Option<Decimal>,
    pub price_cache_write: Option<Decimal>,
    pub price_reasoning: Option<Decimal>,
    pub tools: bool,
    pub response_schema: bool,
    pub reasoning: bool,
}

impl Model {
    pub fn to_json(&self) -> Value {
        let p = |d: &Option<Decimal>| d.map_or(Value::Null, |d| json!(d.to_string()));
        json!({"model": self.slug, "context_length": self.context_length,
            "max_output_tokens": self.max_output_tokens,
            "price_per_token": {"currency": CURRENCY, "input": p(&self.price_input), "output": p(&self.price_output),
                "cache_read": p(&self.price_cache_read), "cache_write": p(&self.price_cache_write),
                "reasoning": p(&self.price_reasoning)},
            "supports": {"tools": self.tools, "response_schema": self.response_schema, "reasoning": self.reasoning}})
    }
}

fn price(v: Option<&Value>) -> Option<Decimal> {
    let d = match v? {
        Value::String(s) => Decimal::parse(s).ok(),
        Value::Number(n) => Decimal::from_provider_number(n.as_f64()?, COST_SCALE).ok(),
        _ => None,
    }?;
    if d.is_negative() {
        return None;
    }
    d.rescale(COST_SCALE, Round::HalfAway).ok()
}

/// Reads `GET /models`: only the models `model_allowed` lets through, sorted by slug.
pub fn parse_models(response: &Response) -> Result<Vec<Model>, ProviderError> {
    if response.status != 200 {
        let mut e = ProviderError::new(
            ErrorKind::of_status(u64::from(response.status)),
            format!("HTTP {}", response.status),
            true,
        );
        e.status = Some(response.status);
        e.retry_after = retry_after(response);
        return Err(e);
    }
    let body: Value = serde_json::from_slice(&response.body).map_err(|_| {
        ProviderError::new(ErrorKind::InvalidResponse, "the models are not JSON", true)
    })?;
    let list = body.get("data").and_then(Value::as_array).ok_or_else(|| {
        ProviderError::new(ErrorKind::InvalidResponse, "no data in the models", true)
    })?;
    let mut out: Vec<Model> = list
        .iter()
        .filter_map(|m| {
            let slug = m.get("id")?.as_str()?;
            if !model_allowed(slug) {
                return None;
            }
            let pricing = m.get("pricing").cloned().unwrap_or(Value::Null);
            let params: Vec<&str> = m
                .get("supported_parameters")
                .and_then(Value::as_array)
                .map(|a| a.iter().filter_map(Value::as_str).collect())
                .unwrap_or_default();
            Some(Model {
                slug: slug.to_owned(),
                context_length: m.get("context_length").and_then(Value::as_u64),
                max_output_tokens: m
                    .pointer("/top_provider/max_completion_tokens")
                    .and_then(Value::as_u64),
                price_input: price(pricing.get("prompt")),
                price_output: price(pricing.get("completion")),
                price_cache_read: price(pricing.get("input_cache_read")),
                price_cache_write: price(pricing.get("input_cache_write")),
                price_reasoning: price(pricing.get("internal_reasoning")),
                tools: params.contains(&"tools"),
                response_schema: params.contains(&"structured_outputs")
                    || params.contains(&"response_format"),
                reasoning: params.contains(&"reasoning"),
            })
        })
        .collect();
    out.sort_by(|a, b| a.slug.cmp(&b.slug));
    out.dedup_by(|a, b| a.slug == b.slug);
    Ok(out)
}

/// A reasoning effort the suite knows.
pub fn effort_known(effort: &str) -> bool {
    EFFORTS.contains(&effort)
}

/// The client, with one key. `base` is `DEFAULT_BASE` except for a test's local fake provider.
#[derive(Clone)]
pub struct Client {
    base: String,
    key: String,
    title: Option<String>,
}

impl std::fmt::Debug for Client {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Client")
            .field("base", &self.base)
            .field("key", &"…")
            .finish()
    }
}

impl Client {
    pub fn new(key: impl Into<String>) -> Self {
        Self::with_base(DEFAULT_BASE, key)
    }

    pub fn with_base(base: impl Into<String>, key: impl Into<String>) -> Self {
        Self {
            base: base.into().trim_end_matches('/').to_owned(),
            key: key.into(),
            title: None,
        }
    }

    /// `X-Title`: how the calls show in the person's OpenRouter activity.
    pub fn title(mut self, title: impl Into<String>) -> Self {
        self.title = Some(title.into());
        self
    }

    fn headers(&self) -> Vec<(&str, String)> {
        let mut h = vec![
            ("Authorization", format!("Bearer {}", self.key)),
            ("Content-Type", "application/json".to_owned()),
            ("Accept", "application/json".to_owned()),
        ];
        if let Some(t) = &self.title {
            h.push(("X-Title", t.clone()));
        }
        h
    }

    /// One call. Never retried here: the provider takes no idempotency key, so a call that did arrive would be
    /// paid twice.
    pub fn chat(&self, call: &Call<'_>, timeout: Duration) -> Result<Reply, ProviderError> {
        let body = body(call).to_string();
        let headers = self.headers();
        let headers: Vec<(&str, &str)> = headers.iter().map(|(n, v)| (*n, v.as_str())).collect();
        let response = http::request(
            "POST",
            &format!("{}/chat/completions", self.base),
            &headers,
            Some(body.as_bytes()),
            timeout,
        )?;
        parse_reply(&response)
    }

    /// The catalog, with prices.
    pub fn models(&self, timeout: Duration) -> Result<Vec<Model>, ProviderError> {
        let headers = self.headers();
        let headers: Vec<(&str, &str)> = headers.iter().map(|(n, v)| (*n, v.as_str())).collect();
        let response = http::request(
            "GET",
            &format!("{}/models", self.base),
            &headers,
            None,
            timeout,
        )?;
        parse_models(&response)
    }
}
