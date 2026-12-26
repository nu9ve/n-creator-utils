//! `speech_v1` (nu9ve-speech-v1): the models of this machine and speech to text, for all the apps. What is heavy goes
//! one at a time through a queue, whoever asks for it, and each thing is an action (nu9ve-action-v1) that the app
//! follows with `action_progress`. Methods of the `suite` engine, for apps; not MCP tools.
//!
//! - `model_local_state`: the models of the catalog and which ones are here.
//! - `model_install`, `model_remove`: their weights, only when a person asked for them.
//! - `transcribe`, `transcribe_result`: a recording of this machine to a nu9ve-transcript-v1 file.
//! - `action_progress`, `action_cancel`: of the actions above.

use nu9ve_engine::RpcError;
use nu9ve_progress::{End, Measure, Progress, Start, Store as Records};
use nu9ve_speech::catalog::{Catalog, Model, Runner};
use nu9ve_speech::store::Store;
use nu9ve_speech::{Cancel, Failure, audio, whisper};
use serde_json::{Map, Value, json};
use std::collections::HashMap;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError, mpsc};
use std::time::{Duration, Instant};

pub const CAPABILITIES: [&str; 2] = ["speech_v1", "action_progress_v1"];
pub const METHODS: [&str; 7] = [
    "model_local_state",
    "model_install",
    "model_remove",
    "transcribe",
    "transcribe_result",
    "action_progress",
    "action_cancel",
];
const TASK: &str = "asr";
/// In QA only: another catalog, and the program instead of the installed runner.
const CATALOG_OVERRIDE: &str = "NU9VE_MODELS_CATALOG";
const PROGRAM_OVERRIDE: &str = "NU9VE_WHISPER_CLI";

pub fn owns(method: &str) -> bool {
    METHODS.contains(&method)
}

fn invalid(message: impl Into<String>) -> RpcError {
    RpcError::new("invalid_params", message)
}

fn internal(e: impl std::fmt::Display) -> RpcError {
    RpcError::new("internal_error", e.to_string())
}

fn held<T>(lock: &Mutex<T>) -> MutexGuard<'_, T> {
    lock.lock().unwrap_or_else(PoisonError::into_inner)
}

/// What the person reads when an action fails (§6).
fn words(e: &Failure) -> &'static str {
    match e.code {
        "no_audio" => "No se encontró la grabación.",
        "bad_audio" => "No se pudo leer el audio de la grabación.",
        "download_failed" => "La descarga se cortó. Al reintentar sigue donde iba.",
        "download_mismatch" => "Lo que se bajó no es lo que dice el catálogo, y se borró.",
        "runner_failed" => "El programa que transcribe no pudo terminar.",
        _ => "No se pudo escribir en la carpeta de modelos.",
    }
}

/// The records of the actions, one file each, and beside them the transcripts.
struct Files {
    folder: PathBuf,
    /// The beat and the writer of a record never cross.
    one: Mutex<()>,
}

impl Files {
    fn at(&self, progress_id: &str, kind: &str) -> PathBuf {
        let name = &nu9ve_json::sha256_hex(progress_id.as_bytes())[..32];
        self.folder.join(format!("{name}.{kind}.json"))
    }

    fn read(&self, progress_id: &str) -> io::Result<Option<Value>> {
        match fs::read(self.at(progress_id, "action")) {
            Ok(bytes) => Ok(serde_json::from_slice(&bytes).ok()),
            Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(None),
            Err(e) => Err(e),
        }
    }

    fn write(&self, progress_id: &str, record: &Value) -> io::Result<()> {
        let path = self.at(progress_id, "action");
        nu9ve_fs::atomic_write(&path, record.to_string().as_bytes()).map_err(io::Error::other)
    }

