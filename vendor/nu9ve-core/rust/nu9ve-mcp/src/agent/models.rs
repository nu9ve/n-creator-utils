//! `models_v1`: the agent calls language models for the apps with the person's own key (route `byok`), kept
//! only in the agent's keychain, and writes a usage entry of each call (nu9ve-usage-v1) in its own folder,
//! `usage/<device_id>/`. Methods of the `suite` engine, for apps; not MCP tools.
//!
//! - `model_key_set`, `model_key_state`: store (or remove) the key, and say whether there is one, never what.
//! - `model_call`: resolve space and model, call, write the entry, answer with text, usage and cost.
//! - `model_call_status`: what became of a `call_id` (an app asks before repeating one whose reply it lost).
//! - `model_usage`: entries and sums of this machine, by month, app, task and model.
//! - `model_catalog`: the models allowed, with their prices per token, kept for when there is no network.
//!
//! This cut has no policy yet (tiers, allowed list, budgets, confirmation): a call names its model, which must
//! pass `nu9ve_models::openrouter::model_allowed`, and its space is `personal`.

use nu9ve_engine::RpcError;
use nu9ve_models::openrouter::{self, Call, Client, ProviderError};
use nu9ve_models::usage::{self, Ledger};
use serde_json::{Map, Value, json};
use std::collections::{BTreeMap, HashMap};
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{Duration, Instant};

pub const CAPABILITY: &str = "models_v1";
pub const METHODS: [&str; 6] = [
    "model_call",
    "model_call_status",
    "model_usage",
    "model_catalog",
    "model_key_set",
    "model_key_state",
];
const PROVIDERS: [&str; 1] = [openrouter::PROVIDER];
const KEY_ACCOUNT: &str = "api_key";
/// In QA only: where the fake provider listens.
const BASE_OVERRIDE: &str = "NU9VE_MODELS_OPENROUTER_URL";
const DEFAULT_TIMEOUT_MS: u64 = 120_000;
const CATALOG_FILE: &str = "models-catalog.json";
const CATALOG_FRESH_SECS: i64 = 24 * 3600;

pub fn owns(method: &str) -> bool {
    METHODS.contains(&method)
}

fn invalid(message: impl Into<String>) -> RpcError {
    RpcError::new("invalid_params", message)
}

fn internal(e: impl std::fmt::Display) -> RpcError {
    RpcError::new("internal_error", e.to_string())
}

fn provider_error(e: &ProviderError) -> RpcError {
    let mut message = format!("El proveedor respondió: {}", e.message);
    if let Some(s) = e.retry_after {
        message.push_str(&format!(" (reintentar en {s} s)"));
    }
    RpcError::new(e.code(), message)
}

/// The key of a provider: the keychain (`xyz.nu9ve.models.<provider>`), or in QA `models-secrets.json`, `0600`.
mod keys {
    use super::*;

    fn service(provider: &str) -> String {
        format!("xyz.nu9ve.models.{provider}")
    }

    fn qa_file(dir: &Path) -> PathBuf {
        dir.join("models-secrets.json")
    }

    fn qa_all(dir: &Path) -> Map<String, Value> {
        fs::read(qa_file(dir))
            .ok()
            .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
            .and_then(|v| v.as_object().cloned())
            .unwrap_or_default()
    }

