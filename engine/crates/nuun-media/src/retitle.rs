//! Coordinate completed-session project metadata. The Stalker producer alone writes its manifest.

use crate::catalog::{Catalog, OperationLock, WritableCatalog, sql, writer_lock};
use crate::clipper_release::Guard;
use crate::integrations::{Integrations, STALKER_CAPABILITY};
use crate::volumes::{Backend, truthy};
use nu9ve_json::{Error, Result, digest, hex, require};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::os::fd::AsRawFd;
use std::path::{Component, Path};
use std::time::Duration;

pub(crate) fn text<'a>(value: &'a Value, key: &str) -> &'a str {
    value[key].as_str().unwrap_or_default()
}

pub(crate) fn uuid(value: &Value) -> Result<String> {
    value
        .as_str()
        .and_then(crate::captures::python_uuid)
        .ok_or_else(|| Error::new("internal_error", "badly formed hexadecimal UUID string"))
}

pub(crate) fn is_sha(value: &Value) -> bool {
    value.as_str().is_some_and(|sha| {
        sha.len() == 64
            && sha
                .bytes()
                .all(|c| c.is_ascii_digit() || (b'a'..=b'f').contains(&c))
    })
}

pub(crate) fn validate_project(project: &Value) -> Result<()> {
    require(
        project.as_object().is_some_and(|v| v.len() == 3)
            && project["version"].as_u64() == Some(1)
            && ["name", "country"]
                .iter()
                .all(|key| (1..=120).contains(&text(project, key).chars().count())),
        "invalid_request",
        "project must be {version:1,name,country}",
    )
}

pub(crate) fn manifest_at(path: &Path) -> Result<(Value, String)> {
    let raw = crate::tree::read_bytes(path, "manifest.json", 1024 * 1024)?.ok_or_else(|| {
        Error::new(
            "invalid_bundle",
            "Requires a completed supported Stalker session",
        )
    })?;
    let value: Value = serde_json::from_slice(&raw)
        .map_err(|error| Error::new("internal_error", error.to_string()))?;
    require(
        value["producer"] == "stalker"
            && matches!(value["schemaVersion"].as_u64(), Some(1..=3))
            && value["status"] == "completed",
        "invalid_bundle",
        "Requires a completed supported Stalker session",
    )?;
    Ok((value, hex(&Sha256::digest(&raw))))
}

pub(crate) fn unchanged_except_project(before: &Value, after: &Value) -> bool {
    match (before.as_object(), after.as_object()) {
        (Some(before), Some(after)) => before
            .iter()
            .filter(|(key, _)| *key != "project")
            .eq(after.iter().filter(|(key, _)| *key != "project")),
        _ => false,
    }
}

pub(crate) struct Coordinator {
    pub(crate) guard: Guard,
    writer: OperationLock,
    integrations: Integrations,
}

impl Coordinator {
    pub(crate) fn acquire(home: &Path, guard: Guard) -> Result<Self> {
        let writer = writer_lock(home)?;
        let integrations = Integrations::read(&Catalog::open(home)?)?;
        Ok(Self {
            guard,
            writer,
            integrations,
        })
    }

    pub(crate) fn producer(&self, action: &str, request: &Value) -> Result<Value> {
        let (editor, token) = self.guard.inherited();
        let writer = self.writer.fd();
        self.integrations.stalker_command(
            action,
            request,
            Duration::from_secs(60),
            token,
            &[editor.as_raw_fd(), writer.as_raw_fd()],
        )
    }

    pub(crate) fn check_capability(&self) -> Result<()> {
        let result = self.producer("capabilities", &json!({}))?;
        require(
            result["schema"] == "stalker-capabilities/1"
                && result["capabilities"]
                    .as_array()
                    .is_some_and(|caps| caps.iter().any(|cap| cap == STALKER_CAPABILITY)),
            "stalker_upgrade_required",
            format!(
                "Update/restart Stalker with {STALKER_CAPABILITY} (docs/contracts/stalker-retitle-v1.md); no manifest was changed"
            ),
        )
    }
}