    /// Closes the actions of an agent that is gone (`first`) and retires what finished a day ago.
    fn tidy(&self, first: bool) {
        let now = nu9ve_progress::now_utc();
        for entry in fs::read_dir(&self.folder).into_iter().flatten().flatten() {
            let path = entry.path();
            let Some(record) = path
                .to_str()
                .filter(|p| p.ends_with(".action.json"))
                .and_then(|p| fs::read(p).ok())
                .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
            else {
                continue;
            };
            let Some(id) = record["progress_id"].as_str() else {
                continue;
            };
            if nu9ve_progress::expired(&record, &now, nu9ve_progress::KEEP_SECONDS) {
                let _ = fs::remove_file(self.at(id, "transcript"));
                let _ = fs::remove_file(&path);
            } else if first
                && let Some(closed) =
                    nu9ve_progress::close_abandoned(&record, &now, Some(false), None)
            {
                let _ = self.write(id, &closed);
            }
        }
    }
}

impl Records for Files {
    fn load(&self, progress_id: &str) -> io::Result<Option<Value>> {
        self.read(progress_id)
    }

    fn save(&self, progress_id: &str, record: &Value) -> io::Result<()> {
        let _one = held(&self.one);
        self.write(progress_id, record)
    }

    fn touch(&self, progress_id: &str, now: &str) -> io::Result<bool> {
        let _one = held(&self.one);
        match self.read(progress_id)? {
            Some(mut record) if nu9ve_progress::is_running(&record) => {
                if record["updated_at"].as_str().is_none_or(|at| at < now) {
                    record["updated_at"] = json!(now);
                    self.write(progress_id, &record)?;
                }
                Ok(true)
            }
            _ => Ok(false),
        }
    }
}

/// An action that waits or runs.
struct Active {
    cancel: Cancel,
    model: String,
    installs: bool,
}

struct Inner {
    folder: PathBuf,
    catalog: Catalog,
    store: Store,
    records: Arc<Files>,
    active: Mutex<HashMap<String, Active>>,
}

type Job = Box<dyn FnOnce() + Send>;

pub struct Service {
    inner: Arc<Inner>,
    /// One transcription at a time: each model takes from hundreds of megabytes to gigabytes of memory.
    heavy: Mutex<mpsc::Sender<Job>>,
    downloads: Mutex<mpsc::Sender<Job>>,
}

fn queue(name: &str) -> io::Result<Mutex<mpsc::Sender<Job>>> {
    let (sender, jobs) = mpsc::channel::<Job>();
    std::thread::Builder::new()
        .name(name.into())
        .spawn(move || {
            for job in jobs {
                // One that breaks does not take the queue with it; its record stops beating.
                if std::panic::catch_unwind(std::panic::AssertUnwindSafe(job)).is_err() {
                    super::serve::log("speech: an action broke");
                }
            }
        })?;
    Ok(Mutex::new(sender))
}

fn args_only(args: &Map<String, Value>, known: &[&str]) -> Result<(), RpcError> {
    match args.keys().find(|k| !known.contains(&k.as_str())) {
        Some(k) => Err(invalid(format!("No conozco {k}."))),
        None => Ok(()),
    }
}

fn text<'a>(args: &'a Map<String, Value>, key: &str) -> Result<Option<&'a str>, RpcError> {
    match args.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) if !s.is_empty() && !s.contains('\0') => Ok(Some(s)),
        Some(_) => Err(invalid(format!("{key} es texto."))),
    }
}

fn progress_id(args: &Map<String, Value>) -> Result<&str, RpcError> {
    text(args, "progress_id")?
        .filter(|id| nu9ve_progress::valid_id(id))
        .ok_or_else(|| invalid("progress_id no es válido."))
}

/// BCP 47, as far as it matters here.
fn is_language(tag: &str) -> bool {
    let mut parts = tag.split('-');
    parts
        .next()
        .is_some_and(|p| (2..=3).contains(&p.len()) && p.bytes().all(|b| b.is_ascii_lowercase()))
        && tag.len() <= 35
        && parts.all(|p| (1..=8).contains(&p.len()) && p.bytes().all(|b| b.is_ascii_alphanumeric()))
}

