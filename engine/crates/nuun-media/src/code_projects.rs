//! Proyectos de código (C1, docs/features/code-projects.md): el inventario de los repos de git de la persona, en
//! **sólo lectura y sin red**.
//!
//! - Los repos están en carpetas distintas y la carpeta no decide nada: se recorren las raíces que la persona
//!   eligió (o, sin elegir, las carpetas de código de siempre que existan) y se suman los repos sueltos.
//! - Debajo de una raíz se baja hasta encontrar un `.git` y ahí se para: un repo dentro de otro no se cuenta. No se
//!   sigue ningún enlace ni se entra en carpetas ocultas o de dependencias.
//! - Por repo, `git status --porcelain=v2 --branch` (rama, upstream y adelante/atrás según el último fetch) y el
//!   último commit, con `GIT_TERMINAL_PROMPT=0`, `GIT_OPTIONAL_LOCKS=0` y un tiempo límite: nada pide credenciales
//!   ni toma el candado del índice. El remoto sale de `.git/config` y el último fetch de la fecha de `FETCH_HEAD`.
//! - La clave del repo es su remoto normalizado (`github.com/dueño/repo`), la misma de la bóveda de la suite; sin
//!   remoto, su ruta.
//!
//! C2 son tres escrituras, cada una de un repo y por un clic: `fetch` (sólo refs remotas, sin podar), `pull` (sólo
//! fast-forward, nunca mezcla ni rebasa) y `push` (nunca con force; una rama nueva se publica sólo si se pide). Usan
//! las credenciales de git y del agente SSH de la persona; si algo pide contraseña, la respuesta dice
//! `needs_terminal` en vez de quedarse esperando. Nada hace stash, checkout ni cambia de rama. No agrupa (C3).
use crate::catalog::{Catalog, WritableCatalog, writer_lock};
use nu9ve_json::{Error, Result, require};
use serde_json::{Value, json};
use std::collections::BTreeSet;
use std::fs;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant, UNIX_EPOCH};

pub const SETTINGS: &str = "code-projects-settings";
/// Carpetas de código que se recorren si la persona no eligió otras (las mismas que los acumulados).
const DEFAULT_ROOTS: [&str; 5] = ["code", "Developer", "Projects", "src", "dev"];
const MAX_DEPTH: usize = 6;
const MAX_DIRS: usize = 200_000;
const MAX_LIST: usize = 64;
const GIT_TIMEOUT: Duration = Duration::from_secs(10);
/// Carpetas que nunca guardan un repo propio de la persona y que pueden ser enormes.
const SKIP: [&str; 9] = [
    "node_modules",
    "target",
    "build",
    "dist",
    "Pods",
    "DerivedData",
    "venv",
    "__pycache__",
    "Library",
];

// ------------------------------------------------------------------ settings

fn settings_of(catalog: &Catalog) -> Result<Value> {
    let saved = catalog.get(SETTINGS)?.unwrap_or(json!({}));
    Ok(json!({
        "roots": saved.get("roots").cloned().unwrap_or(Value::Null),
        "repos": saved.get("repos").cloned().unwrap_or(json!([])),
    }))
}

fn folders(value: &Value, name: &str) -> Result<Vec<Value>> {
    let list = value
        .as_array()
        .filter(|l| l.len() <= MAX_LIST)
        .ok_or_else(|| {
            Error::new(
                "invalid_params",
                format!("{name} is a list of up to {MAX_LIST} folders"),
            )
        })?;
    let mut unique: Vec<Value> = Vec::new();
    for item in list {
        let p = item.as_str().map(Path::new);
        require(
            p.is_some_and(|p| p.is_absolute() && p != Path::new("/")),
            "invalid_params",
            "Each folder is absolute and not /",
        )?;
        if !unique.contains(item) {
            unique.push(item.clone());
        }
    }
    Ok(unique)
}