    fn qa_write(dir: &Path, all: Map<String, Value>) -> io::Result<()> {
        fs::create_dir_all(dir)?;
        let path = qa_file(dir);
        nu9ve_fs::atomic_write(&path, Value::Object(all).to_string().as_bytes())
            .map_err(io::Error::other)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&path, fs::Permissions::from_mode(0o600))?;
        }
        Ok(())
    }

    pub fn get(dir: &Path, provider: &str) -> io::Result<Option<String>> {
        if super::super::qa() {
            return Ok(qa_all(dir)
                .get(provider)
                .and_then(Value::as_str)
                .map(str::to_owned));
        }
        #[cfg(target_os = "macos")]
        {
            match security_framework::passwords::get_generic_password(
                &service(provider),
                KEY_ACCOUNT,
            ) {
                Ok(bytes) => Ok(String::from_utf8(bytes).ok()),
                Err(e) if e.code() == -25300 => Ok(None), // errSecItemNotFound
                Err(e) => Err(io::Error::other(format!("keychain: {e}"))),
            }
        }
        #[cfg(windows)]
        {
            let found = super::super::wincred::get(&service(provider), KEY_ACCOUNT)?;
            Ok(found.and_then(|bytes| String::from_utf8(bytes).ok()))
        }
        #[cfg(not(any(target_os = "macos", windows)))]
        {
            let _ = (dir, service(provider), KEY_ACCOUNT);
            Ok(None)
        }
    }

    pub fn set(dir: &Path, provider: &str, key: Option<&str>) -> io::Result<()> {
        if super::super::qa() {
            let mut all = qa_all(dir);
            match key {
                Some(k) => all.insert(provider.to_owned(), json!(k)),
                None => all.remove(provider),
            };
            return qa_write(dir, all);
        }
        #[cfg(target_os = "macos")]
        {
            use security_framework::passwords;
            let service = service(provider);
            match key {
                Some(k) => passwords::set_generic_password(&service, KEY_ACCOUNT, k.as_bytes()),
                None => match passwords::delete_generic_password(&service, KEY_ACCOUNT) {
                    Err(e) if e.code() == -25300 => Ok(()),
                    other => other,
                },
            }
            .map_err(|e| io::Error::other(format!("keychain: {e}")))
        }
        #[cfg(windows)]
        {
            let service = service(provider);
            match key {
                Some(k) => super::super::wincred::set(&service, KEY_ACCOUNT, k.as_bytes()),
                None => super::super::wincred::delete(&service, KEY_ACCOUNT),
            }
        }
        #[cfg(not(any(target_os = "macos", windows)))]
        {
            let _ = (dir, provider, key);
            Err(io::Error::new(
                io::ErrorKind::Unsupported,
                "the keychain of this system is not supported yet",
            ))
        }
    }
}

/// What `models_v1` keeps while the agent runs: the calls in flight, by `call_id`.
pub struct Service {
    dir: PathBuf,
    device_id: String,
    ledger: Ledger,
    running: Mutex<HashMap<String, (String, Instant)>>,
}

/// Where usage goes: `NU9VE_USAGE_DIR`, else in QA `<agent>/usage`, else the suite's `usage` folder.
fn usage_root(agent_dir: &Path) -> Option<PathBuf> {
    if std::env::var_os("NU9VE_USAGE_DIR").is_none() && super::qa() {
        return Some(agent_dir.join("usage"));
    }
    usage::default_root()
}

fn text<'a>(args: &'a Map<String, Value>, key: &str) -> Result<Option<&'a str>, RpcError> {
    match args.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) => Ok(Some(s)),
        Some(_) => Err(invalid(format!("{key} es texto."))),
    }
}

fn required<'a>(
    args: &'a Map<String, Value>,
    key: &str,
    ok: fn(&str) -> bool,
) -> Result<&'a str, RpcError> {
    match text(args, key)? {
        Some(s) if ok(s) => Ok(s),
        Some(_) => Err(invalid(format!("{key} no es válido."))),
        None => Err(invalid(format!("Falta {key}."))),
    }
}

fn optional<'a>(
    args: &'a Map<String, Value>,
    key: &str,
    ok: fn(&str) -> bool,
) -> Result<Option<&'a str>, RpcError> {
    match text(args, key)? {
        Some(s) if !ok(s) => Err(invalid(format!("{key} no es válido."))),
        other => Ok(other),
    }
}

fn number(
    args: &Map<String, Value>,
    key: &str,
    low: u64,
    high: u64,
) -> Result<Option<u64>, RpcError> {
    match args.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(v) => v
            .as_u64()
            .filter(|n| (low..=high).contains(n))
            .map(Some)
            .ok_or_else(|| invalid(format!("{key} es un entero de {low} a {high}."))),
    }
}

fn only(args: &Map<String, Value>, known: &[&str]) -> Result<(), RpcError> {
    let mut keys: Vec<&String> = args.keys().collect();
    keys.sort();
    match keys.into_iter().find(|k| !known.contains(&k.as_str())) {
        Some(k) => Err(invalid(format!("No conozco {k}."))),
        None => Ok(()),
    }
}

fn provider_of(args: &Map<String, Value>) -> Result<&'static str, RpcError> {
    let p = text(args, "provider")?.unwrap_or(openrouter::PROVIDER);
    PROVIDERS
        .iter()
        .find(|known| **known == p)
        .copied()
        .ok_or_else(|| RpcError::new("provider_not_supported", format!("{p} no está soportado.")))
}

