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
// Las carpetas de código que se recorren si la persona no eligió otras son las de los acumulados.
use crate::accumulations::DEFAULT_ROOTS;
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
const MAX_DEPTH: usize = 6;
const MAX_DIRS: usize = 200_000;
const MAX_LIST: usize = 64;
const GIT_TIMEOUT: Duration = Duration::from_secs(10);
/// Carpetas que nunca guardan un repo propio de la persona y que pueden ser enormes.
#[cfg(not(windows))]
const SKIP: &[&str] = &[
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
/// En Windows también `AppData` (lo que en la Mac es `Library`) y `obj` (lo que compila .NET).
#[cfg(windows)]
const SKIP: &[&str] = &[
    "node_modules",
    "target",
    "build",
    "dist",
    "Pods",
    "DerivedData",
    "venv",
    "__pycache__",
    "Library",
    "AppData",
    "obj",
];

// ------------------------------------------------------------------ settings

fn settings_of(catalog: &Catalog) -> Result<Value> {
    let saved = catalog.get(SETTINGS)?.unwrap_or(json!({}));
    Ok(json!({
        "roots": saved.get("roots").cloned().unwrap_or(Value::Null),
        "repos": saved.get("repos").cloned().unwrap_or(json!([])),
        "groups": saved.get("groups").cloned().unwrap_or(json!([])),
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

// ------------------------------------------------------------------ C3: groups

const MAX_GROUPS: usize = 64;
const MAX_NAME: usize = 80;

fn group_name(params: &Value) -> Result<String> {
    let name = params["name"].as_str().map(str::trim).unwrap_or_default();
    require(
        !name.is_empty() && name.chars().count() <= MAX_NAME,
        "invalid_params",
        "name is 1–80 characters",
    )?;
    Ok(name.to_owned())
}

fn repo_keys(value: &Value) -> Result<Vec<String>> {
    let list = value
        .as_array()
        .filter(|l| l.len() <= 512)
        .ok_or_else(|| Error::new("invalid_params", "repos is a list of repo keys"))?;
    let mut keys: Vec<String> = Vec::new();
    for key in list {
        let key = key
            .as_str()
            .filter(|k| !k.is_empty())
            .ok_or_else(|| Error::new("invalid_params", "Each repo key is text"))?;
        if !keys.iter().any(|k| k == key) {
            keys.push(key.to_owned());
        }
    }
    Ok(keys)
}

/// `code_project_groups`: the person's groups, made from scratch (decided 17 dic): no repo is in a group until the
/// person puts it there, and a repo is in one group at most. Without `action` it reads; `create {name, repos?}`,
/// `rename {id, name}`, `delete {id}` (its repos go back to «Sin grupo») and `assign {key, group}` (`group` null
/// takes it out) save in the catalog under its lock. A repo is named by its key, so the group follows it to another
/// folder or machine.
pub fn groups(home: &Path, params: &Value) -> Result<Value> {
    let action = params["action"].as_str().unwrap_or_default();
    if action.is_empty() {
        return Ok(settings_of(&Catalog::open(home)?)?["groups"].clone());
    }
    let _lock = writer_lock(home)?;
    let mut value = settings_of(&Catalog::open(home)?)?;
    let mut list: Vec<Value> = value["groups"].as_array().cloned().unwrap_or_default();
    let find = |list: &[Value], id: &Value| list.iter().position(|g| g["id"] == *id);
    // A repo leaves every group before it joins one.
    let take_out = |list: &mut Vec<Value>, keys: &[String]| {
        for group in list.iter_mut() {
            if let Some(repos) = group["repos"].as_array_mut() {
                repos.retain(|r| !keys.iter().any(|k| r == k));
            }
        }
    };
    match action {
        "create" => {
            require(list.len() < MAX_GROUPS, "invalid_params", "Too many groups")?;
            let name = group_name(params)?;
            let keys = if params["repos"].is_null() {
                Vec::new()
            } else {
                repo_keys(&params["repos"])?
            };
            take_out(&mut list, &keys);
            let next = list
                .iter()
                .filter_map(|g| g["id"].as_str()?.strip_prefix('g')?.parse::<u64>().ok())
                .max()
                .unwrap_or(0)
                + 1;
            list.push(json!({"id": format!("g{next}"), "name": name, "repos": keys}));
        }
        "rename" => {
            let at = find(&list, &params["id"])
                .ok_or_else(|| Error::new("not_found", "No such group"))?;
            list[at]["name"] = json!(group_name(params)?);
        }
        "delete" => {
            let at = find(&list, &params["id"])
                .ok_or_else(|| Error::new("not_found", "No such group"))?;
            list.remove(at);
        }
        "assign" => {
            let keys = repo_keys(&json!([params["key"]]))?;
            let target = if params["group"].is_null() {
                None
            } else {
                Some(
                    find(&list, &params["group"])
                        .ok_or_else(|| Error::new("not_found", "No such group"))?,
                )
            };
            take_out(&mut list, &keys);
            if let Some(at) = target
                && let Some(repos) = list[at]["repos"].as_array_mut()
            {
                repos.push(json!(keys[0]));
            }
        }
        _ => {
            return Err(Error::new(
                "invalid_params",
                "action is create, rename, delete or assign",
            ));
        }
    }
    value["groups"] = json!(list);
    WritableCatalog::open(home)?.set(SETTINGS, &value)?;
    Ok(value["groups"].clone())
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
    let mut repos: Vec<Value> = std::thread::scope(|scope| {
        paths
            .chunks(paths.len().div_ceil(8).max(1))
            .map(|chunk| scope.spawn(move || chunk.iter().map(|p| repo(p)).collect::<Vec<_>>()))
            .collect::<Vec<_>>()
            .into_iter()
            .flat_map(|h| h.join().unwrap_or_default())
            .collect()
    });
    let groups = settings["groups"].as_array().cloned().unwrap_or_default();
    for repo in &mut repos {
        repo["group"] = groups
            .iter()
            .find(|g| {
                g["repos"]
                    .as_array()
                    .is_some_and(|r| r.contains(&repo["key"]))
            })
            .map_or(Value::Null, |g| g["id"].clone());
    }
    Ok(json!({
        "groups": groups,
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
    // Fase 2 de la revisión del 18 dic: what piles up in git itself, only named (nothing here deletes it).
    value["local_branches"] = json!(local_branches(path, &status.head));
    value["worktrees"] = worktrees(path);
    value
}

/// Branches other than the current one that live only here: no upstream, or an upstream the remote deleted.
fn local_branches(path: &Path, current: &str) -> Vec<Value> {
    let Ok(text) = git(
        path,
        &[
            "for-each-ref",
            "--format=%(refname:short)%1f%(upstream)%1f%(upstream:track)%1f%(committerdate:unix)",
            "refs/heads",
        ],
    ) else {
        return Vec::new();
    };
    parse_local_branches(&text, current)
}

fn parse_local_branches(text: &str, current: &str) -> Vec<Value> {
    text.lines()
        .filter_map(|line| {
            let mut parts = line.split('\u{1f}');
            let (name, upstream, track, time) = (
                parts.next()?,
                parts.next()?,
                parts.next()?,
                parts.next().unwrap_or(""),
            );
            let why = if upstream.is_empty() {
                "no_upstream"
            } else if track.contains("gone") {
                "upstream_gone"
            } else {
                return None;
            };
            (name != current)
                .then(|| json!({"name": name, "why": why, "time": time.trim().parse::<u64>().ok()}))
        })
        .collect()
}

/// Worktrees besides the main one, and how many git already marks as prunable (their folder is gone).
fn worktrees(path: &Path) -> Value {
    let Ok(text) = git(path, &["worktree", "list", "--porcelain"]) else {
        return json!({"extra": 0, "prunable": 0});
    };
    parse_worktrees(&text)
}

fn parse_worktrees(text: &str) -> Value {
    let all = text.lines().filter(|l| l.starts_with("worktree ")).count();
    let prunable = text.lines().filter(|l| l.starts_with("prunable")).count();
    json!({"extra": all.saturating_sub(1), "prunable": prunable})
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

// ------------------------------------------------------------------ C4: commit

const MAX_FILES: usize = 2000;
const MAX_MESSAGE: usize = 5000;

/// Names that usually hold a secret: they are listed but never picked by default, and a commit with one needs
/// `allow_secrets` (the suite's vault is where secrets go, proyectos y secretos S5).
pub fn secret_like(path: &str) -> bool {
    let name = path.rsplit('/').next().unwrap_or(path).to_lowercase();
    name == ".env"
        || (name.starts_with(".env.") && !name.ends_with(".example") && !name.ends_with(".sample"))
        || [
            "id_rsa",
            "id_ed25519",
            "id_ecdsa",
            "credentials.json",
            ".netrc",
            ".npmrc",
            ".pypirc",
        ]
        .contains(&name.as_str())
        || [
            ".pem",
            ".key",
            ".p12",
            ".pfx",
            ".keystore",
            ".mobileprovision",
        ]
        .iter()
        .any(|e| name.ends_with(e))
}

/// One changed path of `git status --porcelain=v2 -z --untracked-files=all`.
fn parse_changes(text: &str) -> Vec<Value> {
    let mut tokens = text.split('\0').filter(|t| !t.is_empty());
    let mut files = Vec::new();
    while let Some(entry) = tokens.next() {
        let (kind, fields) = match entry.as_bytes().first() {
            Some(b'1') => ('1', 9),
            Some(b'2') => ('2', 10),
            Some(b'u') => ('u', 11),
            Some(b'?') => ('?', 2),
            _ => continue,
        };
        let parts: Vec<&str> = entry.splitn(fields, ' ').collect();
        let Some(path) = parts.last().filter(|_| parts.len() == fields) else {
            continue;
        };
        let xy = parts.get(1).copied().unwrap_or("..").as_bytes();
        let original = if kind == '2' { tokens.next() } else { None };
        let tracked = kind == '1' || kind == '2';
        files.push(json!({
            "path": path,
            "original": original,
            "staged": tracked && xy.first().is_some_and(|c| *c != b'.'),
            "unstaged": tracked && xy.get(1).is_some_and(|c| *c != b'.'),
            "untracked": kind == '?',
            "conflict": kind == 'u',
            "secret_like": secret_like(path),
        }));
    }
    files
}

fn changes_of(path: &Path) -> Result<Vec<Value>> {
    git(
        path,
        &["status", "--porcelain=v2", "-z", "--untracked-files=all"],
    )
    .map(|t| parse_changes(&t))
    .map_err(|e| Error::new("git_failed", e))
}

/// `code_project_changes {path}`: every uncommitted path (staged, unstaged, untracked, in conflict), with whether it
/// looks like a secret. Read only.
pub fn changes(params: &Value) -> Result<Value> {
    let path = known_repo(params)?;
    let files = changes_of(&path)?;
    let truncated = files.len() > MAX_FILES;
    Ok(
        json!({"files": files.into_iter().take(MAX_FILES).collect::<Vec<_>>(), "truncated": truncated}),
    )
}

/// `code_project_commit {path, message, files, allow_secrets?}`: commits exactly the picked paths with the person's
/// own git identity, hooks and signing. Other staged paths stay staged and out of the commit (`--only`). A path that
/// is not among the changes, a repo in conflict, or a secret-looking path without `allow_secrets` is refused before
/// git runs. Nothing is amended, pushed or reset.
pub fn commit(params: &Value) -> Result<Value> {
    let path = known_repo(params)?;
    let message = params["message"]
        .as_str()
        .map(str::trim)
        .unwrap_or_default();
    require(
        !message.is_empty() && message.chars().count() <= MAX_MESSAGE,
        "invalid_params",
        "message is 1–5000 characters",
    )?;
    let picked = params["files"]
        .as_array()
        .filter(|l| !l.is_empty() && l.len() <= MAX_FILES)
        .ok_or_else(|| {
            Error::new(
                "invalid_params",
                "files is a non-empty list of changed paths",
            )
        })?;
    let current = changes_of(&path)?;
    require(
        !current.iter().any(|f| f["conflict"] == true),
        "conflict",
        "Resolve the conflict first",
    )?;
    let mut paths: Vec<String> = Vec::new();
    for file in picked {
        let name = file.as_str().unwrap_or_default();
        let found = current.iter().find(|f| f["path"] == name).ok_or_else(|| {
            Error::new(
                "invalid_params",
                format!("{name} has no uncommitted change"),
            )
        })?;
        require(
            found["secret_like"] != true || params["allow_secrets"] == json!(true),
            "secret_like",
            format!("{name} looks like a secret"),
        )?;
        for p in [Some(name), found["original"].as_str()]
            .into_iter()
            .flatten()
        {
            if !paths.iter().any(|q| q == p) {
                paths.push(p.to_owned());
            }
        }
    }
    let mut add: Vec<&str> = vec!["add", "-A", "--"];
    add.extend(paths.iter().map(String::as_str));
    if let Err(message) = git_with(&path, &add, NETWORK_TIMEOUT) {
        return Ok(outcome(&path, Err(message)));
    }
    let mut args: Vec<&str> = vec!["commit", "--quiet", "--only", "-m", message, "--"];
    args.extend(paths.iter().map(String::as_str));
    let done = git_with(&path, &args, NETWORK_TIMEOUT);
    Ok(outcome(&path, done))
}

// ------------------------------------------------------------------ C5: .gitignore

/// `text` as a literal in a `.gitignore` line. Every pattern nüün writes for a file or folder starts with `/`, so a
/// leading `#` or `!` needs nothing.
fn ignore_literal(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for c in text.chars() {
        if matches!(c, '\\' | '*' | '?' | '[' | ']') {
            out.push('\\');
        }
        out.push(c);
    }
    // git drops unescaped spaces at the end of a line.
    let kept = out.trim_end_matches(' ').len();
    let spaces = out.len() - kept;
    out.truncate(kept);
    out.push_str(&"\\ ".repeat(spaces));
    out
}

/// The line for what the person picked among the untracked paths: `file` (that one), `folder` (one that holds it)
/// or `extension` (every file ending like it). Nothing outside the changes can be named.
fn ignore_pattern(kind: &str, target: &str, untracked: &[&str]) -> Result<String> {
    require(
        !target.is_empty() && !target.contains(['\n', '\r', '\0']),
        "invalid_params",
        "That name cannot go in .gitignore",
    )?;
    let missing = || {
        Error::new(
            "invalid_params",
            format!("{target} is not among the untracked changes"),
        )
    };
    match kind {
        "file" => untracked
            .contains(&target)
            .then(|| format!("/{}", ignore_literal(target)))
            .ok_or_else(missing),
        "folder" => {
            let inside = format!("{}/", target.trim_end_matches('/'));
            untracked
                .iter()
                .any(|p| p.starts_with(&inside))
                .then(|| format!("/{}/", ignore_literal(inside.trim_end_matches('/'))))
                .ok_or_else(missing)
        }
        "extension" => untracked
            .iter()
            .any(|p| Path::new(p).extension().and_then(|e| e.to_str()) == Some(target))
            .then(|| format!("*.{}", ignore_literal(target)))
            .ok_or_else(missing),
        _ => Err(Error::new(
            "invalid_params",
            "kind is file, folder or extension",
        )),
    }
}

/// `code_project_ignore {path, kind, target}`: adds one line at the end of the repo's own `.gitignore`, which stays
/// as one more change to commit. Only for what git does not track yet: ignoring a tracked file does nothing. The
/// rest of the file is never rewritten. `{pattern, added, still_listed, files, repo}`.
pub fn ignore(params: &Value) -> Result<Value> {
    use std::io::Write as _;
    let io = |e: std::io::Error| Error::new("io", format!(".gitignore: {e}"));
    let path = known_repo(params)?;
    let before = changes_of(&path)?;
    let untracked: Vec<&str> = before
        .iter()
        .filter(|f| f["untracked"] == true)
        .filter_map(|f| f["path"].as_str())
        .collect();
    let target = params["target"].as_str().unwrap_or_default();
    let pattern = ignore_pattern(
        params["kind"].as_str().unwrap_or_default(),
        target,
        &untracked,
    )?;
    let file = path.join(".gitignore");
    let current = match fs::symlink_metadata(&file) {
        Ok(meta) => {
            require(
                meta.is_file(),
                "invalid_params",
                ".gitignore is not a regular file",
            )?;
            fs::read(&file).map_err(io)?
        }
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Vec::new(),
        Err(e) => return Err(io(e)),
    };
    let present = current
        .split(|b| *b == b'\n')
        .any(|l| l.strip_suffix(b"\r").unwrap_or(l) == pattern.as_bytes());
    if !present {
        let newline = if current.windows(2).any(|w| w == b"\r\n") {
            "\r\n"
        } else {
            "\n"
        };
        let lead = if current.is_empty() || current.ends_with(b"\n") {
            ""
        } else {
            newline
        };
        fs::OpenOptions::new()
            .append(true)
            .create(true)
            .open(&file)
            .map_err(io)?
            .write_all(format!("{lead}{pattern}{newline}").as_bytes())
            .map_err(io)?;
    }
    let files = changes_of(&path)?;
    let inside = format!("{}/", target.trim_end_matches('/'));
    // A later rule (`!…`) or a nested .gitignore can bring it back: say so instead of promising it is gone.
    let still_listed = files.iter().any(|f| {
        let p = f["path"].as_str().unwrap_or_default();
        f["untracked"] == true
            && match params["kind"].as_str() {
                Some("file") => p == target,
                Some("folder") => p.starts_with(&inside),
                _ => Path::new(p).extension().and_then(|e| e.to_str()) == Some(target),
            }
    });
    Ok(json!({
        "pattern": pattern, "added": !present, "still_listed": still_listed,
        "files": files.into_iter().take(MAX_FILES).collect::<Vec<_>>(), "repo": repo(&path),
    }))
}

// ------------------------------------------------------------------ P1b: the snapshot for other devices

/// Where each repo's opaque snapshot id is kept, by its folder on this machine (nu9ve-projects-v1 §2: random and
/// kept, never derived from the path alone). Never leaves the machine; only the ids do.
pub const SNAPSHOT_IDS: &str = "code-projects-snapshot-ids";
/// More remembered ids than this and those of repos no longer found are forgotten.
const MAX_IDS: usize = 4000;

/// `text` as a snapshot field: control characters out, at most `max` characters.
fn snapshot_text(text: &str, max: usize) -> String {
    text.chars()
        .filter(|c| !c.is_control())
        .take(max)
        .collect::<String>()
        .trim()
        .to_owned()
}

fn utc(secs: u64) -> String {
    nu9ve_time::DateTime::fromtimestamp_utc(secs as f64)
        .isoformat()
        .replace("+00:00", "Z")
}

/// One repo of the inventory as nu9ve-projects-v1 §4.2 carries it: only what the card shows. No path, remote URL,
/// file name or diff, and the key and service from the core's `remote_key`, not the inventory's own.
fn snapshot_repo(repo: &Value, id: &str, group: Option<&str>) -> Value {
    let remote = repo["remote"].as_str();
    let found = remote.and_then(nu9ve_projects::remote_key);
    let service = match (remote, &found) {
        (None, _) => "none",
        (Some(_), None) => "local",
        (_, Some(k)) => k.service,
    };
    // The name is the remote's own when there is a key, so a folder renamed on this machine stays here; without
    // one, the folder's name, which is how nüün shows it.
    let name = found
        .as_ref()
        .and_then(|k| k.key.rsplit('/').next())
        .map(str::to_owned)
        .unwrap_or_else(|| repo["name"].as_str().unwrap_or_default().to_owned());
    let name = snapshot_text(&name.replace(['/', '\\'], "-"), 128);
    let count = |k: &str| repo[k].as_u64().unwrap_or(0);
    let error = repo["state"] == "error";
    let (ahead, behind, conflicts) = if error {
        (0, 0, 0)
    } else {
        (count("ahead"), count("behind"), count("conflicts"))
    };
    let changes = if error {
        0
    } else {
        count("staged") + count("unstaged") + count("untracked")
    };
    let state = if error {
        "error"
    } else if service != "none" && conflicts == 0 && repo["upstream"].is_null() {
        // §4.3: no upstream says nothing of ahead and behind, which git leaves out.
        "no_upstream"
    } else {
        nu9ve_projects::derived_state(service, ahead, behind, changes, conflicts)
    };
    let (ahead, behind) = if state == "no_upstream" {
        (0, 0)
    } else {
        (ahead, behind)
    };
    let branch = repo["branch"]
        .as_str()
        .filter(|b| repo["detached"] != true && !b.is_empty())
        .map(|b| snapshot_text(b, 255))
        .filter(|b| !b.is_empty());
    let mut entry = json!({
        "id": id,
        "name": if name.is_empty() { "repo".to_owned() } else { name },
        "service": service,
        "state": state,
        "ahead": ahead, "behind": behind, "changes": changes, "conflicts": conflicts,
    });
    if let Some(k) = found {
        entry["key"] = json!(k.key);
    }
    if let Some(group) = group
        .map(|g| snapshot_text(g, 64))
        .filter(|g| !g.is_empty())
    {
        entry["group"] = json!(group);
    }
    if let Some(branch) = branch {
        entry["branch"] = json!(branch);
    }
    if let Some(at) = repo["last_commit"]["time"].as_u64() {
        let subject = snapshot_text(
            repo["last_commit"]["subject"].as_str().unwrap_or_default(),
            200,
        );
        entry["last_commit"] = json!({"at": utc(at), "subject": subject});
    }
    if let Some(at) = repo["last_fetch"].as_u64() {
        entry["last_fetch"] = json!(utc(at));
    }
    entry
}

/// Each repo's kept id, making one for a repo seen for the first time (saved in the catalog under its lock).
fn snapshot_ids(home: &Path, paths: &[String]) -> Result<Value> {
    let saved = Catalog::open(home)?.get(SNAPSHOT_IDS)?.unwrap_or(json!({}));
    if paths.iter().all(|p| saved[p.as_str()].is_string()) {
        return Ok(saved);
    }
    let _lock = writer_lock(home)?;
    let mut ids = Catalog::open(home)?
        .get(SNAPSHOT_IDS)?
        .and_then(|v| v.as_object().cloned())
        .unwrap_or_default();
    for path in paths {
        if !ids.get(path).is_some_and(Value::is_string) {
            ids.insert(path.clone(), json!(nu9ve_json::uid()?.replace('-', "")));
        }
    }
    if ids.len() > MAX_IDS {
        ids.retain(|p, _| paths.contains(p));
    }
    let ids = Value::Object(ids);
    WritableCatalog::open(home)?.set(SNAPSHOT_IDS, &ids)?;
    Ok(ids)
}

/// `code_projects_snapshot` (P1b, nu9ve-projects-v1): this machine's repos as `nu9ve-projects-snapshot/1`, for the
/// agent to publish when the person turned it on. Read only over the repos and without network: the counts are
/// those of the last fetch. Only the catalog is written, to keep each repo's opaque id. `device` is
/// `{device_id, name}` of device.json; `now` the Unix time it is taken at. The repos go in the order nüün shows
/// them: by group, in the order they were made, then «Sin grupo», each by name. No `media` yet. The snapshot
/// passes the core's validator before it is returned; one that does not is an error, never a half snapshot.
pub fn snapshot(home: &Path, user_home: &Path, device: &Value, now: u64) -> Result<Value> {
    let device_id = device["device_id"].as_str().unwrap_or_default();
    require(
        !device_id.is_empty(),
        "device_unavailable",
        "This machine has no device.json yet",
    )?;
    let found = inventory(home, user_home)?;
    let groups = found["groups"].as_array().cloned().unwrap_or_default();
    let rank = |repo: &Value| {
        groups
            .iter()
            .position(|g| g["id"] == repo["group"])
            .unwrap_or(groups.len())
    };
    let mut repos = found["repos"].as_array().cloned().unwrap_or_default();
    repos.sort_by_cached_key(|r| {
        (
            rank(r),
            r["name"].as_str().unwrap_or_default().to_lowercase(),
            r["path"].as_str().unwrap_or_default().to_owned(),
        )
    });
    repos.truncate(nu9ve_projects::MAX_ENTRIES);
    let paths: Vec<String> = repos
        .iter()
        .map(|r| r["path"].as_str().unwrap_or_default().to_owned())
        .collect();
    let ids = snapshot_ids(home, &paths)?;
    let code: Vec<Value> = repos
        .iter()
        .zip(&paths)
        .map(|(repo, path)| {
            let group = groups
                .iter()
                .find(|g| g["id"] == repo["group"])
                .and_then(|g| g["name"].as_str());
            snapshot_repo(repo, ids[path.as_str()].as_str().unwrap_or_default(), group)
        })
        .collect();
    let document = json!({
        "contract": nu9ve_projects::CONTRACT,
        "device_id": device_id,
        "device_name": snapshot_text(device["name"].as_str().unwrap_or_default(), 64),
        "taken_at": utc(now),
        "code": code,
    });
    let bytes =
        serde_json::to_vec(&document).map_err(|e| Error::new("invalid_snapshot", e.to_string()))?;
    nu9ve_projects::validate(&bytes).map_err(|p| {
        Error::new(
            "invalid_snapshot",
            format!(
                "{} at {}",
                p.code,
                p.at.as_deref().unwrap_or("the document")
            ),
        )
    })?;
    Ok(document)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn branches_only_here_are_named_but_not_the_current_one() {
        let text = "main\u{1f}refs/remotes/origin/main\u{1f}\u{1f}100\n\
                    old\u{1f}refs/remotes/origin/old\u{1f}[gone]\u{1f}50\n\
                    spike\u{1f}\u{1f}\u{1f}70\n\
                    wip\u{1f}\u{1f}\u{1f}90\n";
        let found = parse_local_branches(text, "wip");
        let names: Vec<&str> = found.iter().map(|b| b["name"].as_str().unwrap()).collect();
        assert_eq!(names, ["old", "spike"]);
        assert_eq!(found[0]["why"], "upstream_gone");
        assert_eq!(found[1]["why"], "no_upstream");
        assert_eq!(found[1]["time"], 70);
    }

    #[test]
    fn worktrees_count_the_extra_ones_and_the_prunable() {
        let text = "worktree /r\nHEAD a\nbranch refs/heads/main\n\nworktree /r/.claude/worktrees/x\nHEAD b\n\n\
                    worktree /gone\nHEAD c\nprunable gitdir file points to non-existent location\n";
        assert_eq!(parse_worktrees(text), json!({"extra": 2, "prunable": 1}));
        assert_eq!(
            parse_worktrees("worktree /r\nHEAD a\n"),
            json!({"extra": 0, "prunable": 0})
        );
    }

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

    #[test]
    fn groups_start_empty_and_a_repo_is_in_one_at_most() {
        let (_dir, home, user) = fixture();
        let found = inventory(&home, &user).unwrap();
        assert!(
            found["repos"]
                .as_array()
                .unwrap()
                .iter()
                .all(|r| r["group"].is_null())
        );
        let key = |name: &str| {
            found["repos"]
                .as_array()
                .unwrap()
                .iter()
                .find(|r| r["name"] == name)
                .unwrap()["key"]
                .clone()
        };
        groups(
            &home,
            &json!({"action": "create", "name": "apps", "repos": [key("web"), key("solo")]}),
        )
        .unwrap();
        let list = groups(
            &home,
            &json!({"action": "create", "name": "core", "repos": [key("solo")]}),
        )
        .unwrap();
        assert_eq!(list[0]["repos"], json!([key("web")]));
        assert_eq!(list[1]["id"], "g2");
        groups(
            &home,
            &json!({"action": "assign", "key": key("web-copy"), "group": "g2"}),
        )
        .unwrap();
        groups(
            &home,
            &json!({"action": "rename", "id": "g2", "name": "Núcleo"}),
        )
        .unwrap();
        // Saving the folders keeps the groups.
        settings(&home, &json!({"repos": []})).unwrap();
        let found = inventory(&home, &user).unwrap();
        let group = |name: &str| {
            found["repos"]
                .as_array()
                .unwrap()
                .iter()
                .find(|r| r["name"] == name)
                .unwrap()["group"]
                .clone()
        };
        assert_eq!(
            (group("web"), group("solo"), group("web-copy")),
            (json!("g1"), json!("g2"), json!("g2"))
        );
        assert_eq!(found["groups"][1]["name"], "Núcleo");
        groups(
            &home,
            &json!({"action": "assign", "key": key("web"), "group": null}),
        )
        .unwrap();
        let list = groups(&home, &json!({"action": "delete", "id": "g2"})).unwrap();
        assert_eq!(list, json!([{"id": "g1", "name": "apps", "repos": []}]));
        assert!(groups(&home, &json!({"action": "rename", "id": "g9", "name": "x"})).is_err());
        assert!(groups(&home, &json!({"action": "create", "name": " "})).is_err());
        assert!(groups(&home, &json!({"action": "explode"})).is_err());
    }

    #[test]
    fn a_commit_takes_only_the_picked_paths_and_refuses_secrets() {
        let (_dir, _home, user) = fixture();
        let web = user.join("code/apps/web");
        fs::write(web.join(".gitignore"), "node_modules/\n").unwrap();
        fs::write(web.join("one"), "changed").unwrap();
        fs::write(web.join("with space.txt"), "x").unwrap();
        fs::write(web.join(".env"), "TOKEN=1").unwrap();
        run(&web, &["add", "two"]);
        fs::remove_file(web.join("three")).unwrap();
        let listed = changes(&json!({"path": web})).unwrap();
        let file = |name: &str| {
            listed["files"]
                .as_array()
                .unwrap()
                .iter()
                .find(|f| f["path"] == name)
                .cloned()
        };
        assert_eq!(file("one").unwrap()["unstaged"], true);
        assert_eq!(file("with space.txt").unwrap()["untracked"], true);
        assert_eq!(file(".env").unwrap()["secret_like"], true);
        assert!(file("node_modules/pkg").is_none());
        let refused = super::commit(&json!({"path": web, "message": "x", "files": [".env"]}));
        assert!(refused.is_err());
        assert!(
            super::commit(&json!({"path": web, "message": "x", "files": ["nothing-here"]}))
                .is_err()
        );
        assert!(super::commit(&json!({"path": web, "message": " ", "files": ["one"]})).is_err());
        let before = head(&web);
        let done = super::commit(
            &json!({"path": web, "message": "picked", "files": ["one", "with space.txt", "three"]}),
        )
        .unwrap();
        assert_eq!(done["ok"], true, "{done}");
        assert_ne!(head(&web), before);
        let committed = git(&web, &["show", "--name-only", "--format=%s", "HEAD"]).unwrap();
        assert_eq!(
            committed
                .lines()
                .filter(|l| !l.is_empty())
                .collect::<Vec<_>>(),
            ["picked", "one", "three", "with space.txt"]
        );
        // What was not picked is where it was: .env, .gitignore and the fixture's loose.txt, untracked.
        let left = changes(&json!({"path": web})).unwrap();
        let paths: Vec<&str> = left["files"]
            .as_array()
            .unwrap()
            .iter()
            .map(|f| f["path"].as_str().unwrap())
            .collect();
        assert_eq!(paths, [".env", ".gitignore", "loose.txt"]);
    }

    #[test]
    fn ignoring_adds_one_line_and_only_for_what_git_does_not_track() {
        let (_dir, _home, user) = fixture();
        let web = user.join("code/apps/web");
        // No newline at the end, as many editors leave it.
        fs::write(web.join(".gitignore"), "node_modules/").unwrap();
        fs::create_dir_all(web.join(".tool/deep")).unwrap();
        fs::write(web.join(".tool/deep/state.json"), "{}").unwrap();
        fs::write(web.join("we[i]rd *.txt"), "x").unwrap();
        fs::write(web.join("weird x.txt"), "x").unwrap();
        fs::write(web.join("a.log"), "x").unwrap();
        fs::write(web.join("one"), "changed").unwrap();
        let add = |kind: &str, target: &str| {
            ignore(&json!({"path": web, "kind": kind, "target": target}))
        };
        let listed = |reply: &Value, name: &str| {
            reply["files"]
                .as_array()
                .unwrap()
                .iter()
                .any(|f| f["path"] == name)
        };
        let folder = add("folder", ".tool").unwrap();
        assert_eq!(
            (
                &folder["pattern"],
                &folder["added"],
                &folder["still_listed"]
            ),
            (&json!("/.tool/"), &json!(true), &json!(false))
        );
        assert!(!listed(&folder, ".tool/deep/state.json") && listed(&folder, ".gitignore"));
        // A name with pattern characters ignores that file and no other.
        let file = add("file", "we[i]rd *.txt").unwrap();
        assert_eq!(file["still_listed"], false);
        assert!(!listed(&file, "we[i]rd *.txt") && listed(&file, "weird x.txt"));
        assert_eq!(add("extension", "log").unwrap()["pattern"], "*.log");
        assert_eq!(
            fs::read_to_string(web.join(".gitignore")).unwrap(),
            "node_modules/\n/.tool/\n/we\\[i\\]rd \\*.txt\n*.log\n"
        );
        // Tracked, unknown, or a kind that does not exist: nothing is written.
        for (kind, target) in [("file", "one"), ("folder", "nope"), ("all", "weird x.txt")] {
            assert!(add(kind, target).is_err(), "{kind} {target}");
        }
        // A rule further down brings it back: it is said, and the line is not repeated.
        fs::write(web.join(".gitignore"), "*.txt\n!weird x.txt\n").unwrap();
        let back = add("extension", "txt").unwrap();
        assert_eq!(
            (&back["added"], &back["still_listed"]),
            (&json!(false), &json!(true))
        );
    }

    #[test]
    fn secret_names_are_recognized() {
        for name in [
            ".env",
            "app/.env.local",
            "certs/server.pem",
            "id_ed25519",
            "android/release.keystore",
        ] {
            assert!(secret_like(name), "{name}");
        }
        for name in [".env.example", "env.md", "keys.rs", "README.md"] {
            assert!(!secret_like(name), "{name}");
        }
    }

    const DEVICE: &str = "5577236d-8f1e-4c2b-9a3d-0e1f2a3b4c5d";

    #[test]
    fn the_snapshot_carries_the_card_and_nothing_of_the_disk() {
        let (dir, home, user) = fixture();
        // A remote the core keys and nüün's own `remote_key` did not join with github.com; never fetched.
        let solo = user.join("code/solo");
        run(
            &solo,
            &[
                "remote",
                "add",
                "origin",
                "git@ssh.github.com:Ana/Notas.git",
            ],
        );
        fs::write(solo.join("secreto-local.txt"), "x").unwrap();
        let web_key = inventory(&home, &user).unwrap()["repos"]
            .as_array()
            .unwrap()
            .iter()
            .find(|r| r["name"] == "web")
            .unwrap()["key"]
            .clone();
        groups(
            &home,
            &json!({"action": "create", "name": "Escritura", "repos": [web_key]}),
        )
        .unwrap();
        let device = json!({"device_id": DEVICE, "name": "M1"});
        let taken = snapshot(&home, &user, &device, 1_766_001_600).unwrap();
        let bytes = serde_json::to_vec(&taken).unwrap();
        assert_eq!(nu9ve_projects::snapshot_problem(&bytes), None);
        assert_eq!(taken["contract"], "nu9ve-projects-snapshot/1");
        assert_eq!(taken["device_name"], "M1");
        assert_eq!(taken["taken_at"], "2025-12-17T20:00:00Z");
        assert!(taken.get("media").is_none());
        let code = taken["code"].as_array().unwrap();
        assert_eq!(code.len(), 3);
        // The group first, in the order nüün shows them.
        assert_eq!(code[0]["name"], "web");
        assert_eq!(code[0]["group"], "Escritura");
        assert_eq!(code[0]["service"], "local");
        assert_eq!(code[0]["state"], "ahead");
        assert_eq!(code[0]["changes"], 2);
        assert!(code[0].get("key").is_none());
        assert_eq!(code[0]["last_commit"]["subject"], "three");
        let notas = code.iter().find(|r| r["service"] == "github").unwrap();
        assert_eq!(notas["key"], "github.com/ana/notas");
        assert_eq!(notas["name"], "notas");
        assert_eq!(notas["state"], "no_upstream");
        assert_eq!(notas["changes"], 1);
        let copy = code.iter().find(|r| r["name"] == "web-copy").unwrap();
        assert_eq!(copy["state"], "behind");
        assert!(copy["last_fetch"].as_str().unwrap().ends_with('Z'));
        // Nothing of the disk: no folder, path, remote URL or file name anywhere in the text.
        let text = String::from_utf8(bytes).unwrap();
        let base = dir.path().canonicalize().unwrap();
        for leak in [
            base.to_str().unwrap(),
            "remote.git",
            "/code/",
            "ssh.github.com",
            "Ana/Notas",
            "secreto-local",
            "loose.txt",
            "node_modules",
        ] {
            assert!(!text.contains(leak), "{leak} in {text}");
        }
        for repo in code {
            for field in nu9ve_projects::FORBIDDEN {
                assert!(repo.get(field).is_none());
            }
        }
        // The ids are kept: the same on the next snapshot, one per repo, and none is the path's.
        let again = snapshot(&home, &user, &device, 1_766_001_660).unwrap();
        let ids = |s: &Value| {
            s["code"]
                .as_array()
                .unwrap()
                .iter()
                .map(|r| r["id"].as_str().unwrap().to_owned())
                .collect::<Vec<_>>()
        };
        assert_eq!(ids(&taken), ids(&again));
        assert_eq!(ids(&taken).iter().collect::<BTreeSet<_>>().len(), 3);
        // Without device.json there is no snapshot.
        let none = snapshot(&home, &user, &Value::Null, 0).unwrap_err();
        assert_eq!(none.code, "device_unavailable");
    }

    #[test]
    fn a_repo_that_cannot_be_read_or_is_detached_still_passes() {
        let error = snapshot_repo(
            &json!({"name": "x", "remote": "https://gitlab.com/a/b.git", "state": "error", "ahead": 3}),
            "i1",
            None,
        );
        assert_eq!(error["state"], "error");
        assert_eq!(error["ahead"], 0);
        assert_eq!(error["service"], "gitlab");
        let detached = snapshot_repo(
            &json!({"name": "C:/code/y", "remote": "C:/code/y.git", "state": "clean", "branch": "",
                    "detached": true, "upstream": null}),
            "i2",
            Some("g\u{7}rupo"),
        );
        assert_eq!(detached["service"], "local");
        assert_eq!(detached["state"], "no_upstream");
        assert_eq!(detached["name"], "C:-code-y");
        assert_eq!(detached["group"], "grupo");
        assert!(detached.get("branch").is_none());
        let document = json!({"contract": nu9ve_projects::CONTRACT, "device_id": DEVICE, "device_name": "M4",
                              "taken_at": "2026-12-18T10:00:00Z", "code": [error, detached]});
        assert_eq!(
            nu9ve_projects::snapshot_problem(&serde_json::to_vec(&document).unwrap()),
            None
        );
    }
}