/// `code_projects_settings`: sin parámetros lee; con `roots` (null vuelve a las de siempre) o `repos` guarda en el
/// catálogo, bajo su candado.
pub fn settings(home: &Path, params: &Value) -> Result<Value> {
    let given = params
        .as_object()
        .filter(|p| p.keys().all(|k| k == "roots" || k == "repos"))
        .ok_or_else(|| Error::new("invalid_params", "Unknown parameters"))?;
    if given.is_empty() {
        return settings_of(&Catalog::open(home)?);
    }
    let _lock = writer_lock(home)?;
    let mut value = settings_of(&Catalog::open(home)?)?;
    if let Some(roots) = given.get("roots") {
        value["roots"] = if roots.is_null() {
            Value::Null
        } else {
            json!(folders(roots, "roots")?)
        };
    }
    if let Some(repos) = given.get("repos") {
        value["repos"] = json!(folders(repos, "repos")?);
    }
    WritableCatalog::open(home)?.set(SETTINGS, &value)?;
    Ok(value)
}

// ------------------------------------------------------------------ inventory

/// `code_projects`: los repos debajo de las raíces y los sueltos, con su estado local. `user_home` da las raíces de
/// siempre; las pruebas pasan la suya.
pub fn inventory(home: &Path, user_home: &Path) -> Result<Value> {
    let settings = settings_of(&Catalog::open(home)?)?;
    let roots: Vec<PathBuf> = match settings["roots"].as_array() {
        Some(list) => list
            .iter()
            .filter_map(Value::as_str)
            .map(PathBuf::from)
            .collect(),
        None => DEFAULT_ROOTS
            .iter()
            .map(|r| user_home.join(r))
            .filter(|p| fs::symlink_metadata(p).is_ok_and(|m| m.is_dir()))
            .collect(),
    };
    let mut found = BTreeSet::new();
    let mut visited = 0;
    for root in &roots {
        walk(root, 0, &mut found, &mut visited);
    }
    let loose: Vec<PathBuf> = settings["repos"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .map(PathBuf::from)
        .collect();
    let mut missing = Vec::new();
    for repo in &loose {
        if has_git(repo) {
            found.insert(repo.clone());
        } else {
            missing.push(json!(repo));
        }
    }
    let paths: Vec<PathBuf> = found.into_iter().collect();
    let repos: Vec<Value> = std::thread::scope(|scope| {
        paths
            .chunks(paths.len().div_ceil(8).max(1))
            .map(|chunk| scope.spawn(move || chunk.iter().map(|p| repo(p)).collect::<Vec<_>>()))
            .collect::<Vec<_>>()
            .into_iter()
            .flat_map(|h| h.join().unwrap_or_default())
            .collect()
    });
    Ok(json!({
        "roots": roots,
        "chosen_roots": settings["roots"].is_array(),
        "loose": loose,
        "missing": missing,
        "truncated": visited >= MAX_DIRS,
        "repos": repos,
    }))
}

fn has_git(dir: &Path) -> bool {
    fs::symlink_metadata(dir.join(".git")).is_ok()
}

fn walk(dir: &Path, depth: usize, found: &mut BTreeSet<PathBuf>, visited: &mut usize) {
    if *visited >= MAX_DIRS {
        return;
    }
    *visited += 1;
    if has_git(dir) {
        found.insert(dir.to_path_buf());
        return;
    }
    if depth >= MAX_DEPTH {
        return;
    }
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let name = name.to_string_lossy();
        if name.starts_with('.') || SKIP.contains(&name.as_ref()) {
            continue;
        }
        // `file_type` does not follow links: a link to a folder is never walked.
        if entry.file_type().is_ok_and(|t| t.is_dir()) {
            walk(&entry.path(), depth + 1, found, visited);
        }
    }
}