impl Inner {
    /// The program of a runner: the one of the catalog, or on a system it has no build for, the one the person
    /// installed with Homebrew.
    fn program(&self, runner: &Runner) -> Option<PathBuf> {
        if super::qa()
            && let Some(path) = std::env::var_os(PROGRAM_OVERRIDE)
        {
            return Some(path.into());
        }
        match &runner.item {
            Some(item) => self.store.program(item, &runner.program),
            None => ["/opt/homebrew/bin", "/usr/local/bin"]
                .iter()
                .map(|folder| Path::new(folder).join(&runner.program))
                .find(|p| p.is_file()),
        }
    }

    fn runner(&self, model: &Model) -> Result<&Runner, RpcError> {
        self.catalog
            .runner(&model.runner)
            .ok_or_else(|| internal("the catalog has no such runner"))
    }

    /// Ready to work: its weights and its program.
    fn ready(&self, model: &Model) -> Option<(PathBuf, PathBuf)> {
        let weights = self.store.installed(&model.item)?;
        let program = self.program(self.catalog.runner(&model.runner)?)?;
        Some((program, weights.join(&model.item.files[0].path)))
    }

    /// What is still to download for a model.
    fn missing(&self, model: &Model) -> Vec<nu9ve_speech::catalog::Item> {
        let runner = self
            .catalog
            .runner(&model.runner)
            .filter(|r| self.program(r).is_none())
            .and_then(|r| r.item.clone());
        let weights = self
            .store
            .installed(&model.item)
            .is_none()
            .then(|| model.item.clone());
        runner.into_iter().chain(weights).collect()
    }

    fn state(&self) -> Value {
        let default = self.catalog.default_for(TASK).map(|m| m.item.id.clone());
        let installing: HashMap<String, String> = held(&self.active)
            .iter()
            .filter(|(_, a)| a.installs)
            .map(|(id, a)| (a.model.clone(), id.clone()))
            .collect();
        let models: Vec<Value> = self
            .catalog
            .models
            .iter()
            .map(|m| {
                let id = &m.item.id;
                let missing = self.missing(m);
                let runner = self.catalog.runner(&m.runner);
                let supported =
                    runner.is_some_and(|r| r.item.is_some() || self.program(r).is_some());
                let state = if installing.contains_key(id) {
                    "installing"
                } else if self.ready(m).is_some() {
                    "installed"
                } else {
                    "missing"
                };
                json!({
                    "id": id, "task": m.task, "title": m.title, "revision": m.item.revision, "license": m.license,
                    "commercial": m.commercial, "languages": m.languages, "bytes": m.item.bytes(),
                    "memory_bytes": m.memory_bytes, "default": default.as_ref() == Some(id), "supported": supported,
                    "state": state, "download_bytes": missing.iter().map(|i| i.bytes()).sum::<u64>(),
                    "progress_id": installing.get(id),
                })
            })
            .collect();
        json!({"models": models, "folder": self.store.root()})
    }

    fn install(
        &self,
        model: &Model,
        cancel: &Cancel,
        progress: &mut Progress<Files>,
    ) -> Result<String, Failure> {
        let missing = self.missing(model);
        let total: u64 = missing.iter().map(|i| i.bytes()).sum();
        let mut before = 0;
        for item in &missing {
            cancel.check()?;
            self.store.install(item, cancel, &mut |now| {
                measure(progress, "copying", before + now, total);
            })?;
            before += item.bytes();
        }
        Ok(format!("{} quedó instalado.", model.title))
    }

