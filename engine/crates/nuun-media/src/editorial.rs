//! Editorial closeout inventory. Clipper owns its project files and regenerable cleanup.

use crate::catalog::{Catalog, WritableCatalog, writer_lock};
use crate::integrations::{Integrations, invoke_clipper};
use crate::tree::Root;
use nu9ve_json::{Error, Result, require};
use nu9ve_volumes::{EntryKind, fs};
use serde_json::{Value, json};
use std::collections::BTreeSet;
use std::path::Path;
use std::time::Duration;

fn text<'a>(value: &'a Value, key: &str) -> &'a str {
    value[key].as_str().unwrap_or_default()
}

pub(crate) fn folder_files(tree: &Root, scope: &str) -> Result<Vec<String>> {
    let mut files = Vec::new();
    let mut stack = vec![scope.to_owned()];
    while let Some(rel) = stack.pop() {
        let (dir, _) = match tree.parent(&format!("{rel}/x"), false) {
            Ok(found) => found,
            Err(error)
                if fs::python_exception(&error) == Some("FileNotFoundError") && rel == scope =>
            {
                break;
            }
            Err(error) => return Err(error),
        };
        let mut children = std::fs::read_dir(&dir)
            .map_err(|e| fs::io_error(e, &dir))?
            .collect::<std::io::Result<Vec<_>>>()
            .map_err(|e| fs::io_error(e, &dir))?;
        children.sort_by_key(|entry| entry.file_name());
        for child in children {
            let name = child
                .file_name()
                .into_string()
                .map_err(|_| Error::new("unsafe_path", "Path is not valid UTF-8"))?;
            let lower = name.to_ascii_lowercase();
            if name.starts_with('.')
                || [
                    ".fcpbundle",
                    ".fcpcache",
                    ".stalker",
                    ".photoslibrary",
                    ".app",
                ]
                .iter()
                .any(|suffix| lower.ends_with(suffix))
            {
                continue;
            }
            let path = format!("{rel}/{name}");
            match nu9ve_volumes::stamp(&child.path())?.kind {
                EntryKind::Dir => stack.push(path),
                EntryKind::File => files.push(path),
                EntryKind::Link => {
                    return Err(Error::new(
                        "unsafe_file",
                        format!("Enlace en intermedios; se conserva: {path}"),
                    ));
                }
                _ => {
                    return Err(Error::new(
                        "unsafe_file",
                        format!("Archivo especial: {path}"),
                    ));
                }
            }
        }
    }
    Ok(files)
}

pub(crate) fn invoke(home: &Path, catalog: &Catalog, args: &[&str]) -> Result<Value> {
    let command = Integrations::read(catalog)?.clipper_executable()?;
    WritableCatalog::open(home)?.set("clipper-known", &json!(true))?;
    invoke_clipper(&command, args, Duration::from_secs(600), None)
}

fn validate_document(document: &Value, root: &Path) -> Result<()> {
    require(
        document["schema"] == "clipper-regenerable-files/1"
            && document["project_root"] == json!(crate::clipper::realpath(&root.to_string_lossy()))
            && matches!(
                document["project_state"].as_str(),
                Some("active" | "retired")
            )
            && document["inventory_complete"].is_boolean()
            && document["categories"].is_array()
            && document["entries"].is_array()
            && text(document, "digest").chars().count() == 64,
        "clipper_invalid",
        "Lista de regenerables de Clipper desconocida",
    )?;
    let mut ids = BTreeSet::new();
    for category in document["categories"].as_array().into_iter().flatten() {
        let id = text(category, "id");
        require(
            !id.is_empty()
                && category["files"].is_u64()
                && category["bytes"].is_u64()
                && category["default_selected"].is_boolean()
                && ids.insert(id),
            "clipper_invalid",
            "Categoría de regenerables incompleta",
        )?;
    }
    for entry in document["entries"].as_array().into_iter().flatten() {
        require(
            Path::new(text(entry, "path")).is_absolute()
                && ids.contains(text(entry, "category"))
                && entry["bytes"].is_u64()
                && entry["hardlink_duplicate"].is_boolean()
                && ["device", "inode", "size", "mtime_ns", "ctime_ns"]
                    .iter()
                    .all(|k| entry["stamp"][*k].is_u64()),
            "clipper_invalid",
            "Entrada de regenerables incompleta",
        )?;
    }
    Ok(())
}