fn blockers(catalog: &Catalog, coordinator: &Coordinator, sid: &str, path: &str) -> Result<()> {
    let db = catalog
        .db()
        .ok_or_else(|| Error::new("catalog_unavailable", "Catalog missing"))?;
    let exists = |query: &str| {
        db.query_row(query, [sid], |row| row.get::<_, bool>(0))
            .map_err(sql)
    };
    require(
        !exists("SELECT EXISTS(SELECT 1 FROM sessions WHERE lower(session_id)=?)")?,
        "retitle_archived",
        "A verified archived revision exists; keep the manifest immutable and use catalog tags",
    )?;
    require(
        !exists(
            "SELECT EXISTS(SELECT 1 FROM jobs, json_each(jobs.plan,'$.units') AS unit WHERE lower(json_extract(unit.value,'$.session_id'))=?)",
        )?,
        "retitle_plan_active",
        "An ingest job references the session; resolve it before retitling",
    )?;
    for plan in catalog.json_rows(
        "SELECT value FROM metadata WHERE key LIKE 'reviewed-plan:%'",
        [],
    )? {
        if !truthy(&plan["cancelled"])
            && plan["sessions"]
                .as_array()
                .is_some_and(|sessions| sessions.iter().any(|session| session == sid))
        {
            return Err(Error::new(
                "retitle_plan_active",
                format!(
                    "Cancel the reviewed plan before retitling: {}",
                    text(&plan, "id")
                ),
            ));
        }
    }
    require(
        !catalog
            .json_rows("SELECT value FROM metadata WHERE key LIKE 'release:%'", [])?
            .iter()
            .any(|plan| plan["state"] != "completed"),
        "retitle_plan_active",
        "Resolve all active release plans before retitling",
    )?;
    let inspection = coordinator.guard.inspect(&[(path.to_owned(), None)])?;
    let blockers: Vec<_> = inspection["blockers"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .collect();
    require(
        blockers.is_empty(),
        "retitle_dependencies",
        blockers.join("; "),
    )?;
    for project in inspection["dependencies"]["projects"]
        .as_array()
        .into_iter()
        .flatten()
    {
        for asset in project["assets"].as_array().into_iter().flatten() {
            let paths = std::iter::once(&asset["path"])
                .chain(asset["items"].as_array().into_iter().flatten());
            require(
                !paths
                    .filter_map(Value::as_str)
                    .any(|value| crate::clipper::overlaps(path, value)),
                "retitle_dependencies",
                "Clipper references this session; a new revision requires explicit consumer adoption",
            )?;
        }
    }
    Ok(())
}

pub(crate) fn matching_result(result: &Value, request: &Value) -> bool {
    result["schema"] == "stalker-retitle-result/1"
        && result["operation_id"] == request["operation_id"]
        && result["session_id"] == request["session_id"]
}

pub(crate) fn safe_target(target: &str, source: &Path) -> bool {
    let path = Path::new(target);
    !target.contains('\0')
        && path.is_absolute()
        && !path.components().any(|c| c == Component::ParentDir)
        && path.parent() == source.parent()
        && path.extension().is_some_and(|ext| ext == "stalker")
        && !path.ancestors().any(Path::is_symlink)
}

pub fn retitle(home: &Path, backend: &dyn Backend, params: &Value) -> Result<Value> {
    retitle_with(home, backend, params, || Guard::acquire(home))
}

fn retitle_with(
    home: &Path,
    backend: &dyn Backend,
    params: &Value,
    acquire: impl FnOnce() -> Result<Guard>,
) -> Result<Value> {
    let operation = uuid(&params["operation_id"])?;
    let sid = uuid(&params["session_id"])?;
    let project = &params["project"];
    validate_project(project)?;
    let path = text(params, "path");
    let source = Path::new(path);
    require(
        source.is_absolute()
            && !source.ancestors().any(Path::is_symlink)
            && !path.contains('\0')
            && !source.components().any(|c| c == Component::ParentDir),
        "unsafe_path",
        "Absolute session path required",
    )?;
    let expected = &params["expected_manifest_sha256"];
    require(
        is_sha(expected),
        "invalid_request",
        "Expected raw manifest SHA-256 required",
    )?;
    let home =
        std::path::absolute(home).map_err(|e| Error::new("internal_error", e.to_string()))?;
    let request = json!({"schema": STALKER_CAPABILITY, "operation_id": operation, "path": path,
        "session_id": sid, "expected_manifest_sha256": expected, "project": project, "catalog_id": home});
    // Validate the parent so a renamed session can recover and the sandbox cannot access unrelated sessions.
    let parent = source
        .parent()
        .ok_or_else(|| Error::new("unsafe_path", "Absolute session path required"))?;
    backend.describe(parent, false)?;
    let coordinator = Coordinator::acquire(&home, acquire()?)?;
    let writer = WritableCatalog::open(&home)?;
    let catalog = Catalog::open(&home)?;
    let key = format!("retitle:{operation}");
    let mut prior = writer.get(&key)?;
    if let Some(prior) = &prior {
        require(
            prior["request"] == request,
            "operation_conflict",
            "operation_id reused with different payload",
        )?;
        if prior["state"] == "applied" {
            return Ok(prior.clone());
        }
    }
    require(
        !catalog
            .json_rows("SELECT value FROM metadata WHERE key LIKE 'retitle:%'", [])?
            .iter()
            .any(|op| {
                op["request"]["session_id"] == sid
                    && op["request"]["operation_id"] != operation
                    && op["state"] != "applied"
            }),
        "retitle_pending",
        "Recover the existing operation first",
    )?;
    coordinator.check_capability()?;
    let check = |path| blockers(&catalog, &coordinator, &sid, path);
    if prior.is_none() {
        check(path)?;
        let (manifest, sha) = manifest_at(source)?;
        require(
            uuid(&manifest["sessionID"])? == sid && *expected == sha,
            "revision_mismatch",
            "Stalker session changed; review metadata again",
        )?;
        let pending = json!({"schema": "nuun-retitle-operation/1", "request": request, "previous_manifest": manifest,
            "state": "pending", "updated_at": nu9ve_time::now_utc()});
        writer.set(&key, &pending)?;
        prior = Some(pending);
    }
    let mut prior = prior.unwrap();
    let mut result = coordinator.producer("status", &request)?;
    require(
        matching_result(&result, &request),
        "stalker_invalid",
        "Invalid producer status; operation remains pending",
    )?;
    match text(&result, "status") {
        "pending" => {
            let target = text(&result, "path");
            require(
                safe_target(target, source)
                    && result["project"] == *project
                    && result["previous_manifest_sha256"] == *expected
                    && is_sha(&result["manifest_sha256"]),
                "stalker_invalid",
                "Invalid pending journal result; operation remains pending",
            )?;
            check(path)?;
            if target != path {
                check(target)?;
            }
            let recovered = coordinator.producer("apply", &request)?;
            require(
                recovered["path"] == target
                    && recovered["manifest_sha256"] == result["manifest_sha256"],
                "stalker_invalid",
                "Recovery result differs from the pending journal; operation remains pending",
            )?;
            result = recovered;
        }
        "not_found" => {
            check(path)?;
            let (manifest, sha) = manifest_at(source)?;
            require(
                *expected == sha && uuid(&manifest["sessionID"])? == sid,
                "revision_mismatch",
                "Manifest changed while recovering retitle",
            )?;
            result = coordinator.producer("apply", &request)?;
        }
        "applied" => {}
        _ => {
            return Err(Error::new(
                "retitle_recovery_required",
                "Producer operation is unresolved; retain session and recover in Stalker",
            ));
        }
    }
    let target = text(&result, "path");
    require(
        matching_result(&result, &request)
            && result["status"] == "applied"
            && result["previous_manifest_sha256"] == *expected
            && result["project"] == *project
            && safe_target(target, source),
        "stalker_invalid",
        "Stalker did not publish a matching result; operation remains pending",
    )?;
    let (manifest, sha) = manifest_at(Path::new(target))?;
    require(
        result["manifest_sha256"] == sha
            && uuid(&manifest["sessionID"])? == sid
            && manifest["project"] == *project
            && unchanged_except_project(&prior["previous_manifest"], &manifest),
        "revision_mismatch",
        "Published manifest does not match the producer result",
    )?;
    let mut invalidation = result.clone();
    invalidation["manifest_digest"] = json!(digest(&manifest));
    prior["state"] = json!("applied");
    prior["result"] = result;
    prior["updated_at"] = json!(nu9ve_time::now_utc());
    let tx = writer.db().unchecked_transaction().map_err(sql)?;
    writer.set(&format!("retitle-result:{sid}"), &invalidation)?;
    writer.set(&key, &prior)?;
    tx.commit().map_err(sql)?;
    Ok(prior)
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::volumes::test_backend::{Setup, setup};
    use std::os::unix::fs::PermissionsExt;
    use std::path::PathBuf;

    pub(crate) fn producer_fixture(s: &Setup) {
        let root = s.archive.parent().unwrap();
        let fixture = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../../tests/fixtures/contracts/stalker-producer.py")
            .canonicalize()
            .unwrap();
        let producer = s.home.join("stalker");
        std::fs::write(
            &producer,
            format!(
                r#"#!/bin/sh
export STALKER_RETITLE_FIXTURE_ROOT='{}'
exec python3 '{}' "$@"
"#,
                root.display(),
                fixture.display()
            ),
        )
        .unwrap();
        let clipper = s.home.join("clipper");
        std::fs::write(&clipper, r#"#!/bin/sh
echo '{"schema":"clipper-library-deps/1","capabilities":["media-release-lock/1"],"offline_projects":[],"projects":[]}'
"#).unwrap();
        let writer = WritableCatalog::open(&s.home).unwrap();
        for (key, path) in [
            ("stalker-executable", producer),
            ("clipper-executable", clipper),
        ] {
            std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o700)).unwrap();
            writer.set(key, &json!(path)).unwrap();
        }
    }

    pub(crate) fn capture(s: &Setup) -> (PathBuf, Value, String) {
        let root = s.card.join("fixture.stalker");
        std::fs::create_dir(&root).unwrap();
        let fixture = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../../tests/fixtures/contracts/stalker-v3.json");
        std::fs::copy(fixture, root.join("manifest.json")).unwrap();
        std::fs::write(root.join("screen.mov"), b"fixture video").unwrap();
        let (manifest, sha) = manifest_at(&root).unwrap();
        (root, manifest, sha)
    }

    fn run(s: &Setup, params: &Value) -> Result<Value> {
        retitle_with(&s.home, &s.backend, params, || {
            Guard::acquire_at(&s.home, s.home.join("clipper-home"))
        })
    }

    #[test]
    fn producer_keeps_both_locks_after_the_coordinator_is_killed() {
        use std::process::{Command, Stdio};
        use std::time::Instant;
        const CHILD: &str = "NUUN_RETITLE_TEST_STATE";
        if let Some(home) = std::env::var_os(CHILD) {
            let home = PathBuf::from(home);
            let coordinator = Coordinator::acquire(
                &home,
                Guard::acquire_at(&home, home.join("clipper-home")).unwrap(),
            )
            .unwrap();
            let request: Value =
                serde_json::from_slice(&std::fs::read(home.join("request.json")).unwrap()).unwrap();
            coordinator.producer("apply", &request).unwrap();
            return;
        }
        let s = setup();
        producer_fixture(&s);
        let (path, manifest, sha) = capture(&s);
        let id = "9e20748f-b1da-419f-9a54-b46f506eb59d";
        let request = json!({"schema":STALKER_CAPABILITY,"operation_id":id,"path":path,
            "session_id":uuid(&manifest["sessionID"]).unwrap(),"expected_manifest_sha256":sha,
            "catalog_id":s.home,"project":{"version":1,"name":"nuevo","country":"mx"}});
        std::fs::write(s.home.join("request.json"), nu9ve_json::canonical(&request)).unwrap();
        let mut child = Command::new(std::env::current_exe().unwrap())
            .args([
                "--exact",
                "retitle::tests::producer_keeps_both_locks_after_the_coordinator_is_killed",
            ])
            .env(CHILD, &s.home)
            .env("STALKER_RETITLE_FIXTURE_PAUSE", "1")
            .stdout(Stdio::null())
            .spawn()
            .unwrap();
        let root = s.archive.parent().unwrap();
        let wait_for = |path: &Path| {
            let start = Instant::now();
            while !path.exists() && start.elapsed() < Duration::from_secs(5) {
                std::thread::sleep(Duration::from_millis(10));
            }
            path.exists()
        };
        let started = wait_for(&root.join("producer-entered"));
        let _ = child.kill();
        child.wait().unwrap();
        let writer_busy = writer_lock(&s.home).err().map(|error| error.code);
        let editor_busy = Guard::acquire_at(&s.home, s.home.join("clipper-home"))
            .err()
            .map(|error| error.code);
        std::fs::write(root.join("producer-resume"), b"").unwrap();
        assert!(started, "Stalker did not reach the fixture checkpoint");
        assert_eq!(writer_busy.as_deref(), Some("job_busy"));
        assert_eq!(editor_busy.as_deref(), Some("clipper_busy"));
        assert!(wait_for(&root.join(format!("{id}.result.json"))));
        let start = Instant::now();
        loop {
            if let Ok(_writer) = writer_lock(&s.home) {
                let _editor = Guard::acquire_at(&s.home, s.home.join("clipper-home")).unwrap();
                break;
            }
            assert!(start.elapsed() < Duration::from_secs(5));
            std::thread::sleep(Duration::from_millis(10));
        }
    }

    #[test]
    fn retitle_checks_plans_and_invalidates_old_ingest_metadata_after_producer_ack() {
        let s = setup();
        producer_fixture(&s);
        let (root, manifest, sha) = capture(&s);
        let sid = uuid(&manifest["sessionID"]).unwrap();
        let request = json!({"operation_id":"f1cb402a-5855-4f29-83ba-937a3d9ec088",
            "path":root,"session_id":sid,"expected_manifest_sha256":sha,
            "project":{"version":1,"name":"nuevo","country":"mx"}});
        let writer = WritableCatalog::open(&s.home).unwrap();
        writer
            .set(
                "reviewed-plan:fixture",
                &json!({"id":"fixture","sessions":[sid],"cancelled":false}),
            )
            .unwrap();
        assert_eq!(run(&s, &request).unwrap_err().code, "retitle_plan_active");
        assert_eq!(manifest_at(&root).unwrap().1, sha);
        crate::settings::cancel_plan(&s.home, &json!({"plan_id":"fixture"})).unwrap();

        let result = run(&s, &request).unwrap();
        assert_eq!(result["state"], "applied");
        assert_eq!(result, run(&s, &request).unwrap());
        assert_eq!(
            std::fs::read(root.join("screen.mov")).unwrap(),
            b"fixture video"
        );
        let (after, _) = manifest_at(&root).unwrap();
        assert!(unchanged_except_project(&manifest, &after));
        assert_eq!(after["project"], request["project"]);
        let catalog = Catalog::open(&s.home).unwrap();
        assert_eq!(
            catalog
                .get(&format!("retitle-result:{sid}"))
                .unwrap()
                .unwrap()["manifest_digest"],
            digest(&after)
        );
        let old = json!({"units":[{"session_id":sid,"capture_manifest_digest":digest(&manifest)}]});
        assert_eq!(
            crate::planner::check_retitle(&catalog, &old)
                .unwrap_err()
                .code,
            "plan_changed"
        );

        let mut different = request.clone();
        different["project"]["name"] = json!("otro");
        assert_eq!(run(&s, &different).unwrap_err().code, "operation_conflict");
        // Simulate losing the coordinator after Stalker persisted its ACK.
        let mut pending = result.clone();
        pending["state"] = json!("pending");
        pending.as_object_mut().unwrap().remove("result");
        writer
            .set(
                &format!("retitle:{}", request["operation_id"].as_str().unwrap()),
                &pending,
            )
            .unwrap();
        let mut concurrent = request.clone();
        concurrent["operation_id"] = json!("cb2124ca-a839-4c55-b58c-d6600d81fa60");
        assert_eq!(run(&s, &concurrent).unwrap_err().code, "retitle_pending");
        assert_eq!(run(&s, &request).unwrap()["result"], result["result"]);
    }

    const PRELUDE: &str = r#"
import hashlib, json, os, subprocess, sys
from pathlib import Path
action = sys.argv[2]
request = json.load(sys.stdin)
with open(Path(STATE) / 'stalker.log', 'a') as log:
    log.write(action + '\n')
def fixture():
    fds = [int(fd) for fd in os.environ.get('NUUN_RETITLE_LOCK_FDS', '').split(',') if fd]
    out = subprocess.run([sys.executable, FIXTURE, 'nuun-retitle', action, '--json'],
                         input=json.dumps(request).encode(), capture_output=True, pass_fds=fds, check=True)
    return json.loads(out.stdout)
def rewrite(path, **changes):
    manifest_path = Path(path) / 'manifest.json'
    value = json.loads(manifest_path.read_bytes())
    value.update(changes)
    raw = json.dumps(value, sort_keys=True, separators=(',', ':')).encode()
    manifest_path.write_bytes(raw)
    return hashlib.sha256(raw).hexdigest()
"#;

    /// Replace the fake Stalker with a Python `body` that logs each action and may delegate to the shared fixture.
    fn scripted_producer(s: &Setup, body: &str) {
        let fixture = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../../tests/fixtures/contracts/stalker-producer.py")
            .canonicalize()
            .unwrap();
        let script = s.home.join("stalker.py");
        let header = format!(
            "STATE = '{}'\nFIXTURE = '{}'\n",
            s.home.display(),
            fixture.display()
        );
        std::fs::write(&script, format!("{header}{PRELUDE}{body}\n")).unwrap();
        std::fs::write(
            s.home.join("stalker"),
            format!(
                "#!/bin/sh\nexport STALKER_RETITLE_FIXTURE_ROOT='{}'\nexec python3 '{}' \"$@\"\n",
                s.archive.parent().unwrap().display(),
                script.display()
            ),
        )
        .unwrap();
    }

    /// Replace the fake Clipper's dependency report.
    fn clipper_deps(s: &Setup, deps: &Value) {
        std::fs::write(
            s.home.join("clipper"),
            format!("#!/bin/sh\ncat <<'EOF'\n{deps}\nEOF\n"),
        )
        .unwrap();
    }

    fn empty_deps() -> Value {
        json!({"schema":"clipper-library-deps/1","capabilities":["media-release-lock/1"],
            "offline_projects":[],"projects":[]})
    }

    fn deps_with(path: &Path, queued: &[&str]) -> Value {
        let mut deps = empty_deps();
        deps["projects"] = json!([{"clipper_root":"/fixture/clipper-project","relinks":[],
            "assets":[{"asset_id":"fixture-asset","path":path,"in_use":false,
                "queued_exports":queued,"items":[]}]}]);
        deps
    }

    /// Producer actions logged since the last call, then cleared.
    fn actions(s: &Setup) -> Vec<String> {
        let log = s.home.join("stalker.log");
        let text = std::fs::read_to_string(&log).unwrap_or_default();
        let _ = std::fs::remove_file(&log);
        text.lines().map(str::to_owned).collect()
    }

    fn operation(s: &Setup, id: &Value) -> Option<Value> {
        Catalog::open(&s.home)
            .unwrap()
            .get(&format!("retitle:{}", id.as_str().unwrap()))
            .unwrap()
    }

    fn request_for(root: &Path, manifest: &Value, sha: &str, id: &str) -> Value {
        json!({"operation_id":id,"path":root,"session_id":uuid(&manifest["sessionID"]).unwrap(),
            "expected_manifest_sha256":sha,"project":{"version":1,"name":"nuevo","country":"mx"}})
    }

    fn assert_untouched(root: &Path, sha: &str) {
        assert_eq!(manifest_at(root).unwrap().1, sha);
        assert_eq!(
            std::fs::read(root.join("screen.mov")).unwrap(),
            b"fixture video"
        );
    }

    #[test]
    fn old_producer_without_the_capability_never_changes_the_manifest() {
        let s = setup();
        producer_fixture(&s);
        let (root, manifest, sha) = capture(&s);
        let request = request_for(
            &root,
            &manifest,
            &sha,
            "2f1d7c3e-4a5b-4c6d-8e9f-0a1b2c3d4e5f",
        );
        for body in [
            r#"print(json.dumps({'schema':'stalker-capabilities/1','capabilities':[]}))"#,
            "sys.exit(2)",
        ] {
            scripted_producer(&s, body);
            let error = run(&s, &request).unwrap_err();
            assert_eq!(error.code, "stalker_upgrade_required");
            assert_eq!(actions(&s), ["capabilities"]);
            assert_untouched(&root, &sha);
            assert!(operation(&s, &request["operation_id"]).is_none());
        }
    }

    fn archive_only_plan(s: &Setup) -> Value {
        crate::planner::build_plan(
            &s.home,
            &s.backend,
            &json!({"source":s.card,"archive":"MEDIA","work":"EDICION","project":"retitle",
                "archive_only":true,"confirm_archive_only":true,"work_decision":"pending","cleanup":false}),
        )
        .unwrap()
    }

    #[test]
    fn archived_session_and_clipper_references_block_before_any_intent() {
        let s = setup();
        producer_fixture(&s);
        let (root, manifest, sha) = capture(&s);
        let request = request_for(
            &root,
            &manifest,
            &sha,
            "3a2b1c0d-9e8f-4a7b-8c6d-5e4f3a2b1c0d",
        );
        clipper_deps(&s, &deps_with(&root, &[]));
        let error = run(&s, &request).unwrap_err();
        assert_eq!(error.code, "retitle_dependencies");
        assert!(error.message.contains("Clipper references"), "{error:?}");
        assert!(!actions(&s).iter().any(|a| a == "apply"));
        assert!(operation(&s, &request["operation_id"]).is_none());
        assert_untouched(&root, &sha);

        clipper_deps(&s, &empty_deps());
        let plan = archive_only_plan(&s);
        crate::transfer::apply(
            &s.home,
            &s.backend,
            &plan,
            plan["digest"].as_str().unwrap(),
            &|_, _| Ok(()),
        )
        .unwrap();
        let error = run(&s, &request).unwrap_err();
        assert_eq!(error.code, "retitle_archived");
        assert!(!actions(&s).iter().any(|a| a == "apply"));
        assert!(operation(&s, &request["operation_id"]).is_none());
        assert_untouched(&root, &sha);
    }

    #[test]
    fn unknown_clipper_dependencies_or_queues_fail_before_mutation() {
        let s = setup();
        producer_fixture(&s);
        scripted_producer(&s, "print(json.dumps(fixture()))");
        let (root, manifest, sha) = capture(&s);
        let request = request_for(
            &root,
            &manifest,
            &sha,
            "4b3c2d1e-0f9a-4b8c-9d7e-6f5a4b3c2d1e",
        );
        let mut offline = empty_deps();
        offline["offline_projects"] = json!([{"clipper_root":"/fixture/offline"}]);
        let registry = s.home.join("clipper-home/Downloads/clipper-projects");
        for (deps, reason, unknown_registry) in [
            (offline, crate::clipper::OFFLINE_PROJECTS, false),
            (deps_with(&root, &["job-1"]), "Exportación en cola", false),
            (empty_deps(), "Registro Clipper desconocido", true),
        ] {
            if unknown_registry {
                std::fs::create_dir_all(&registry).unwrap();
                std::fs::write(registry.join(".linked-projects.json"), br#"{"schema":"x"}"#)
                    .unwrap();
            }
            clipper_deps(&s, &deps);
            let error = run(&s, &request).unwrap_err();
            assert_eq!(error.code, "retitle_dependencies");
            assert!(error.message.contains(reason), "{error:?}");
            assert_eq!(actions(&s), ["capabilities"]);
            assert!(operation(&s, &request["operation_id"]).is_none());
            assert_untouched(&root, &sha);
        }
    }

    #[test]
    fn an_ack_that_does_not_match_stays_pending_and_blocks_plans() {
        let s = setup();
        producer_fixture(&s);
        let (root, manifest, sha) = capture(&s);
        let sid = uuid(&manifest["sessionID"]).unwrap();
        let plan =
            json!({"units":[{"session_id":sid,"capture_manifest_digest":digest(&manifest)}]});
        // The producer also changes metadata outside `project`.
        scripted_producer(
            &s,
            r#"result = fixture()
if action == 'apply':
    result['manifest_sha256'] = rewrite(request['path'], createdAt='2020-01-01T00:00:00Z')
print(json.dumps(result))"#,
        );
        let request = request_for(
            &root,
            &manifest,
            &sha,
            "5c4d3e2f-1a0b-4c9d-8e7f-6a5b4c3d2e1f",
        );
        for _ in 0..2 {
            let error = run(&s, &request).unwrap_err();
            assert_eq!(error.code, "revision_mismatch");
            assert_eq!(
                operation(&s, &request["operation_id"]).unwrap()["state"],
                "pending"
            );
            let catalog = Catalog::open(&s.home).unwrap();
            assert_eq!(
                crate::planner::check_retitle(&catalog, &plan)
                    .unwrap_err()
                    .code,
                "retitle_pending"
            );
        }
        assert_eq!(
            std::fs::read(root.join("screen.mov")).unwrap(),
            b"fixture video"
        );

        // An ACK for another operation is refused; the same operation_id then reconciles without a second apply.
        let s = setup();
        producer_fixture(&s);
        let (root, manifest, sha) = capture(&s);
        scripted_producer(
            &s,
            r#"result = fixture()
if action == 'apply':
    result['operation_id'] = '00000000-0000-4000-8000-000000000000'
print(json.dumps(result))"#,
        );
        let request = request_for(
            &root,
            &manifest,
            &sha,
            "6d5e4f3a-2b1c-4d0e-9f8a-7b6c5d4e3f2a",
        );
        assert_eq!(run(&s, &request).unwrap_err().code, "stalker_invalid");
        assert_eq!(actions(&s), ["capabilities", "status", "apply"]);
        assert_eq!(
            operation(&s, &request["operation_id"]).unwrap()["state"],
            "pending"
        );
        scripted_producer(&s, "print(json.dumps(fixture()))");
        assert_eq!(run(&s, &request).unwrap()["state"], "applied");
        assert_eq!(actions(&s), ["capabilities", "status"]);
        let (after, _) = manifest_at(&root).unwrap();
        assert!(unchanged_except_project(&manifest, &after));
    }

    #[test]
    fn a_cancelled_plan_never_applies_after_retitle() {
        let s = setup();
        producer_fixture(&s);
        let (root, manifest, sha) = capture(&s);
        let old = archive_only_plan(&s);
        crate::settings::cancel_plan(&s.home, &json!({"plan_id":old["id"]})).unwrap();
        let request = request_for(
            &root,
            &manifest,
            &sha,
            "7e6f5a4b-3c2d-4e1f-8a9b-8c7d6e5f4a3b",
        );
        assert_eq!(run(&s, &request).unwrap()["state"], "applied");
        let error = crate::transfer::apply(
            &s.home,
            &s.backend,
            &old,
            old["digest"].as_str().unwrap(),
            &|_, _| Ok(()),
        )
        .unwrap_err();
        assert_eq!(error.code, "plan_changed");
        let catalog = Catalog::open(&s.home).unwrap();
        let jobs: i64 = catalog
            .db()
            .unwrap()
            .query_row("SELECT count(*) FROM jobs", [], |r| r.get(0))
            .unwrap();
        assert_eq!(jobs, 0);
        assert_eq!(
            std::fs::read(root.join("screen.mov")).unwrap(),
            b"fixture video"
        );
    }

    #[test]
    fn a_dead_owners_writer_lock_is_released_by_the_kernel() {
        use std::process::{Command, Stdio};
        use std::time::Instant;
        const CHILD: &str = "NUUN_RETITLE_TEST_LOCK_OWNER";
        if let Some(home) = std::env::var_os(CHILD) {
            let home = PathBuf::from(home);
            let _lock = writer_lock(&home).unwrap();
            std::fs::write(home.join("locked"), b"").unwrap();
            std::thread::sleep(Duration::from_secs(30));
            return;
        }
        let s = setup();
        producer_fixture(&s);
        let (root, manifest, sha) = capture(&s);
        let mut child = Command::new(std::env::current_exe().unwrap())
            .args([
                "--exact",
                "retitle::tests::a_dead_owners_writer_lock_is_released_by_the_kernel",
            ])
            .env(CHILD, &s.home)
            .stdout(Stdio::null())
            .spawn()
            .unwrap();
        let start = Instant::now();
        while !s.home.join("locked").exists() && start.elapsed() < Duration::from_secs(10) {
            std::thread::sleep(Duration::from_millis(10));
        }
        let busy = writer_lock(&s.home).err().map(|e| e.code);
        let request = request_for(
            &root,
            &manifest,
            &sha,
            "8f7a6b5c-4d3e-4f2a-9b0c-9d8e7f6a5b4c",
        );
        let blocked = run(&s, &request).err().map(|e| e.code);
        let _ = child.kill();
        child.wait().unwrap();
        assert_eq!(busy.as_deref(), Some("job_busy"));
        assert_eq!(blocked.as_deref(), Some("job_busy"));
        assert_untouched(&root, &sha);
        drop(writer_lock(&s.home).unwrap());
        assert_eq!(run(&s, &request).unwrap()["state"], "applied");
    }

    #[test]
    fn legacy_stalker_schemas_are_accepted_and_an_unknown_major_is_refused() {
        let s = setup();
        producer_fixture(&s);
        let (root, manifest, _) = capture(&s);
        let path = root.join("manifest.json");
        for version in 1..=3 {
            let mut value = manifest.clone();
            value["schemaVersion"] = json!(version);
            let map = value.as_object_mut().unwrap();
            map.remove("epochWallClock");
            map.remove("captureTimeZone");
            std::fs::write(&path, nu9ve_json::canonical(&value)).unwrap();
            assert_eq!(manifest_at(&root).unwrap().0["schemaVersion"], version);
        }
        let mut value = manifest.clone();
        value["schemaVersion"] = json!(4);
        let raw = nu9ve_json::canonical(&value);
        std::fs::write(&path, &raw).unwrap();
        assert_eq!(manifest_at(&root).unwrap_err().code, "invalid_bundle");
        let sha = hex(&Sha256::digest(&raw));
        let request = request_for(
            &root,
            &manifest,
            &sha,
            "9a8b7c6d-5e4f-4a3b-8c1d-0e9f8a7b6c5d",
        );
        assert_eq!(run(&s, &request).unwrap_err().code, "invalid_bundle");
        assert!(operation(&s, &request["operation_id"]).is_none());
        assert_eq!(std::fs::read(&path).unwrap(), raw);
    }

    /// pending_setup: the first apply fails, then Stalker's journal renames the session and rewrites `project`.
    fn renamed_pending(s: &Setup) -> (Value, PathBuf, Value) {
        producer_fixture(s);
        let (root, manifest, sha) = capture(s);
        scripted_producer(
            s,
            "if action == 'apply': sys.exit(1)\nprint(json.dumps(fixture()))",
        );
        let request = request_for(
            &root,
            &manifest,
            &sha,
            "0b9c8d7e-6f5a-4b4c-9d2e-1f0a9b8c7d6e",
        );
        assert_eq!(run(s, &request).unwrap_err().code, "stalker_failed");
        assert_eq!(
            operation(s, &request["operation_id"]).unwrap()["state"],
            "pending"
        );
        let target = root.with_file_name("renamed.stalker");
        std::fs::rename(&root, &target).unwrap();
        let mut value = manifest.clone();
        value["project"] = request["project"].clone();
        let raw = nu9ve_json::canonical(&value);
        std::fs::write(target.join("manifest.json"), &raw).unwrap();
        let pending = json!({"schema":"stalker-retitle-result/1","status":"pending",
            "operation_id":request["operation_id"],"session_id":request["session_id"],"path":target,
            "project":request["project"],"previous_manifest_sha256":sha,
            "manifest_sha256":hex(&Sha256::digest(&raw))});
        std::fs::write(s.home.join("pending.json"), pending.to_string()).unwrap();
        actions(s);
        (request, target, pending)
    }

    const JOURNAL: &str = r#"pending = json.loads((Path(STATE) / 'pending.json').read_text())
if action == 'status':
    print(json.dumps(pending))
elif action == 'apply':
    if (Path(STATE) / 'apply-fails').exists(): sys.exit(1)
    print(json.dumps(dict(pending, status='applied')))
else:
    print(json.dumps(fixture()))"#;

    #[test]
    fn dispatch_after_rename_checks_both_paths_and_is_idempotent() {
        let s = setup();
        let (request, target, _) = renamed_pending(&s);
        scripted_producer(&s, JOURNAL);
        // References on the renamed folder block the replay before Stalker is asked to apply.
        clipper_deps(&s, &deps_with(&target, &[]));
        assert_eq!(run(&s, &request).unwrap_err().code, "retitle_dependencies");
        assert_eq!(actions(&s), ["capabilities", "status"]);
        assert_eq!(
            operation(&s, &request["operation_id"]).unwrap()["state"],
            "pending"
        );
        clipper_deps(&s, &empty_deps());
        let result = run(&s, &request).unwrap();
        assert_eq!(result["state"], "applied");
        assert_eq!(result["result"]["path"], json!(target));
        assert_eq!(actions(&s), ["capabilities", "status", "apply"]);
        assert_eq!(run(&s, &request).unwrap(), result);
        assert!(actions(&s).is_empty());
        assert_eq!(
            std::fs::read(target.join("screen.mov")).unwrap(),
            b"fixture video"
        );
    }

    #[test]
    fn an_invalid_pending_record_never_dispatches() {
        let s = setup();
        let (request, target, pending) = renamed_pending(&s);
        scripted_producer(&s, JOURNAL);
        let elsewhere = s.archive.parent().unwrap().join("elsewhere.stalker");
        for (field, value) in [
            ("path", json!(elsewhere)),
            ("previous_manifest_sha256", json!("0".repeat(64))),
            ("project", json!({})),
            ("manifest_sha256", json!("invalid")),
        ] {
            let mut bad = pending.clone();
            bad[field] = value;
            std::fs::write(s.home.join("pending.json"), bad.to_string()).unwrap();
            let error = run(&s, &request).unwrap_err();
            assert_eq!(error.code, "stalker_invalid", "{field}");
            assert!(error.message.contains("Invalid pending"), "{error:?}");
            assert_eq!(actions(&s), ["capabilities", "status"]);
        }
        assert_eq!(
            operation(&s, &request["operation_id"]).unwrap()["state"],
            "pending"
        );
        assert_eq!(
            std::fs::read(target.join("screen.mov")).unwrap(),
            b"fixture video"
        );
    }

    #[test]
    fn a_failed_recovery_stays_pending_and_the_same_operation_reconciles() {
        let s = setup();
        let (request, target, _) = renamed_pending(&s);
        scripted_producer(&s, JOURNAL);
        std::fs::write(s.home.join("apply-fails"), b"").unwrap();
        assert_eq!(run(&s, &request).unwrap_err().code, "stalker_failed");
        assert_eq!(actions(&s), ["capabilities", "status", "apply"]);
        assert_eq!(
            operation(&s, &request["operation_id"]).unwrap()["state"],
            "pending"
        );
        std::fs::remove_file(s.home.join("apply-fails")).unwrap();
        assert_eq!(run(&s, &request).unwrap()["state"], "applied");
        assert_eq!(
            std::fs::read(target.join("screen.mov")).unwrap(),
            b"fixture video"
        );
    }

    #[test]
    fn retitle_operations_lists_the_applied_operation() {
        let s = setup();
        producer_fixture(&s);
        let (root, manifest, sha) = capture(&s);
        let request = request_for(
            &root,
            &manifest,
            &sha,
            "1c0d9e8f-7a6b-4c5d-8e3f-2a1b0c9d8e7f",
        );
        let applied = run(&s, &request).unwrap();
        let listed = crate::reads::retitle_operations(&Catalog::open(&s.home).unwrap()).unwrap();
        assert_eq!(listed, json!([applied]));
        assert_eq!(listed[0]["request"]["schema"], STALKER_CAPABILITY);
        assert_eq!(listed[0]["result"]["schema"], "stalker-retitle-result/1");
    }

    #[test]
    fn an_old_profile_client_keeps_the_explicit_clipper_profile() {
        let s = setup();
        let value = json!({"id":"canal-a","name":"canal-a","raw_dir":"canal-a_raw"});
        let mut explicit = value.clone();
        explicit["clipper_profile"] = json!("opaque:clipper-profile");
        crate::settings::save_profile(&s.home, &explicit).unwrap();
        assert_eq!(
            crate::settings::save_profile(&s.home, &value).unwrap()["clipper_profile"],
            "opaque:clipper-profile"
        );
        let mut cleared = value.clone();
        cleared["clipper_profile"] = Value::Null;
        assert!(
            crate::settings::save_profile(&s.home, &cleared).unwrap()["clipper_profile"].is_null()
        );
    }
}
