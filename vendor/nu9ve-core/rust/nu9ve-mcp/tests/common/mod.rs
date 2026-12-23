//! A fake engine for the agent tests: it serves `data_catalog` and, if given exports, `data_export`
//! (nu9ve-export-v1), and is registered in a QA engines folder. It names no app: the tests pass one.
#![allow(dead_code)]

use nu9ve_engine::{EngineInfo, Reply, Request, RpcError};
use nu9ve_ipc::{EngineRef, Record, Registration, Transport};
use serde_json::{Map, Value};
use std::path::Path;
use std::sync::{Arc, Mutex};

/// What `data_export` answers, by dataset id, and the ids it was asked for. The test changes it while
/// the engine serves.
#[derive(Clone, Default)]
pub struct Exports {
    pub replies: Arc<Mutex<Map<String, Value>>>,
    pub asked: Arc<Mutex<Vec<String>>>,
}

impl Exports {
    pub fn set(&self, id: &str, reply: Value) {
        self.replies.lock().unwrap().insert(id.to_owned(), reply);
    }

    pub fn asked(&self) -> Vec<String> {
        self.asked.lock().unwrap().clone()
    }
}

/// Serves `dispatch` for the life of the test process on this system's transport: a private socket in
/// `sockets`, or a named pipe.
pub fn serve_fake(
    sockets: &Path,
    app: &str,
    capabilities: &'static [&'static str],
    native: &'static [&'static str],
    dispatch: impl Fn(Request<'_>) -> Result<Reply, RpcError> + Send + Sync + 'static,
) -> Transport {
    let info = move || EngineInfo {
        protocol: "test/1",
        version: "0.1.0",
        capabilities,
        ported: &[],
        native,
        extra: Map::new(),
    };
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::create_dir_all(sockets).unwrap();
        std::fs::set_permissions(sockets, std::fs::Permissions::from_mode(0o700)).unwrap();
        let path = sockets.join(format!("{app}.sock"));
        let listener = std::os::unix::net::UnixListener::bind(&path).unwrap();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).unwrap();
        std::thread::spawn(move || {
            for stream in listener.incoming() {
                let Ok(stream) = stream else { return };
                let reader = std::io::BufReader::new(stream.try_clone().unwrap());
                let _ = nu9ve_engine::serve_frames(reader, &stream, info(), &dispatch);
            }
        });
        Transport::Unix { path }
    }
    #[cfg(windows)]
    {
        let _ = sockets;
        let server = nu9ve_ipc::pipe::Server::start(app, move |frame: &[u8]| {
            nu9ve_engine::respond(frame, info(), &dispatch)
        })
        .unwrap();
        let name = server.name().to_owned();
        std::mem::forget(server);
        Transport::Pipe { name }
    }
}

/// Registers in `dir` an engine for `app` that serves `catalog` and, with `exports`, `data_export`.
pub fn fake_engine(
    dir: &Path,
    sockets: &Path,
    app: &str,
    catalog: Value,
    exports: Option<Exports>,
) -> Registration {
    let capabilities: &'static [&'static str] = if exports.is_some() {
        &["data_catalog_v1", "data_export_v1"]
    } else {
        &["data_catalog_v1"]
    };
    let native = &["data_catalog", "data_export"];
    let transport = serve_fake(sockets, app, capabilities, native, move |r| {
        match (r.method, &exports) {
            ("data_catalog", _) => Ok(Reply::Data(catalog.clone())),
            ("data_export", Some(exports)) => {
                let id = r
                    .params
                    .get("dataset")
                    .and_then(Value::as_str)
                    .unwrap_or_default()
                    .to_owned();
                exports.asked.lock().unwrap().push(id.clone());
                let reply = exports.replies.lock().unwrap().get(&id).cloned();
                Ok(Reply::Data(reply.unwrap_or_else(|| {
                    serde_json::json!({"contract": "nu9ve-export/1", "dataset": id, "status": "not_found"})
                })))
            }
            _ => Err(RpcError::new("unknown_method", "No such method.")),
        }
    });
    let record = Record::for_current_process(
        app,
        "1.0.0",
        transport,
        EngineRef {
            contract: "nu9ve-engine/1".into(),
            protocol: "test/1".into(),
            engine: "rust".into(),
            version: "0.1.0".into(),
        },
        capabilities.iter().map(|c| (*c).to_owned()).collect(),
    )
    .unwrap();
    Registration::register(dir, &record).unwrap()
}

/// A `ready` reply of nu9ve-export-v1 §2 for a file the test wrote.
pub fn ready(id: &str, path: &Path, media_type: &str) -> Value {
    let bytes = std::fs::read(path).unwrap();
    serde_json::json!({"contract": "nu9ve-export/1", "dataset": id, "status": "ready", "path": path,
        "bytes": bytes.len(), "media_type": media_type, "sha256": nu9ve_json::sha256_hex(&bytes)})
}