pub(crate) fn regenerables(
    home: &Path,
    catalog: &Catalog,
    source: &Path,
    roots: &[std::path::PathBuf],
) -> (Vec<Value>, Vec<String>) {
    let mut groups = Vec::new();
    let mut notes = Vec::new();
    for root in roots {
        let rel = root.strip_prefix(source).unwrap_or(root).to_string_lossy();
        let document = invoke(home, catalog, &["cleanup-plan", &root.to_string_lossy()]).and_then(
            |document| {
                validate_document(&document, root)?;
                Ok(document)
            },
        );
        let document = match document {
            Ok(document) => document,
            Err(error) => {
                notes.push(format!(
                    "{rel}: Clipper no dio su lista de regenerables; se conserva todo ({})",
                    error.message
                ));
                continue;
            }
        };
        if document["inventory_complete"] != true {
            notes.push(format!(
                "{rel}: el inventario de Clipper está incompleto; se conserva todo"
            ));
            continue;
        }
        let mut categories = Vec::new();
        for category in document["categories"].as_array().into_iter().flatten() {
            if category["default_selected"] == true {
                categories.push(category);
            } else {
                let label = category["label"]
                    .as_str()
                    .filter(|label| !label.is_empty())
                    .unwrap_or_else(|| text(category, "id"));
                notes.push(format!(
                    "{rel}: {label} ({} archivos) se conserva; Clipper no lo preselecciona",
                    category["files"]
                ));
            }
        }
        if categories.is_empty() {
            continue;
        }
        let entries: Vec<_> = document["entries"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|entry| {
                categories
                    .iter()
                    .any(|category| category["id"] == entry["category"])
            })
            .collect();
        let count = |field: &str| {
            categories
                .iter()
                .filter_map(|category| category[field].as_u64())
                .sum::<u64>()
        };
        groups.push(json!({"editor": rel, "project_root": document["project_root"], "project_state": document["project_state"],
            "digest": document["digest"], "categories": categories, "entries": entries,
            "files": count("files"), "bytes": count("bytes"), "document": document}));
    }
    (groups, notes)
}

pub(crate) fn cleanup(home: &Path, plan: &mut Value) -> Result<()> {
    let Some(groups) = plan["clipper_regenerable"]
        .as_array()
        .filter(|groups| !groups.is_empty())
    else {
        return Ok(());
    };
    let _lock = writer_lock(home)?;
    let catalog = Catalog::open(home)?;
    let key = format!("release:{}", text(plan, "id"));
    let mut stored = catalog
        .get(&key)?
        .ok_or_else(|| Error::new("invalid_plan", "Missing completed closeout"))?;
    require(
        stored["state"] == "completed" && stored["digest"] == plan["digest"],
        "plan_changed",
        "Use the recorded reviewed release plan",
    )?;
    let writer = WritableCatalog::open(home)?;
    for (index, group) in groups.iter().enumerate() {
        let root = text(group, "project_root");
        if stored["clipper_cleaned"]
            .get(root)
            .is_some_and(|ack| ack["error"].is_null())
        {
            continue;
        }
        let result = (|| {
            let name = format!("clipper-cleanup/{}-{index}.json", text(plan, "id"));
            let tree = Root::open(home)?;
            let path = tree.path.join(&name);
            tree.write_json(&name, &group["document"])?;
            let digest = text(group, "digest");
            let path = path.to_string_lossy();
            let mut args = vec!["cleanup", "--plan", &path, "--digest", digest];
            let mut categories: Vec<_> = group["categories"]
                .as_array()
                .into_iter()
                .flatten()
                .map(|category| text(category, "id"))
                .collect();
            for category in &categories {
                args.extend(["--category", category]);
            }
            categories.sort_unstable();
            let ack = invoke(home, &catalog, &args)?;
            let mut returned: Vec<_> = ack["categories"]
                .as_array()
                .into_iter()
                .flatten()
                .map(|id| id.as_str().unwrap_or_default())
                .collect();
            returned.sort_unstable();
            let skipped = ack["skipped"].as_array();
            require(
                ack["schema"] == "clipper-regenerable-cleanup/1"
                    && ack["plan_digest"] == digest
                    && ack["deleted_files"].is_u64()
                    && ack["deleted_bytes"].is_u64()
                    && skipped.is_some()
                    && returned == categories,
                "clipper_ack_invalid",
                "Clipper no confirmó el borrado de sus regenerables",
            )?;
            let skipped = skipped.unwrap();
            Ok(
                json!({"deleted_files": ack["deleted_files"], "deleted_bytes": ack["deleted_bytes"],
                "skipped": skipped.iter().take(200).collect::<Vec<_>>(), "skipped_count": skipped.len(), "at": nu9ve_time::now_utc()}),
            )
        })();
        stored["clipper_cleaned"][root] = result.unwrap_or_else(|error: Error| json!({
            "error": error.message, "deleted_files": 0, "deleted_bytes": 0, "skipped": [], "at": nu9ve_time::now_utc()
        }));
        writer.set(&key, &stored)?;
    }
    *plan = stored;
    Ok(())
}