    fn transcribe(
        &self,
        asked: &Asked,
        cancel: &Cancel,
        progress: &mut Progress<Files>,
    ) -> Result<String, Failure> {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        cancel.check()?;
        let kept = |e: io::Error| Failure::new("store_failed", e.to_string());
        let (program, weights) = self
            .ready(&asked.model)
            .ok_or_else(|| Failure::new("runner_failed", "the model is gone"))?;
        let name = format!(
            "{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        );
        let work = Work(self.folder.join("work").join(name));
        fs::create_dir_all(&work.0).map_err(kept)?;
        let duration = audio::prepare(&asked.audio, &whisper::input(&work.0), cancel)?;
        measure(progress, "analyzing", 0, 100);
        let request = whisper::Request {
            program: &program,
            weights: &weights,
            model: &asked.model.item.id,
            revision: &asked.model.item.revision,
            folder: &work.0,
            duration,
            language: asked.language.as_deref(),
        };
        let transcript = whisper::transcribe(&request, cancel, &mut |done| {
            measure(progress, "analyzing", done.into(), 100);
        })?;
        nu9ve_fs::atomic_write(
            &self.records.at(&asked.progress_id, "transcript"),
            transcript.to_string().as_bytes(),
        )
        .map_err(|e| Failure::new("store_failed", e.to_string()))?;
        let count = transcript["words"].as_array().map_or(0, Vec::len);
        Ok(match count {
            0 => "No se oyó a nadie hablar.".into(),
            1 => "1 palabra transcrita.".into(),
            n => format!("{n} palabras transcritas."),
        })
    }
}

/// The folder of one transcription, which holds its audio: it goes with it.
struct Work(PathBuf);

impl Drop for Work {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

struct Asked {
    progress_id: String,
    audio: PathBuf,
    model: Model,
    language: Option<String>,
}

fn measure(progress: &mut Progress<Files>, stage: &str, done: u64, total: u64) {
    let measure = Measure {
        done,
        total: Some(total),
        stage: Some(stage.into()),
        ..Measure::default()
    };
    if let Err(e) = progress.report(measure, false) {
        super::serve::log(&format!("speech progress: {e}"));
    }
}

impl Service {
    /// `None`, said in the log, when this machine has no folder for the models.
    pub fn start(agent_dir: &Path) -> Option<Self> {
        let catalog = match std::env::var_os(CATALOG_OVERRIDE).filter(|_| super::qa()) {
            None => Ok(Catalog::built_in()),
            Some(path) => fs::read(path)
                .map_err(|e| Failure::new("bad_catalog", e.to_string()))
                .and_then(|b| Catalog::parse(&b)),
        };
        let root = if super::qa() && std::env::var_os("NU9VE_MODELS_DIR").is_none() {
            Some(agent_dir.join("models"))
        } else {
            nu9ve_speech::store::default_root()
        };
        let folder = agent_dir.join("speech");
        let started = catalog.map_err(io::Error::other).and_then(|catalog| {
            let root = root.ok_or_else(|| io::Error::other("no folder for the models"))?;
            let records = Files {
                folder: folder.join("actions"),
                one: Mutex::new(()),
            };
            fs::create_dir_all(&records.folder)?;
            // The audio of a transcription that an agent left halfway.
            let _ = fs::remove_dir_all(folder.join("work"));
            records.tidy(true);
            Ok(Self {
                inner: Arc::new(Inner {
                    folder,
                    catalog,
                    store: Store::new(root),
                    records: Arc::new(records),
                    active: Mutex::default(),
                }),
                heavy: queue("speech")?,
                downloads: queue("model downloads")?,
            })
        });
        started
            .map_err(|e| super::serve::log(&format!("no speech: {e}")))
            .ok()
    }

    /// Cancels everything and waits a little for its programs to end: the agent stops.
    pub fn stop(&self) {
        for active in held(&self.inner.active).values() {
            active.cancel.cancel();
        }
        let until = Instant::now() + Duration::from_secs(3);
        while !held(&self.inner.active).is_empty() && Instant::now() < until {
            std::thread::sleep(Duration::from_millis(20));
        }
    }

    pub fn method(&self, method: &str, args: &Map<String, Value>) -> Result<Value, RpcError> {
        match method {
            "model_local_state" => {
                args_only(args, &[])?;
                Ok(self.inner.state())
            }
            "model_install" => self.model_install(args),
            "model_remove" => self.model_remove(args),
            "transcribe" => self.transcribe(args),
            "transcribe_result" => self.transcribe_result(args),
            "action_progress" => {
                args_only(args, &["progress_id"])?;
                let id = progress_id(args)?;
                let record = self.inner.records.read(id).map_err(internal)?;
                Ok(record.unwrap_or_else(|| nu9ve_progress::unknown(id)))
            }
            "action_cancel" => {
                args_only(args, &["progress_id"])?;
                let id = progress_id(args)?;
                let active = held(&self.inner.active);
                let found = active.get(id);
                if let Some(active) = found {
                    active.cancel.cancel();
                }
                Ok(json!({"cancelled": found.is_some()}))
            }
            _ => Err(RpcError::new("unknown_method", "No hay ese método.")),
        }
    }