const CALL_FIELDS: [&str; 20] = [
    "call_id",
    "task_key",
    "attempt",
    "app",
    "task",
    "purpose",
    "trigger",
    "parent_call_id",
    "profile_id",
    "space",
    "provider",
    "model",
    "reasoning_effort",
    "messages",
    "tools",
    "response_schema",
    "max_output_tokens",
    "stream",
    "confirm_above",
    "timeout_ms",
];

/// A call after its checks.
struct Asked<'a> {
    call_id: &'a str,
    task_key: &'a str,
    attempt: u64,
    app: &'a str,
    task: &'a str,
    purpose: &'a str,
    trigger: &'a str,
    parent_call_id: Option<&'a str>,
    profile_id: Option<&'a str>,
    space: &'static str,
    provider: &'static str,
    call: Call<'a>,
    timeout: Duration,
}

fn messages_ok(v: &Value) -> bool {
    v.as_array().is_some_and(|list| {
        (1..=1000).contains(&list.len())
            && list.iter().all(|m| {
                m.as_object().is_some_and(|o| {
                    o.get("role").and_then(Value::as_str).is_some_and(|r| {
                        matches!(r, "system" | "developer" | "user" | "assistant" | "tool")
                    })
                })
            })
    })
}

fn asked(args: &Map<String, Value>) -> Result<Asked<'_>, RpcError> {
    only(args, &CALL_FIELDS)?;
    if args.get("stream").is_some_and(|s| s != &Value::Bool(false)) {
        return Err(RpcError::new(
            "not_supported",
            "Este agente todavía no manda la respuesta por partes: llama sin stream.",
        ));
    }
    if args.get("confirm_above").is_some_and(|c| !c.is_null()) {
        return Err(RpcError::new(
            "not_supported",
            "Este agente todavía no estima antes de llamar: no puede pedir confirmación.",
        ));
    }
    let space = match text(args, "space")? {
        None | Some("personal") => "personal",
        Some(_) => {
            return Err(RpcError::new(
                "space_not_allowed",
                "Por ahora sólo se puede gastar en el espacio personal, con la clave propia.",
            ));
        }
    };
    let model = required(args, "model", usage::is_model)?;
    if !openrouter::model_allowed(model) {
        return Err(RpcError::new(
            "model_not_allowed",
            "Ese modelo no se permite: va un slug exacto, sin alias, enrutador ni variante gratis o de ruta.",
        ));
    }
    let messages = args
        .get("messages")
        .filter(|m| messages_ok(m))
        .ok_or_else(|| invalid("messages es una lista de 1 a 1000 mensajes con role."))?;
    let tools = match args.get("tools") {
        None | Some(Value::Null) => None,
        Some(t @ Value::Array(list))
            if (1..=128).contains(&list.len()) && list.iter().all(Value::is_object) =>
        {
            Some(t)
        }
        Some(_) => return Err(invalid("tools es una lista de 1 a 128 herramientas.")),
    };
    let response_schema = match args.get("response_schema") {
        None | Some(Value::Null) => None,
        Some(s)
            if s.get("schema").is_some_and(Value::is_object)
                && s.get("name").is_none_or(|n| {
                    n.as_str().is_some_and(|n| {
                        (1..=64).contains(&n.len())
                            && n.bytes()
                                .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
                    })
                }) =>
        {
            Some(s)
        }
        Some(_) => return Err(invalid("response_schema es {name?, schema, strict?}.")),
    };
    let purpose = required(args, "purpose", |p| usage::PURPOSES.contains(&p))?;
    let trigger = optional(args, "trigger", |t| usage::TRIGGERS.contains(&t))?.unwrap_or("user");
    Ok(Asked {
        call_id: required(args, "call_id", usage::is_uuid)?,
        task_key: required(args, "task_key", usage::is_task_key)?,
        attempt: number(args, "attempt", 1, 1000)?.ok_or_else(|| invalid("Falta attempt."))?,
        app: required(args, "app", usage::is_app)?,
        task: required(args, "task", usage::is_task)?,
        purpose,
        trigger,
        parent_call_id: optional(args, "parent_call_id", usage::is_uuid)?,
        profile_id: optional(args, "profile_id", usage::is_profile)?,
        space,
        provider: provider_of(args)?,
        call: Call {
            model,
            messages,
            tools,
            response_schema,
            max_output_tokens: number(args, "max_output_tokens", 1, 1_000_000)?
                .ok_or_else(|| invalid("Falta max_output_tokens."))?,
            reasoning_effort: optional(args, "reasoning_effort", openrouter::effort_known)?,
        },
        timeout: Duration::from_millis(
            number(args, "timeout_ms", 1000, 600_000)?.unwrap_or(DEFAULT_TIMEOUT_MS),
        ),
    })
}