/// Runs git in `repo` with no prompt and no optional locks; stdout, or the last line of what git said.
fn git(repo: &Path, args: &[&str]) -> std::result::Result<String, String> {
    git_with(repo, args, GIT_TIMEOUT)
        .map_err(|e| e.lines().last().unwrap_or("git failed").to_owned())
}

/// Like [`git`], with its own time limit and the whole of what git said on failure. Nothing can ask for a password:
/// no terminal prompt, SSH in batch mode, stdin closed. Both pipes are read while git runs, so its progress on
/// stderr never fills a pipe and stalls it.
fn git_with(repo: &Path, args: &[&str], timeout: Duration) -> std::result::Result<String, String> {
    let mut child = Command::new("git")
        .arg("-C")
        .arg(repo)
        .args(args)
        .env("GIT_TERMINAL_PROMPT", "0")
        .env("GIT_OPTIONAL_LOCKS", "0")
        .env(
            "GIT_SSH_COMMAND",
            "ssh -o BatchMode=yes -o ConnectTimeout=15",
        )
        .env("GCM_INTERACTIVE", "never")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("git: {e}"))?;
    let read = |mut pipe: Box<dyn Read + Send>| {
        std::thread::spawn(move || {
            let mut text = String::new();
            let _ = pipe.read_to_string(&mut text);
            text
        })
    };
    let out = read(Box::new(child.stdout.take().expect("stdout")));
    let err = read(Box::new(child.stderr.take().expect("stderr")));
    let start = Instant::now();
    let status = loop {
        match child.try_wait() {
            Ok(Some(status)) => break status,
            Ok(None) if start.elapsed() < timeout => std::thread::sleep(Duration::from_millis(10)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(TIMED_OUT.to_owned());
            }
        }
    };
    let out = out.join().unwrap_or_default();
    let err = err.join().unwrap_or_default();
    if status.success() {
        Ok(out)
    } else {
        let err = err.trim();
        Err(if err.is_empty() {
            "git failed".to_owned()
        } else {
            err.to_owned()
        })
    }
}

const TIMED_OUT: &str = "git took too long";

/// What `git status --porcelain=v2 --branch` says.
#[derive(Default, Debug, PartialEq)]
struct Status {
    head: String,
    detached: bool,
    initial: bool,
    upstream: Option<String>,
    ahead: u64,
    behind: u64,
    staged: u64,
    unstaged: u64,
    untracked: u64,
    conflicts: u64,
}

fn parse_status(text: &str) -> Status {
    let mut s = Status::default();
    for line in text.lines() {
        if let Some(rest) = line.strip_prefix("# branch.oid ") {
            s.initial = rest == "(initial)";
        } else if let Some(rest) = line.strip_prefix("# branch.head ") {
            s.detached = rest == "(detached)";
            s.head = if s.detached {
                String::new()
            } else {
                rest.to_owned()
            };
        } else if let Some(rest) = line.strip_prefix("# branch.upstream ") {
            s.upstream = Some(rest.to_owned());
        } else if let Some(rest) = line.strip_prefix("# branch.ab ") {
            for part in rest.split_whitespace() {
                if let Some(n) = part.strip_prefix('+') {
                    s.ahead = n.parse().unwrap_or(0);
                } else if let Some(n) = part.strip_prefix('-') {
                    s.behind = n.parse().unwrap_or(0);
                }
            }
        } else if line.starts_with("? ") {
            s.untracked += 1;
        } else if line.starts_with("u ") {
            s.conflicts += 1;
        } else if let Some(rest) = line.strip_prefix("1 ").or(line.strip_prefix("2 ")) {
            let xy = rest.as_bytes();
            if xy.first().is_some_and(|c| *c != b'.') {
                s.staged += 1;
            }
            if xy.get(1).is_some_and(|c| *c != b'.') {
                s.unstaged += 1;
            }
        }
    }
    s
}