    fn model(&self, id: Option<&str>) -> Result<Model, RpcError> {
        let catalog = &self.inner.catalog;
        match id {
            Some(id) => catalog.model(id),
            None => catalog.default_for(TASK),
        }
        .cloned()
        .ok_or_else(|| RpcError::new("model_unknown", "Ese modelo no está en el catálogo."))
    }

    /// Opens the action and leaves its work in a queue.
    fn begin(
        &self,
        queue: &Mutex<mpsc::Sender<Job>>,
        id: &str,
        start: &Start,
        model: &str,
        work: impl FnOnce(&Inner, &Cancel, &mut Progress<Files>) -> Result<String, Failure>
        + Send
        + 'static,
    ) -> Result<(), RpcError> {
        let cancel = Cancel::default();
        let running = || RpcError::new("action_running", "Esa acción ya está en curso.");
        {
            let mut active = held(&self.inner.active);
            if active.contains_key(id) {
                return Err(running());
            }
            active.insert(
                id.to_owned(),
                Active {
                    cancel: cancel.clone(),
                    model: model.to_owned(),
                    installs: start.action == INSTALL,
                },
            );
        }
        let inner = self.inner.clone();
        // It leaves the list on every way out, also if it breaks.
        let mut listed = Listed(inner.clone(), Some(id.to_owned()));
        self.inner.records.tidy(false);
        let _ = fs::remove_file(self.inner.records.at(id, "transcript"));
        let mut progress =
            Progress::open(self.inner.records.clone(), start, Some(false)).map_err(internal)?;
        let job = move || {
            let done = work(&inner, &cancel, &mut progress);
            let end = match &done {
                Ok(summary) => End::Complete {
                    summary,
                    warnings: vec![],
                    receipt: None,
                },
                Err(e) if e.code == "cancelled" => End::Cancelled {
                    summary: None,
                    resumable: true,
                },
                Err(e) => {
                    super::serve::log(&format!("speech: {e}"));
                    End::Failed {
                        code: e.code,
                        message: words(e),
                        resumable: e.code == "download_failed",
                        summary: None,
                    }
                }
            };
            // Ended and out of the list at once: who reads that it ended can ask for the same again.
            let mut active = held(&inner.active);
            if let Err(e) = progress.finish(&end) {
                super::serve::log(&format!("speech progress: {e}"));
            }
            if let Some(id) = listed.1.take() {
                active.remove(&id);
            }
        };
        held(queue)
            .send(Box::new(job))
            .map_err(|_| internal("the queue is gone"))
    }

    fn model_install(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        args_only(args, &["model", "progress_id"])?;
        let id = progress_id(args)?;
        let model = self.model(text(args, "model")?)?;
        let runner = self.inner.runner(&model)?;
        if runner.item.is_none() && self.inner.program(runner).is_none() {
            return Err(RpcError::new(
                "runner_missing",
                format!(
                    "Falta {}, que en este sistema se instala aparte.",
                    runner.title
                ),
            ));
        }
        // Two apps may ask for it at once: one download.
        if let Some((_, other)) = held(&self.inner.active)
            .iter()
            .map(|(id, a)| (a, id))
            .find(|(a, _)| a.installs && a.model == model.item.id)
        {
            return Ok(json!({"progress_id": other, "model": model.item.id}));
        }
        let total = self.inner.missing(&model).iter().map(|i| i.bytes()).sum();
        let start = Start {
            cancellable: true,
            overall_total: Some(total),
            label: Some(&model.title),
            ..Start::new(id, INSTALL, "preparing", "bytes")
        };
        let of = model.clone();
        self.begin(
            &self.downloads,
            id,
            &start,
            &model.item.id,
            move |inner, cancel, progress| inner.install(&of, cancel, progress),
        )?;
        Ok(json!({"progress_id": id, "model": model.item.id}))
    }