fn month_of(now: &str) -> String {
    now[..7].to_owned()
}

impl Service {
    pub fn new(dir: &Path, device_id: &str) -> Option<Self> {
        Some(Self {
            dir: dir.to_owned(),
            device_id: device_id.to_owned(),
            ledger: Ledger::new(usage_root(dir)?),
            running: Mutex::new(HashMap::new()),
        })
    }

    pub fn method(&self, method: &str, args: &Map<String, Value>) -> Result<Value, RpcError> {
        match method {
            "model_key_set" => self.key_set(args),
            "model_key_state" => self.key_state(args),
            "model_call" => self.call(args),
            "model_call_status" => self.status(args),
            "model_usage" => self.usage(args),
            "model_catalog" => self.catalog(args),
            _ => Err(RpcError::new("unknown_method", "No hay ese método.")),
        }
    }

    fn client(&self, provider: &str, key: String) -> Client {
        let base = if super::qa() {
            std::env::var(BASE_OVERRIDE).ok()
        } else {
            None
        };
        let _ = provider;
        Client::with_base(base.as_deref().unwrap_or(openrouter::DEFAULT_BASE), key).title("nu9ve")
    }

    fn key_set(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        only(args, &["provider", "key"])?;
        let provider = provider_of(args)?;
        let key = match args.get("key") {
            Some(Value::Null) => None,
            Some(Value::String(k))
                if (8..=512).contains(&k.len())
                    && k.bytes().all(|b| (0x21..=0x7e).contains(&b)) =>
            {
                Some(k.as_str())
            }
            _ => {
                return Err(invalid(
                    "key es la clave (8 a 512 caracteres sin espacios) o null para quitarla.",
                ));
            }
        };
        keys::set(&self.dir, provider, key).map_err(internal)?;
        Ok(json!({"provider": provider, "present": key.is_some()}))
    }

    fn key_state(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        only(args, &["provider"])?;
        let list: Vec<&str> = match text(args, "provider")? {
            Some(_) => vec![provider_of(args)?],
            None => PROVIDERS.to_vec(),
        };
        let mut out = Vec::new();
        for p in list {
            let present = keys::get(&self.dir, p).map_err(internal)?.is_some();
            out.push(json!({"provider": p, "present": present}));
        }
        Ok(json!({"providers": out}))
    }

    /// The last entry of a `call_id` in this machine's folder, newest month first.
    fn find(&self, call_id: &str) -> io::Result<Option<Value>> {
        let mut months = self.ledger.months(&self.device_id)?;
        months.reverse();
        for month in months {
            let read = self.ledger.read_month(&self.device_id, &month)?;
            if let Some(e) = read
                .entries
                .into_iter()
                .rev()
                .find(|e| e["call_id"] == call_id)
            {
                return Ok(Some(e));
            }
        }
        Ok(None)
    }

    fn call(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let a = asked(args)?;
        let key = keys::get(&self.dir, a.provider)
            .map_err(internal)?
            .ok_or_else(|| {
                RpcError::new(
                    "no_key",
                    "No hay clave de este proveedor en el agente: guárdala con model_key_set.",
                )
            })?;
        {
            let mut running = self.running.lock().map_err(|_| internal("models lock"))?;
            if running.contains_key(a.call_id) {
                return Err(RpcError::new(
                    "call_running",
                    "Esa llamada sigue en curso: espera y pregunta con model_call_status.",
                ));
            }
            if self.find(a.call_id).map_err(internal)?.is_some() {
                return Err(RpcError::new(
                    "call_id_used",
                    "Ese call_id ya se usó: su resultado está en model_call_status. Una llamada nueva lleva otro.",
                ));
            }
            running.insert(
                a.call_id.to_owned(),
                (nu9ve_device::now_utc(), Instant::now()),
            );
        }
        let started = Instant::now();
        let result = self.client(a.provider, key).chat(&a.call, a.timeout);
        let latency = u64::try_from(started.elapsed().as_millis())
            .unwrap_or(u64::MAX)
            .min(86_400_000);
        let out = self.settle(&a, result, latency);
        if let Ok(mut running) = self.running.lock() {
            running.remove(a.call_id);
        }
        out
    }