/// Preview the public editor-only retirement and the snapshot nüün must verify before invoking it.
pub(crate) fn retirement_plans(
    home: &Path,
    catalog: &Catalog,
    work: &Value,
    roots: &[std::path::PathBuf],
    trash: bool,
) -> Result<Vec<Value>> {
    let origin = Root::open(Path::new(text(work, "root")))?;
    let mut plans = Vec::new();
    for root in roots {
        let marker = root.join("clipper-project.json");
        let source = marker
            .strip_prefix(&origin.path)
            .ok()
            .and_then(Path::to_str)
            .ok_or_else(|| {
                Error::new(
                    "unsafe_path",
                    "El manifiesto de Clipper está fuera del disco de trabajo",
                )
            })?;
        let Some((sha, stamp)) = crate::release::checked_hash(&origin, source)? else {
            continue;
        };
        let document = invoke(home, catalog, &["retire-plan", &root.to_string_lossy()])?;
        require(
            document["schema"] == "clipper-project-retirement/1"
                && document["action"] == "retire_editor_only"
                && document["project_root"]
                    == json!(crate::clipper::realpath(&root.to_string_lossy()))
                && document["manifest_sha256"] == sha
                && crate::captures::python_uuid(text(&document, "operation_id")).is_some()
                && is_sha(text(&document, "digest")),
            "clipper_invalid",
            "Clipper no devolvió un retiro válido para el editable revisado",
        )?;
        let operation = text(&document, "operation_id");
        let destination = format!("004_datos/clipper/proyectos/{operation}/clipper-project.json");
        let mut entry = json!({"source":source,"sha256":sha,"stamp":stamp,"destination":destination,"document":document});
        #[cfg(target_os = "macos")]
        if trash {
            let folder = root
                .parent()
                .filter(|_| root.file_name().is_some_and(|name| name == "clipper"))
                .and_then(|parent| parent.strip_prefix(&origin.path).ok())
                .and_then(Path::to_str)
                .ok_or_else(|| {
                    Error::new(
                        "unsafe_path",
                        "La carpeta editorial no tiene un límite reconocible",
                    )
                })?;
            entry["trash"] = review_trash_tree(&origin, folder)?;
        }
        #[cfg(not(target_os = "macos"))]
        let _ = (&mut entry, trash);
        plans.push(entry);
    }
    Ok(plans)
}

fn is_sha(value: &str) -> bool {
    value.len() == 64 && value.bytes().all(|byte| byte.is_ascii_hexdigit())
}