/// The repo's git folder shared by its worktrees: `.git`, or where a worktree's `gitdir` leads.
fn common_git_dir(repo: &Path) -> PathBuf {
    let git = repo.join(".git");
    if !git.is_file() {
        return git;
    }
    let Some(pointed) = fs::read_to_string(&git).ok().and_then(|t| {
        t.trim()
            .strip_prefix("gitdir:")
            .map(|p| repo.join(p.trim()))
    }) else {
        return git;
    };
    fs::read_to_string(pointed.join("commondir"))
        .map(|c| pointed.join(c.trim()))
        .unwrap_or(pointed)
}

/// `git@github.com:Owner/Repo.git`, `https://github.com/owner/repo`, `ssh://git@host:22/owner/repo.git` →
/// (`github.com`, `github.com/owner/repo`). A local path or file URL has no host.
pub fn remote_key(url: &str) -> Option<(String, String)> {
    let url = url.trim();
    let rest = if let Some((scheme, rest)) = url.split_once("://") {
        if scheme == "file" {
            return None;
        }
        rest.to_owned()
    } else if let Some((user_host, path)) = url.split_once(':')
        && !user_host.contains('/')
        && !url.starts_with('/')
    {
        format!("{user_host}/{path}")
    } else {
        return None;
    };
    let (authority, path) = rest.split_once('/')?;
    let host = authority
        .rsplit('@')
        .next()?
        .split(':')
        .next()?
        .to_lowercase();
    let path = path.trim_matches('/');
    let path = path.strip_suffix(".git").unwrap_or(path).to_lowercase();
    if host.is_empty() || path.is_empty() {
        return None;
    }
    Some((host.clone(), format!("{host}/{path}")))
}

fn service(host: &str) -> &'static str {
    if host == "github.com" || host.ends_with(".github.com") {
        "github"
    } else if host == "gitlab.com" || host.starts_with("gitlab.") {
        "gitlab"
    } else {
        "other"
    }
}

fn mtime(path: &Path) -> Option<u64> {
    fs::metadata(path)
        .ok()?
        .modified()
        .ok()?
        .duration_since(UNIX_EPOCH)
        .ok()
        .map(|d| d.as_secs())
}

/// One repo as the inventory shows it. `state` is the one thing to say first; the counts say the rest.
fn repo(path: &Path) -> Value {
    let name = path
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default();
    let remote = crate::accumulations::repo_remote(path);
    let key = remote.as_deref().and_then(remote_key);
    let last_fetch = mtime(&common_git_dir(path).join("FETCH_HEAD"));
    let mut value = json!({
        "path": path, "name": name,
        "key": key.as_ref().map_or_else(|| path.to_string_lossy().into_owned(), |k| k.1.clone()),
        "remote": remote, "host": key.as_ref().map(|k| k.0.clone()),
        "service": match (&remote, &key) { (None, _) => "none", (Some(_), None) => "local", (_, Some(k)) => service(&k.0) },
        "last_fetch": last_fetch,
    });
    let status = match git(path, &["status", "--porcelain=v2", "--branch"]) {
        Ok(text) => parse_status(&text),
        Err(error) => {
            value["state"] = json!("error");
            value["error"] = json!(error);
            return value;
        }
    };
    if !status.initial
        && let Ok(log) = git(path, &["log", "-1", "--format=%ct%x1f%s"])
        && let Some((time, subject)) = log.trim_end().split_once('\u{1f}')
    {
        value["last_commit"] = json!({"time": time.parse::<u64>().ok(), "subject": subject});
    }
    let changes = status.staged + status.unstaged + status.untracked;
    let state = if status.conflicts > 0 {
        "conflict"
    } else if remote.is_none() {
        if changes > 0 { "changes" } else { "no_remote" }
    } else if status.upstream.is_none() {
        "no_upstream"
    } else if status.ahead > 0 && status.behind > 0 {
        "diverged"
    } else if status.behind > 0 {
        "behind"
    } else if status.ahead > 0 {
        "ahead"
    } else if changes > 0 {
        "changes"
    } else {
        "clean"
    };
    for (k, v) in [
        ("branch", json!(status.head)),
        ("detached", json!(status.detached)),
        ("upstream", json!(status.upstream)),
        ("ahead", json!(status.ahead)),
        ("behind", json!(status.behind)),
        ("staged", json!(status.staged)),
        ("unstaged", json!(status.unstaged)),
        ("untracked", json!(status.untracked)),
        ("conflicts", json!(status.conflicts)),
        ("state", json!(state)),
    ] {
        value[k] = v;
    }
    value
}