    /// Writes the entry of a call that went out (§4 of nu9ve-usage-v1) and answers.
    fn settle(
        &self,
        a: &Asked<'_>,
        result: Result<openrouter::Reply, ProviderError>,
        latency_ms: u64,
    ) -> Result<Value, RpcError> {
        let id = nu9ve_json::uid().map_err(|e| internal(e.message))?;
        let mut entry = json!({
            "contract": usage::CONTRACT, "id": id, "call_id": a.call_id, "task_key": a.task_key,
            "attempt": a.attempt, "occurred_at": nu9ve_device::now_utc(), "device_id": self.device_id,
            "space": a.space, "profile_id": a.profile_id, "app": a.app, "task": a.task, "purpose": a.purpose,
            "trigger": a.trigger, "parent_call_id": a.parent_call_id, "route": "byok", "provider": a.provider,
            "provider_call_id": null, "model_requested": a.call.model, "model_actual": null,
            "reasoning_effort": a.call.reasoning_effort, "generations": 0, "finish": null,
            "latency_ms": latency_ms, "tokens": openrouter::Tokens::default().to_json(),
            "cost": {"status": "unpriced", "amount": null, "currency": null}, "charge": null, "outcome": "ok",
        });
        let reply = match result {
            Err(e) if !e.sent => return Err(provider_error(&e)),
            Err(e) => {
                entry["outcome"] = json!("failed");
                entry["error"] = json!(e.code());
                self.write(&entry);
                return Err(provider_error(&e));
            }
            Ok(reply) => reply,
        };
        entry["provider_call_id"] = json!(reply.provider_call_id);
        entry["model_actual"] = json!(reply.model_actual);
        entry["generations"] = json!(reply.generations);
        entry["finish"] = json!(reply.finish);
        entry["tokens"] = reply.tokens.to_json();
        if let Some(cost) = reply.cost {
            entry["cost"] = json!({"status": "provider_reported", "amount": cost.to_string(), "currency": openrouter::CURRENCY});
        }
        let written = self.write(&entry);
        Ok(json!({
            "call_id": a.call_id, "usage_id": written.then_some(id), "text": reply.text,
            "tool_calls": reply.tool_calls, "model_actual": entry["model_actual"], "finish": entry["finish"],
            "usage": {"tokens": entry["tokens"], "generations": entry["generations"], "latency_ms": latency_ms},
            "cost": entry["cost"], "charge": null,
        }))
    }

    /// The evidence is never the reason a reply is lost: a write that fails is logged, and the reply goes out.
    fn write(&self, entry: &Value) -> bool {
        match self.ledger.append(&self.device_id, entry) {
            Ok(_) => true,
            Err(e) => {
                super::serve::log(&format!("usage entry not written: {e}"));
                false
            }
        }
    }

    fn status(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        only(args, &["call_id"])?;
        let call_id = required(args, "call_id", usage::is_uuid)?;
        if let Some((since, _)) = self
            .running
            .lock()
            .map_err(|_| internal("models lock"))?
            .get(call_id)
        {
            return Ok(json!({"call_id": call_id, "state": "running", "since": since}));
        }
        Ok(match self.find(call_id).map_err(internal)? {
            Some(entry) => {
                let state = if matches!(entry["outcome"].as_str(), Some("ok" | "cache_hit")) {
                    "completed"
                } else {
                    "failed"
                };
                json!({"call_id": call_id, "state": state, "entry": entry})
            }
            None => json!({"call_id": call_id, "state": "unknown"}),
        })
    }