/// Called before taking the shared release guard. Clipper takes that guard itself when retiring.
pub(crate) fn retire(
    home: &Path,
    backend: &dyn crate::volumes::Backend,
    plan: &Value,
) -> Result<()> {
    let _operation = crate::catalog::operation_lock(
        home,
        "editorial-retire.lock",
        "job_busy",
        "Ya hay un retiro editorial activo",
    )?;
    let catalog = Catalog::open(home)?;
    let work = catalog.volume(text(plan, "work_id"))?;
    let archive = catalog.volume(text(plan, "archive_id"))?;
    let source = Root::open(Path::new(text(&work, "root")))?;
    let target = Root::open(Path::new(text(&archive, "root")))?;
    for (index, item) in plan["clipper_retirements"]
        .as_array()
        .into_iter()
        .flatten()
        .enumerate()
    {
        crate::volumes::check(backend, &work)?;
        crate::volumes::check(backend, &archive)?;
        let expected = text(item, "sha256");
        let from = text(item, "source");
        let to = text(item, "destination");
        let writer = WritableCatalog::open(home)?;
        if crate::release::checked_hash(&target, to)?.is_none() {
            let _lock = writer_lock(home)?;
            crate::transfer::Transfer::new(home, &writer, backend, &|_, _| Ok(())).copy_many(
                &source,
                from,
                &[crate::transfer::Target {
                    root: &target,
                    rel: to.to_owned(),
                    record: &archive,
                }],
                Some(expected),
                Some(&item["stamp"]),
            )?;
        }
        require(
            crate::release::checked_hash(&target, to)?.is_some_and(|(sha, _)| sha == expected),
            "checksum_mismatch",
            "El snapshot editorial necesita una copia verificada antes del retiro",
        )?;
        let document = &item["document"];
        let key = format!("closure-retired:{}:{index}", text(plan, "id"));
        if catalog.get(&key)?.is_some() {
            continue;
        }
        let local = Root::open(home)?;
        let name = format!("clipper-cleanup/{}-retire-{index}.json", text(plan, "id"));
        local.write_json(&name, document)?;
        let file = local.path.join(name);
        let ack = invoke(
            home,
            &catalog,
            &[
                "retire",
                "--plan",
                &file.to_string_lossy(),
                "--digest",
                text(document, "digest"),
            ],
        )?;
        require(
            ack["schema"] == document["schema"]
                && ack["status"] == "retired"
                && ack["operation_id"] == document["operation_id"]
                && ack["project_root"] == document["project_root"]
                && ack["digest"] == document["digest"],
            "clipper_ack_invalid",
            "Clipper no confirmó el retiro de la revisión aprobada",
        )?;
        let _lock = writer_lock(home)?;
        writer.set(&key, &json!({"receipt":ack,"archive":to,"sha256":expected}))?;
    }
    Ok(())
}

#[cfg(target_os = "macos")]
fn review_trash_tree(tree: &Root, folder: &str) -> Result<Value> {
    let (root, _) = tree.parent(&format!("{folder}/x"), false)?;
    let inode = nu9ve_volumes::stamp(&root)?.inode;
    let mut pending = vec![folder.to_owned()];
    let mut entries = serde_json::Map::new();
    let mut bytes = 0;
    while let Some(rel) = pending.pop() {
        let (dir, _) = tree.parent(&format!("{rel}/x"), false)?;
        for child in std::fs::read_dir(&dir).map_err(|error| fs::io_error(error, &dir))? {
            let child = child.map_err(|error| fs::io_error(error, &dir))?;
            let name = child
                .file_name()
                .into_string()
                .map_err(|_| Error::new("unsafe_path", "Nombre editorial no válido"))?;
            require(
                (rel != folder || ["clipper", "renders", ".DS_Store"].contains(&name.as_str()))
                    && ![".fcpbundle", ".fcpcache", ".photoslibrary", ".stalker"]
                        .iter()
                        .any(|suffix| name.to_ascii_lowercase().ends_with(suffix)),
                "editor_folder_protected",
                format!("Se conserva {folder}: contenido ajeno al retiro en {name}"),
            )?;
            let path = format!("{rel}/{name}");
            crate::rules::relative(&path)?;
            let stamp = nu9ve_volumes::stamp(&child.path())?;
            match stamp.kind {
                EntryKind::Dir => {
                    pending.push(path.clone());
                    entries.insert(path, json!({"directory": true, "inode": stamp.inode}));
                }
                EntryKind::File => {
                    bytes += stamp.size;
                    entries.insert(path, crate::tree::stamp_json(&stamp));
                }
                _ => {
                    return Err(Error::new(
                        "unsafe_path",
                        format!(
                            "Se conserva la carpeta editorial: {path} no es un archivo regular"
                        ),
                    ));
                }
            }
        }
    }
    Ok(json!({"folder":folder,"inode":inode,"entries":entries,"bytes":bytes}))
}