// ------------------------------------------------------------------ C2: fetch, pull, push

/// Long enough for a slow network, short enough that a stuck remote does not hold a card.
const NETWORK_TIMEOUT: Duration = Duration::from_secs(120);

/// Why git did not do it, in the words the app shows: `needs_terminal` (it wants a password, a key or a host
/// confirmation), `diverged` (no fast-forward), `rejected` (the remote has commits this one lacks), `timeout`,
/// `local_changes` (the pull would overwrite uncommitted files), or `failed`.
pub fn failure_reason(message: &str) -> &'static str {
    let m = message.to_lowercase();
    if m == TIMED_OUT {
        "timeout"
    } else if [
        "terminal prompts disabled",
        "could not read username",
        "could not read password",
        "authentication failed",
        "permission denied",
        "host key verification failed",
        "could not read from remote repository",
    ]
    .iter()
    .any(|s| m.contains(s))
    {
        "needs_terminal"
    } else if m.contains("not possible to fast-forward") || m.contains("diverg") {
        "diverged"
    } else if m.contains("[rejected]")
        || m.contains("non-fast-forward")
        || m.contains("fetch first")
    {
        "rejected"
    } else if m.contains("would be overwritten") || m.contains("commit your changes or stash") {
        "local_changes"
    } else {
        "failed"
    }
}

fn known_repo(params: &Value) -> Result<PathBuf> {
    let path = params["path"]
        .as_str()
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
        .ok_or_else(|| Error::new("invalid_params", "path is the absolute folder of a repo"))?;
    require(has_git(&path), "not_found", "That folder is not a git repo")?;
    Ok(path)
}

fn outcome(path: &Path, done: std::result::Result<String, String>) -> Value {
    match done {
        Ok(_) => json!({"ok": true, "repo": repo(path)}),
        Err(message) => json!({
            "ok": false, "reason": failure_reason(&message), "message": message, "repo": repo(path),
        }),
    }
}

/// `code_project_fetch {path}`: `git fetch` of its remotes. Only remote-tracking refs change; nothing is pruned.
pub fn fetch(params: &Value) -> Result<Value> {
    let path = known_repo(params)?;
    require(
        crate::accumulations::repo_remote(&path).is_some(),
        "invalid_params",
        "This repo has no remote",
    )?;
    let done = git_with(&path, &["fetch", "--all", "--quiet"], NETWORK_TIMEOUT);
    Ok(outcome(&path, done))
}

/// `code_project_pull {path}`: only a fast-forward to its upstream. Diverged branches are never merged or rebased,
/// whatever `pull.rebase` says: the reply says `diverged` and the app offers the terminal.
pub fn pull(params: &Value) -> Result<Value> {
    let path = known_repo(params)?;
    let status = git(&path, &["status", "--porcelain=v2", "--branch"]).map(|t| parse_status(&t));
    require(
        status
            .as_ref()
            .is_ok_and(|s| s.upstream.is_some() && !s.detached),
        "invalid_params",
        "Pull needs a branch with an upstream",
    )?;
    let done = git_with(
        &path,
        &["pull", "--ff-only", "--no-rebase", "--quiet"],
        NETWORK_TIMEOUT,
    );
    Ok(outcome(&path, done))
}