    fn usage(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        only(
            args,
            &[
                "from", "to", "space", "app", "task", "model", "entries", "limit",
            ],
        )?;
        let this_month = month_of(&nu9ve_device::now_utc());
        let from = optional(args, "from", usage::is_month)?
            .unwrap_or(&this_month)
            .to_owned();
        let to = optional(args, "to", usage::is_month)?
            .unwrap_or(&this_month)
            .to_owned();
        if from > to {
            return Err(invalid("from va antes de to."));
        }
        let space = optional(args, "space", usage::is_space)?;
        let app = optional(args, "app", usage::is_app)?;
        let task = optional(args, "task", usage::is_task)?;
        let model = optional(args, "model", usage::is_model)?;
        let want_entries = match args.get("entries") {
            None | Some(Value::Null) => false,
            Some(Value::Bool(b)) => *b,
            Some(_) => return Err(invalid("entries es sí o no.")),
        };
        let limit = number(args, "limit", 1, 1000)?.unwrap_or(100) as usize;
        // This machine's folders: the agent's and those of apps that wrote without it.
        let mut all = Vec::new();
        let mut invalid_lines = 0;
        let mut folders = Vec::new();
        for folder in self.ledger.folders().map_err(internal)? {
            if !folder.starts_with(&self.device_id) {
                continue;
            }
            folders.push(folder.clone());
            for month in self.ledger.months(&folder).map_err(internal)? {
                if month < from || month > to {
                    continue;
                }
                let read = self.ledger.read_month(&folder, &month).map_err(internal)?;
                invalid_lines += read.invalid_lines;
                all.extend(read.entries);
            }
        }
        let matches = |e: &&Value| {
            space.is_none_or(|s| e["space"] == s)
                && app.is_none_or(|s| e["app"] == s)
                && task.is_none_or(|s| e["task"] == s)
                && model.is_none_or(|s| e["model_requested"] == s || e["model_actual"] == s)
        };
        let counted: Vec<&Value> = usage::current(&all).into_iter().filter(matches).collect();
        let mut groups: BTreeMap<(String, String, String), Vec<&Value>> = BTreeMap::new();
        for e in &counted {
            let model = e["model_actual"]
                .as_str()
                .or(e["model_requested"].as_str())
                .unwrap_or_default();
            groups
                .entry((
                    e["app"].as_str().unwrap_or_default().to_owned(),
                    e["task"].as_str().unwrap_or_default().to_owned(),
                    model.to_owned(),
                ))
                .or_default()
                .push(e);
        }
        let by: Vec<Value> = groups
            .into_iter()
            .map(|((app, task, model), list)| {
                let mut t = usage::totals(list);
                t["app"] = json!(app);
                t["task"] = json!(task);
                t["model"] = json!(model);
                t
            })
            .collect();
        let mut out = json!({"device_id": self.device_id, "from": from, "to": to, "folders": folders,
            "invalid_lines": invalid_lines, "totals": usage::totals(counted.iter().copied()), "by": by});
        if want_entries {
            let mut newest: Vec<&Value> = counted.clone();
            newest.sort_by(|x, y| y["occurred_at"].as_str().cmp(&x["occurred_at"].as_str()));
            newest.truncate(limit);
            out["entries"] = json!(newest);
        }
        Ok(out)
    }

    fn catalog(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        only(args, &["provider", "models", "refresh"])?;
        let provider = provider_of(args)?;
        let wanted: Option<Vec<&str>> = match args.get("models") {
            None | Some(Value::Null) => None,
            Some(Value::Array(list)) if list.len() <= 200 => Some(
                list.iter()
                    .map(|m| {
                        m.as_str()
                            .ok_or_else(|| invalid("models es una lista de slugs."))
                    })
                    .collect::<Result<_, _>>()?,
            ),
            Some(_) => return Err(invalid("models es una lista de hasta 200 slugs.")),
        };
        let refresh = args.get("refresh") == Some(&Value::Bool(true));
        let path = self.dir.join(CATALOG_FILE);
        let cached: Option<Value> = fs::read(&path)
            .ok()
            .and_then(|b| serde_json::from_slice(&b).ok());
        let now = nu9ve_device::unix_now();
        let fresh = cached
            .as_ref()
            .and_then(|c| c["fetched_unix"].as_i64())
            .is_some_and(|t| now - t < CATALOG_FRESH_SECS);
        let (doc, stale) = if fresh && !refresh {
            (cached.unwrap_or_default(), false)
        } else {
            let key = keys::get(&self.dir, provider)
                .map_err(internal)?
                .unwrap_or_default();
            match self.client(provider, key).models(Duration::from_secs(30)) {
                Ok(models) => {
                    let doc = json!({"provider": provider, "fetched_at": nu9ve_device::now_utc(), "fetched_unix": now,
                        "models": models.iter().map(openrouter::Model::to_json).collect::<Vec<_>>()});
                    if let Err(e) = nu9ve_fs::atomic_write(&path, doc.to_string().as_bytes()) {
                        super::serve::log(&format!("models catalog not kept: {e}"));
                    }
                    (doc, false)
                }
                // Without network, the last one kept, marked stale.
                Err(e) => match cached {
                    Some(c) => (c, true),
                    None => return Err(provider_error(&e)),
                },
            }
        };
        let models: Vec<Value> = doc["models"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|m| {
                wanted
                    .as_ref()
                    .is_none_or(|w| m["model"].as_str().is_some_and(|s| w.contains(&s)))
            })
            .cloned()
            .collect();
        Ok(
            json!({"provider": provider, "fetched_at": doc["fetched_at"], "stale": stale, "models": models}),
        )
    }
}