#[cfg(target_os = "macos")]
pub(crate) fn trash_retired_folders(
    home: &Path,
    backend: &dyn crate::volumes::Backend,
    plan: &mut Value,
    guard: &crate::clipper_release::Guard,
) -> Result<()> {
    use std::os::unix::fs::MetadataExt;
    let _lock = writer_lock(home)?;
    let writer = WritableCatalog::open(home)?;
    let work = writer.volume(text(plan, "work_id"))?;
    let archive = writer.volume(text(plan, "archive_id"))?;
    crate::volumes::check(backend, &work)?;
    crate::volumes::check(backend, &archive)?;
    let source = Root::open(Path::new(text(&work, "root")))?;
    let target = Root::open(Path::new(text(&archive, "root")))?;
    crate::closeout::verify_finals_by_stamp(&Catalog::open(home)?, &target, &source, plan)?;
    let device = std::fs::metadata(&source.path)
        .map_err(|e| fs::io_error(e, &source.path))?
        .dev();
    let mut moved = Vec::new();
    for (index, item) in plan["clipper_retirements"]
        .as_array()
        .into_iter()
        .flatten()
        .enumerate()
    {
        let reviewed = &item["trash"];
        if reviewed.is_null() {
            continue;
        }
        let id = text(plan, "id");
        let folder = text(reviewed, "folder");
        let key = format!("closure-folder-trash:{id}:{index}");
        if let Some(receipt) = writer
            .get(&key)?
            .filter(|record| record["state"] == "trashed")
        {
            moved.push(receipt);
            continue;
        }
        require(
            plan["clipper_cleaned"][text(&item["document"], "project_root")]["error"].is_null(),
            "dependencies_blocked",
            "Clipper dejó pendiente su limpieza; se conserva la carpeta editorial",
        )?;
        // SAFETY: getuid has no arguments or memory effects.
        let to = format!(".Trashes/{}/nuun-{}-{index}", unsafe { libc::getuid() }, id);
        let inode = reviewed["inode"].as_u64();
        let archived = text(item, "destination");
        require(
            crate::release::checked_hash(&target, archived)?
                .is_some_and(|(sha, _)| sha == item["sha256"]),
            "checksum_mismatch",
            "El snapshot editorial de MEDIA cambió",
        )?;
        require(
            writer
                .get(&format!("closure-retired:{id}:{index}"))?
                .is_some(),
            "dependencies_blocked",
            "Falta la confirmación de retiro editorial de Clipper",
        )?;
        if writer.get(&key)?.is_some() && fs::stamp_opt(&source.path.join(folder))?.is_none() {
            let (parent, name) =
                crate::collection_release::trash_parent(&source, &to, device, false)?;
            require(
                fs::stamp_opt(&parent.join(name))?
                    .is_some_and(|s| s.kind == EntryKind::Dir && Some(s.inode) == inode),
                "source_changed",
                "No se encuentra la carpeta editorial retirada en la Papelera",
            )?;
        } else {
            let actual = review_trash_tree(&source, folder)?;
            let (editor, _) = text(item, "source")
                .rsplit_once('/')
                .ok_or_else(|| Error::new("invalid_plan", "Falta la ruta editorial"))?;
            let marker = format!("{editor}/clipper-retired-project.json");
            require(
                actual["inode"] == reviewed["inode"]
                    && crate::release::checked_hash(&source, &marker)?
                        .is_some_and(|(sha, _)| sha == item["sha256"]),
                "source_changed",
                "La carpeta editorial cambió tras revisar",
            )?;
            let entries = actual["entries"]
                .as_object()
                .ok_or_else(|| Error::new("invalid_plan", "Falta el inventario editorial"))?;
            require(
                entries.iter().all(|(path, stamp)| {
                    path == &marker || reviewed["entries"].get(path) == Some(stamp)
                }),
                "source_changed",
                "Aparecieron archivos nuevos o modificados en la carpeta editorial; se conserva",
            )?;
            let paths: Vec<_> = entries
                .keys()
                .map(|path| (source.path.join(path).to_string_lossy().into_owned(), None))
                .collect();
            let deps = guard.inspect(&paths)?;
            require(
                deps["blockers"].as_array().is_some_and(Vec::is_empty)
                    && deps["relinks"].as_array().is_some_and(Vec::is_empty),
                "dependencies_blocked",
                "Otra edición todavía usa la carpeta; se conserva",
            )?;
            crate::collection_release::trash_parent(&source, &to, device, true)?;
            require(
                review_trash_tree(&source, folder)? == actual,
                "source_changed",
                "La carpeta editorial cambió al comprobar sus dependencias; se conserva",
            )?;
            writer.set(&key, &json!({"state":"intent","path":to}))?;
            source.rename_into_trash(folder, &to)?;
        }
        let receipt = json!({"state":"trashed","source":folder,"path":to});
        writer.set(&key, &receipt)?;
        moved.push(receipt);
    }
    plan["clipper_trashed"] = json!(moved);
    Ok(())
}