/// `code_project_push {path, publish?}`: the current branch to its upstream, never with force. With `publish` and no
/// upstream yet, it is pushed to `origin` (or the only remote) under the same name and set as its upstream.
pub fn push(params: &Value) -> Result<Value> {
    let path = known_repo(params)?;
    let status = git(&path, &["status", "--porcelain=v2", "--branch"])
        .map(|t| parse_status(&t))
        .map_err(|e| Error::new("git_failed", e))?;
    require(
        !status.detached && !status.head.is_empty(),
        "invalid_params",
        "Push needs a branch",
    )?;
    let done = if status.upstream.is_some() {
        git_with(&path, &["push", "--quiet"], NETWORK_TIMEOUT)
    } else {
        require(
            params["publish"] == json!(true),
            "invalid_params",
            "The branch has no upstream: publish it",
        )?;
        let remotes = git(&path, &["remote"]).unwrap_or_default();
        let remotes: Vec<&str> = remotes.lines().collect();
        let remote = if remotes.contains(&"origin") {
            "origin"
        } else if remotes.len() == 1 {
            remotes[0]
        } else {
            return Err(Error::new(
                "invalid_params",
                "Choose the remote in the terminal",
            ));
        };
        git_with(
            &path,
            &["push", "--quiet", "--set-upstream", remote, &status.head],
            NETWORK_TIMEOUT,
        )
    };
    Ok(outcome(&path, done))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Git for the fixtures only: no global or system config, so a signing or hook setting never gets in.
    fn run(dir: &Path, args: &[&str]) {
        let out = Command::new("git")
            .arg("-C")
            .arg(dir)
            .args([
                "-c",
                "user.name=t",
                "-c",
                "user.email=t@example.invalid",
                "-c",
                "commit.gpgsign=false",
            ])
            .args(args)
            .env("GIT_CONFIG_GLOBAL", "/dev/null")
            .env("GIT_CONFIG_NOSYSTEM", "1")
            .output()
            .unwrap();
        assert!(
            out.status.success(),
            "{args:?}: {}",
            String::from_utf8_lossy(&out.stderr)
        );
    }

    fn commit(dir: &Path, file: &str) {
        fs::write(dir.join(file), file).unwrap();
        run(dir, &["add", file]);
        run(dir, &["commit", "-q", "-m", file]);
    }

    /// A bare remote on disk, a clone that pushed and then went ahead, a second clone behind it, a repo without a
    /// remote, a repo inside a dependency folder (never counted) and a nested repo (never counted).
    fn fixture() -> (tempfile::TempDir, PathBuf, PathBuf) {
        let dir = tempfile::tempdir().unwrap();
        let base = dir.path().canonicalize().unwrap();
        let home = base.join("state");
        let user = base.join("user");
        let remote = base.join("remote.git");
        fs::create_dir_all(&home).unwrap();
        run(
            &base,
            &[
                "init",
                "-q",
                "--bare",
                "-b",
                "main",
                remote.to_str().unwrap(),
            ],
        );
        let a = user.join("code/apps/web");
        fs::create_dir_all(&a).unwrap();
        run(&a, &["init", "-q", "-b", "main"]);
        run(&a, &["remote", "add", "origin", remote.to_str().unwrap()]);
        commit(&a, "one");
        run(&a, &["push", "-q", "-u", "origin", "main"]);
        let b = user.join("code/other/web-copy");
        run(
            &base,
            &["clone", "-q", remote.to_str().unwrap(), b.to_str().unwrap()],
        );
        commit(&a, "two");
        run(&a, &["push", "-q"]);
        run(&b, &["fetch", "-q"]);
        commit(&a, "three");
        fs::write(a.join("loose.txt"), "x").unwrap();
        let solo = user.join("code/solo");
        fs::create_dir_all(&solo).unwrap();
        run(&solo, &["init", "-q", "-b", "main"]);
        commit(&solo, "readme");
        let dep = user.join("code/apps/web/node_modules/pkg");
        fs::create_dir_all(&dep).unwrap();
        run(&dep, &["init", "-q"]);
        let hidden = user.join("code/.cache/repo");
        fs::create_dir_all(&hidden).unwrap();
        run(&hidden, &["init", "-q"]);
        (dir, home, user)
    }

    #[test]
    fn finds_the_repos_under_the_usual_folders_and_reads_their_state() {
        let (_dir, home, user) = fixture();
        let found = inventory(&home, &user).unwrap();
        let repos = found["repos"].as_array().unwrap();
        let by_name = |n: &str| repos.iter().find(|r| r["name"] == n).unwrap().clone();
        assert_eq!(repos.len(), 3, "{repos:#?}");
        let web = by_name("web");
        assert_eq!(web["state"], "ahead");
        assert_eq!(web["ahead"], 1);
        // loose.txt and node_modules/, which the fixture does not ignore.
        assert_eq!(web["untracked"], 2);
        assert_eq!(web["branch"], "main");
        assert_eq!(web["service"], "local");
        assert_eq!(web["last_commit"]["subject"], "three");
        let copy = by_name("web-copy");
        assert_eq!(copy["state"], "behind");
        assert_eq!(copy["behind"], 1);
        assert!(copy["last_fetch"].is_u64());
        let solo = by_name("solo");
        assert_eq!(solo["state"], "no_remote");
        assert_eq!(solo["service"], "none");
        assert_eq!(solo["key"], json!(user.join("code/solo")));
    }

    #[test]
    fn chosen_roots_and_loose_repos_replace_the_usual_folders() {
        let (_dir, home, user) = fixture();
        settings(&home, &json!({"roots": [user.join("code/other")], "repos": [user.join("code/solo"), user.join("gone")]})).unwrap();
        let found = inventory(&home, &user).unwrap();
        let names: Vec<&str> = found["repos"]
            .as_array()
            .unwrap()
            .iter()
            .map(|r| r["name"].as_str().unwrap())
            .collect();
        assert_eq!(names, ["web-copy", "solo"]);
        assert_eq!(found["missing"], json!([user.join("gone")]));
        assert_eq!(found["chosen_roots"], true);
        settings(&home, &json!({"roots": null})).unwrap();
        assert_eq!(
            inventory(&home, &user).unwrap()["repos"]
                .as_array()
                .unwrap()
                .len(),
            3
        );
        assert!(settings(&home, &json!({"roots": ["relative"]})).is_err());
        assert!(settings(&home, &json!({"other": 1})).is_err());
    }

    #[test]
    fn a_remote_is_keyed_by_host_and_path() {
        for url in [
            "git@github.com:Nu9ve/Core.git",
            "https://github.com/nu9ve/core",
            "ssh://git@github.com:22/nu9ve/core.git",
            "https://github.com/nu9ve/core.git/",
        ] {
            assert_eq!(
                remote_key(url),
                Some(("github.com".to_owned(), "github.com/nu9ve/core".to_owned())),
                "{url}"
            );
        }
        assert_eq!(
            remote_key("git@gitlab.example.com:team/app.git").unwrap().1,
            "gitlab.example.com/team/app"
        );
        assert_eq!(service("gitlab.example.com"), "gitlab");
        assert_eq!(remote_key("/Volumes/X/repo.git"), None);
        assert_eq!(remote_key("file:///tmp/r.git"), None);
    }

    #[test]
    fn porcelain_v2_is_read_into_counts() {
        let s = parse_status(
            "# branch.oid abc\n# branch.head feat\n# branch.upstream origin/feat\n# branch.ab +2 -3\n\
             1 M. N... 100644 100644 100644 a b x\n1 .M N... 100644 100644 100644 a b y\n\
             2 RM N... 100644 100644 100644 a b R100 z\tw\nu UU N... 1 2 3 4 a b c q\n? new\n",
        );
        assert_eq!((s.head.as_str(), s.ahead, s.behind), ("feat", 2, 3));
        assert_eq!(
            (s.staged, s.unstaged, s.untracked, s.conflicts),
            (2, 2, 1, 1)
        );
        assert_eq!(s.upstream.as_deref(), Some("origin/feat"));
        let d = parse_status("# branch.oid (initial)\n# branch.head (detached)\n");
        assert!(d.initial && d.detached && d.head.is_empty());
    }

    fn head(dir: &Path) -> String {
        git(dir, &["rev-parse", "HEAD"]).unwrap().trim().to_owned()
    }

    #[test]
    fn fetch_shows_what_to_pull_and_pull_only_fast_forwards() {
        let (_dir, _home, user) = fixture();
        let web = user.join("code/apps/web");
        let copy = user.join("code/other/web-copy");
        run(&web, &["push", "-q"]);
        let fetched = fetch(&json!({"path": copy})).unwrap();
        assert_eq!(fetched["ok"], true, "{fetched}");
        assert_eq!(fetched["repo"]["behind"], 2);
        let pulled = pull(&json!({"path": copy})).unwrap();
        assert_eq!(pulled["ok"], true, "{pulled}");
        assert_eq!(pulled["repo"]["state"], "clean");
        assert_eq!(head(&copy), head(&web));
        // Both sides move: no merge and no rebase, HEAD stays where it was.
        commit(&web, "four");
        run(&web, &["push", "-q"]);
        commit(&copy, "local");
        let before = head(&copy);
        fetch(&json!({"path": copy})).unwrap();
        let diverged = pull(&json!({"path": copy})).unwrap();
        assert_eq!(diverged["ok"], false);
        assert_eq!(diverged["reason"], "diverged", "{diverged}");
        assert_eq!(diverged["repo"]["state"], "diverged");
        assert_eq!(head(&copy), before);
    }

    #[test]
    fn push_never_forces_and_publishes_a_new_branch_only_when_asked() {
        let (_dir, _home, user) = fixture();
        let web = user.join("code/apps/web");
        let copy = user.join("code/other/web-copy");
        let pushed = push(&json!({"path": web})).unwrap();
        assert_eq!(pushed["ok"], true, "{pushed}");
        assert_eq!(pushed["repo"]["ahead"], 0);
        // The copy is behind and ahead: the remote refuses, and nothing is forced.
        commit(&copy, "mine");
        let rejected = push(&json!({"path": copy})).unwrap();
        assert_eq!(rejected["ok"], false);
        assert_eq!(rejected["reason"], "rejected", "{rejected}");
        run(&web, &["checkout", "-q", "-b", "feature"]);
        commit(&web, "feature");
        assert!(push(&json!({"path": web})).is_err());
        let published = push(&json!({"path": web, "publish": true})).unwrap();
        assert_eq!(published["ok"], true, "{published}");
        assert_eq!(published["repo"]["upstream"], "origin/feature");
        assert!(fetch(&json!({"path": user.join("code/solo")})).is_err());
        assert!(pull(&json!({"path": "relative"})).is_err());
    }

    #[test]
    fn git_failures_become_reasons() {
        assert_eq!(
            failure_reason(
                "fatal: could not read Username for 'https://github.com': terminal prompts disabled"
            ),
            "needs_terminal"
        );
        assert_eq!(
            failure_reason("git@github.com: Permission denied (publickey)."),
            "needs_terminal"
        );
        assert_eq!(
            failure_reason("fatal: Not possible to fast-forward, aborting."),
            "diverged"
        );
        assert_eq!(
            failure_reason(" ! [rejected]        main -> main (fetch first)"),
            "rejected"
        );
        assert_eq!(
            failure_reason(
                "error: Your local changes to the following files would be overwritten by merge"
            ),
            "local_changes"
        );
        assert_eq!(failure_reason(TIMED_OUT), "timeout");
    }
}