    fn model_remove(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        args_only(args, &["model"])?;
        let id = text(args, "model")?.ok_or_else(|| invalid("Falta model."))?;
        let model = self.model(Some(id))?;
        let active = held(&self.inner.active);
        if active.values().any(|a| a.model == id) {
            return Err(RpcError::new(
                "action_running",
                "Ese modelo se está usando o instalando.",
            ));
        }
        let failed = |e: Failure| RpcError::new(e.code, words(&e));
        let removed = self.inner.store.remove(&model.item).map_err(failed)?;
        self.inner
            .store
            .forget_partial(&model.item)
            .map_err(failed)?;
        Ok(json!({"removed": removed}))
    }

    fn transcribe(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        args_only(args, &["progress_id", "audio", "model", "language"])?;
        let id = progress_id(args)?;
        let audio = PathBuf::from(text(args, "audio")?.ok_or_else(|| invalid("Falta audio."))?);
        if !audio.is_absolute() {
            return Err(invalid("audio es una ruta absoluta."));
        }
        let language = text(args, "language")?.map(str::to_owned);
        if language.as_deref().is_some_and(|l| !is_language(l)) {
            return Err(invalid("language es un idioma, como es o es-MX."));
        }
        let model = self.model(text(args, "model")?)?;
        if model.task != TASK {
            return Err(invalid("Ese modelo no transcribe."));
        }
        if !audio.is_file() {
            return Err(RpcError::new("no_audio", "No se encontró la grabación."));
        }
        if self.inner.ready(&model).is_none() {
            return Err(RpcError::new(
                "model_missing",
                format!("{} no está instalado.", model.title),
            ));
        }
        let (name, title) = (model.item.id.clone(), model.title.clone());
        let start = Start {
            cancellable: true,
            label: Some(&title),
            ..Start::new(id, TRANSCRIBE, "preparing", "work")
        };
        let asked = Asked {
            progress_id: id.to_owned(),
            audio,
            model,
            language,
        };
        self.begin(
            &self.heavy,
            id,
            &start,
            &name,
            move |inner, cancel, progress| inner.transcribe(&asked, cancel, progress),
        )?;
        Ok(json!({"progress_id": id, "model": name}))
    }

    /// Where it is, not the text: hours of talk do not fit in one message.
    fn transcribe_result(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        args_only(args, &["progress_id"])?;
        let id = progress_id(args)?;
        let path = self.inner.records.at(id, "transcript");
        let record = self.inner.records.read(id).map_err(internal)?;
        if record
            .as_ref()
            .is_none_or(|r| r["state"] != "complete" || r["action"] != TRANSCRIBE)
        {
            return Err(RpcError::new(
                "not_found",
                "Esa acción no tiene una transcripción terminada.",
            ));
        }
        let bytes = fs::read(&path).map_err(internal)?;
        Ok(json!({"path": path, "bytes": bytes.len(), "sha256": nu9ve_json::sha256_hex(&bytes)}))
    }
}

const INSTALL: &str = "model_install";
const TRANSCRIBE: &str = "transcribe";

/// The place of an action in the list, given back on every way out.
struct Listed(Arc<Inner>, Option<String>);

impl Drop for Listed {
    fn drop(&mut self) {
        if let Some(id) = self.1.take() {
            held(&self.0.active).remove(&id);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn languages() {
        assert!(
            ["es", "es-MX", "zh-Hant-TW", "yue"]
                .iter()
                .all(|l| is_language(l))
        );
        assert!(
            !["", "ES", "español", "es-", "-", "es_MX"]
                .iter()
                .any(|l| is_language(l))
        );
        assert!(nu9ve_progress::valid_action(INSTALL) && nu9ve_progress::valid_action(TRANSCRIBE));
    }
}
