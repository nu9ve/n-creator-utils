//! `nuun-engine save`: the human save flow of `media/save.py`, on the engine's own methods (F5 g, 2026-11-29).
//!
//! Plan → review in the terminal → apply, with the same arguments, prompts and confirmations as Python:
//! `save FUENTE PAIS PROYECTO` or `save FUENTE --project P [--country C]`. Every guarantee is the engine's
//! (`plan`, `apply`): this file only gathers the request, prints the plan and asks. Differences from Python:
//! `save all` takes the cards the app sees (`source_cards`), not the names in `config.local.json`; and the
//! preview lines are compact JSON.

use super::{Engine, Mode};
use serde_json::{Map, Value, json};
use std::io::{self, BufRead, IsTerminal, Write};
use std::path::{Path, PathBuf};

const USAGE: &str = "usage: nuun-engine save [-h] [--state-dir STATE_DIR] [--archive ARCHIVE] [--work WORK] \
[--project PROJECT] [--profile PROFILE] [--country COUNTRY] [--city CITY] [--assignments ASSIGNMENTS] \
[--camera CAMERA] [--source-kind {card,stalker,delivery}] [--keep-source] [--archive-only] \
[--confirm-archive-only] [--no-work] [--work-decision {pending,skipped}] [--dry-run] [--yes] \
source [PAIS PROYECTO ...]";

const HELP: &str = "Planear, verificar y liberar SD. Atajo: save FUENTE PAIS PROYECTO; motor histórico: legacy-save.

positional arguments:
  source                raíz de SD, carpeta de capturas o all
  PAIS PROYECTO         atajo de --country y --project (no ciudad)

options:
  --no-work             sólo archivo, sin copia de trabajo ni pendiente; requiere confirmación archive-only
  --dry-run             imprime el plan sin cambiar nada
  --yes                 aplicar plan estándar sin prompt; archive-only requiere confirmación propia";

#[derive(Default, Debug, PartialEq)]
struct Args {
    source: String,
    state_dir: Option<PathBuf>,
    archive: Option<String>,
    work: Option<String>,
    project: Option<String>,
    profile: Option<String>,
    country: Option<String>,
    city: Option<String>,
    assignments: Option<String>,
    camera: Option<String>,
    source_kind: String,
    keep_source: bool,
    archive_only: bool,
    confirm_archive_only: bool,
    no_work: bool,
    work_decision: String,
    dry_run: bool,
    yes: bool,
}

/// argparse's rules for `media/save.py`; `Err` is the message after `error:` (exit 2).
fn parse(argv: &[String]) -> std::result::Result<Option<Args>, String> {
    let mut args = Args {
        source_kind: "card".into(),
        ..Args::default()
    };
    let mut positional = Vec::new();
    let mut work_decision = None;
    let mut i = 0;
    while i < argv.len() {
        let arg = argv[i].as_str();
        let (flag, inline) = match arg.split_once('=') {
            Some((f, v)) if f.starts_with("--") => (f, Some(v.to_owned())),
            _ => (arg, None),
        };
        let mut value = |name: &str| -> std::result::Result<String, String> {
            if let Some(v) = inline.clone() {
                return Ok(v);
            }
            i += 1;
            argv.get(i)
                .cloned()
                .ok_or_else(|| format!("argument {name}: expected one argument"))
        };
        match flag {
            "-h" | "--help" => return Ok(None),
            "--state-dir" => args.state_dir = Some(PathBuf::from(value(flag)?)),
            "--archive" => args.archive = Some(value(flag)?),
            "--work" => args.work = Some(value(flag)?),
            "--project" => args.project = Some(value(flag)?),
            "--profile" => args.profile = Some(value(flag)?),
            "--country" => args.country = Some(value(flag)?),
            "--city" => args.city = Some(value(flag)?),
            "--assignments" => args.assignments = Some(value(flag)?),
            "--camera" => args.camera = Some(value(flag)?),
            "--source-kind" => {
                let kind = value(flag)?;
                if !["card", "stalker", "delivery"].contains(&kind.as_str()) {
                    return Err(format!(
                        "argument --source-kind: invalid choice: '{kind}' (choose from 'card', 'stalker', 'delivery')"
                    ));
                }
                args.source_kind = kind;
            }
            "--work-decision" => {
                let decision = value(flag)?;
                if !["pending", "skipped"].contains(&decision.as_str()) {
                    return Err(format!(
                        "argument --work-decision: invalid choice: '{decision}' (choose from 'pending', 'skipped')"
                    ));
                }
                work_decision = Some(decision);
            }
            "--keep-source" => args.keep_source = true,
            "--archive-only" => args.archive_only = true,
            "--confirm-archive-only" => args.confirm_archive_only = true,
            "--no-work" => args.no_work = true,
            "--dry-run" => args.dry_run = true,
            "--yes" => args.yes = true,
            _ if arg.starts_with('-') && arg.len() > 1 => {
                return Err(format!("unrecognized arguments: {arg}"));
            }
            _ => positional.push(arg.to_owned()),
        }
        i += 1;
    }
    let Some((source, tags)) = positional.split_first() else {
        return Err("the following arguments are required: source".into());
    };
    args.source = source.clone();
    if !tags.is_empty() {
        if tags.len() != 2 || args.country.is_some() || args.project.is_some() {
            return Err("Usa FUENTE PAIS PROYECTO o FUENTE --country PAIS --project PROYECTO, sin mezclarlos. Ciudad: --city.".into());
        }
        args.country = Some(tags[0].clone());
        args.project = Some(tags[1].clone());
    }
    if args.no_work {
        if args.work.is_some() || work_decision.as_deref() == Some("pending") {
            return Err("--no-work no admite --work ni --work-decision pending".into());
        }
        args.archive_only = true;
        work_decision = Some("skipped".into());
    }
    args.work_decision = work_decision.unwrap_or_else(|| "pending".into());
    Ok(Some(args))
}

/// A failure the way `nu9ve.py` logs a `MediaError`: `code: message` on stderr, exit 1.
struct Stop(String, String);

type Step<T> = std::result::Result<T, Stop>;

fn stop(code: &str, message: &str) -> Stop {
    Stop(code.into(), message.into())
}

fn need(ok: bool, code: &str, message: &str) -> Step<()> {
    if ok { Ok(()) } else { Err(stop(code, message)) }
}

fn call(engine: &Engine, method: &str, params: Value) -> Step<Value> {
    engine
        .dispatch(method, &params, Mode::Once)
        .map_err(|failure| Stop(failure.error.code, failure.error.message))
}

fn ask(prompt: &str) -> String {
    print!("{prompt}");
    let _ = io::stdout().flush();
    let mut line = String::new();
    let _ = io::stdin().lock().read_line(&mut line);
    line.trim().to_owned()
}

fn text(value: &Value) -> Option<String> {
    value.as_str().filter(|s| !s.is_empty()).map(str::to_owned)
}

/// The one registered volume with this role, as Python picks it when there is no default.
fn only_with_role(volumes: &[Value], role: &str) -> Option<String> {
    let found: Vec<&Value> = volumes.iter().filter(|v| v["role"] == role).collect();
    match found.as_slice() {
        [one] => text(&one["id"]),
        _ => None,
    }
}

fn absolute(source: &str) -> String {
    let expanded = match source.strip_prefix('~') {
        Some(rest) if rest.is_empty() || rest.starts_with('/') => nuun_media::catalog::user_home()
            .map_or_else(
                || PathBuf::from(source),
                |home| {
                    let mut path = home.into_os_string();
                    path.push(rest);
                    PathBuf::from(path)
                },
            ),
        _ => PathBuf::from(source),
    };
    std::path::absolute(&expanded)
        .unwrap_or(expanded)
        .display()
        .to_string()
}

fn cleanup_line(plan: &Value) -> &'static str {
    if plan["cleanup_profile"] == "camera_action_required" {
        "Liberación en cámara pendiente"
    } else if plan["cleanup_profile"] == "sony_clips_then_format" && plan["cleanup"] == true {
        "Borrar clips tras verificar; luego formatear en cámara"
    } else if plan["cleanup"] == true {
        "Limpiar SD tras verificar"
    } else {
        "Conservar origen"
    }
}

fn run(args: Args) -> Step<()> {
    let interactive = io::stdin().is_terminal();
    let engine = Engine {
        state_dir: args.state_dir.clone(),
    };
    let defaults = call(&engine, "defaults", json!({}))?;
    let volumes = call(&engine, "volumes", json!({}))?;
    let volumes = volumes.as_array().cloned().unwrap_or_default();
    let archive = args
        .archive
        .clone()
        .or_else(|| text(&defaults["archive"]))
        .or_else(|| only_with_role(&volumes, "archive"));
    let archive = archive.ok_or_else(|| {
        stop(
            "archive_required",
            "Register/select an archive volume with nu9ve media volumes register",
        )
    })?;
    let work = args
        .work
        .clone()
        .or_else(|| text(&defaults["work"]))
        .or_else(|| only_with_role(&volumes, "work"));
    let mut project = args
        .project
        .clone()
        .or_else(|| text(&defaults["project"]))
        .unwrap_or_default();
    if project.is_empty() && interactive && !args.dry_run {
        project = ask("Proyecto: ");
    }
    need(
        !project.is_empty(),
        "project_required",
        "Choose --project; country/city are separate flags",
    )?;
    let (mut archive_only, mut confirmed) = (args.archive_only, args.confirm_archive_only);
    let work_online = match &work {
        Some(id) if !archive_only => volumes
            .iter()
            .any(|v| v["id"] == id.as_str() && v["online"] == true),
        _ => false,
    };
    if ((archive_only && !confirmed) || (!archive_only && !work_online))
        && interactive
        && !args.dry_run
    {
        println!(
            "Sólo se respaldará en el archivo seleccionado; la SD se puede liberar tras verificar el respaldo."
        );
        println!(
            "Trabajo: {}",
            if args.work_decision == "skipped" {
                "omitido deliberadamente"
            } else {
                "pendiente de entrega al SSD"
            }
        );
        confirmed = ask("Escribe SOLO MEDIA para confirmar esta operación: ") == "SOLO MEDIA";
        need(
            confirmed,
            "confirmation_required",
            "Archive-only was not confirmed",
        )?;
        archive_only = true;
    }
    let sources: Vec<String> = if args.source == "all" {
        call(&engine, "source_cards", json!({}))?
            .as_array()
            .map(|cards| cards.iter().filter_map(|c| text(&c["path"])).collect())
            .unwrap_or_default()
    } else {
        vec![absolute(&args.source)]
    };
    need(
        !sources.is_empty(),
        "no_cards",
        "No eligible card is connected",
    )?;
    let assignments = match &args.assignments {
        Some(path) => {
            let raw = std::fs::read(Path::new(path))
                .map_err(|e| stop("invalid_json", &format!("{path}: {e}")))?;
            Some(
                serde_json::from_slice::<Value>(&raw)
                    .map_err(|e| stop("invalid_json", &format!("{path}: {e}")))?,
            )
        }
        None => None,
    };
    let mut plans = Vec::new();
    for source in &sources {
        let mut request = Map::new();
        request.insert("source".into(), json!(source));
        request.insert("archive".into(), json!(archive));
        if let (Some(work), false) = (&work, args.no_work) {
            request.insert("work".into(), json!(work));
        }
        request.insert("project".into(), json!(project));
        for (key, value) in [
            ("profile", &args.profile),
            ("country", &args.country),
            ("city", &args.city),
            ("camera", &args.camera),
        ] {
            if let Some(value) = value {
                request.insert(key.into(), json!(value));
            }
        }
        request.insert("archive_only".into(), json!(archive_only));
        request.insert("confirm_archive_only".into(), json!(confirmed));
        request.insert("work_decision".into(), json!(args.work_decision));
        request.insert(
            "cleanup".into(),
            json!(!args.keep_source && args.source_kind == "card"),
        );
        if let Some(assignments) = &assignments {
            request.insert("assignments".into(), assignments.clone());
        }
        request.insert("source_kind".into(), json!(args.source_kind));
        plans.push(call(&engine, "plan", Value::Object(request))?);
    }
    if args.dry_run {
        let shown = if plans.len() == 1 {
            plans[0].clone()
        } else {
            Value::Array(plans)
        };
        println!(
            "{}",
            serde_json::to_string_pretty(&shown).unwrap_or_default()
        );
        return Ok(());
    }
    for plan in &plans {
        let files = plan["files"].as_array().map_or(&[][..], Vec::as_slice);
        let size: f64 = files
            .iter()
            .map(|f| f["stamp"]["size"].as_f64().unwrap_or(0.0))
            .sum();
        println!(
            "{}: {} archivos, {:.2} GB, {}. {}",
            plan["source"].as_str().unwrap_or_default(),
            files.len(),
            size / 1e9,
            if plan["work_id"].is_null() {
                "sólo archivo confirmado"
            } else {
                "archivo + trabajo"
            },
            cleanup_line(plan)
        );
        println!(
            "Trabajo: {}",
            plan["work_delivery_status"].as_str().unwrap_or_default()
        );
        for unit in plan["preview"].as_array().map_or(&[][..], Vec::as_slice) {
            println!("{unit}");
        }
    }
    if !args.yes {
        need(
            interactive,
            "confirmation_required",
            "Review with --dry-run, then use apply with digest or save --yes",
        )?;
        need(
            ask("Escribe GUARDAR para ejecutar estos planes: ") == "GUARDAR",
            "cancelled",
            "No files changed",
        )?;
    }
    for plan in &plans {
        let result = call(
            &engine,
            "apply",
            json!({"plan": plan, "digest": plan["digest"]}),
        )?;
        println!(
            "{}",
            json!({"job_id": plan["id"], "state": result["state"]})
        );
    }
    let last = plans.last().cloned().unwrap_or_default();
    let field = |value: &Value| json!(value.as_str().unwrap_or_default());
    call(
        &engine,
        "defaults",
        json!({"project": project, "profile": field(&last["units"][0]["profile"]),
            "country": field(&last["country"]), "city": field(&last["city"]),
            "archive": archive, "work": work.unwrap_or_default()}),
    )?;
    Ok(())
}

/// `nuun-engine save …`: 0 when done (or after `--dry-run`), 1 on a refusal, 2 on a usage error.
pub(crate) fn save_cli(argv: &[String]) -> i32 {
    let args = match parse(argv) {
        Ok(Some(args)) => args,
        Ok(None) => {
            println!("{USAGE}\n\n{HELP}");
            return 0;
        }
        Err(message) => {
            eprintln!("{USAGE}\nnuun-engine save: error: {message}");
            return 2;
        }
    };
    match run(args) {
        Ok(()) => 0,
        Err(Stop(code, message)) => {
            eprintln!("nuun-engine save: {code}: {message}");
            1
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn argv(line: &str) -> Vec<String> {
        line.split_whitespace().map(str::to_owned).collect()
    }

    #[test]
    fn the_shorthand_is_country_then_project() {
        let args = parse(&argv("/Volumes/CARD mx terra")).unwrap().unwrap();
        assert_eq!(
            (args.country.as_deref(), args.project.as_deref()),
            (Some("mx"), Some("terra"))
        );
        assert_eq!(
            (args.source_kind.as_str(), args.work_decision.as_str()),
            ("card", "pending")
        );
    }

    #[test]
    fn usage_errors_are_the_ones_python_gives() {
        assert!(
            parse(&argv("/c mx"))
                .unwrap_err()
                .starts_with("Usa FUENTE PAIS PROYECTO")
        );
        assert!(
            parse(&argv("/c mx terra --project other"))
                .unwrap_err()
                .starts_with("Usa FUENTE")
        );
        assert!(
            parse(&argv("/c --no-work --work EDICION"))
                .unwrap_err()
                .starts_with("--no-work")
        );
        assert!(
            parse(&argv("/c --source-kind drone"))
                .unwrap_err()
                .contains("invalid choice")
        );
        assert!(
            parse(&argv("--yes"))
                .unwrap_err()
                .contains("required: source")
        );
        assert!(
            parse(&argv("/c --bogus"))
                .unwrap_err()
                .contains("unrecognized")
        );
        assert_eq!(parse(&argv("--help")).unwrap(), None);
    }

    #[test]
    fn no_work_is_a_confirmed_skip() {
        let args = parse(&argv("/c --project p --no-work --state-dir=/tmp/x"))
            .unwrap()
            .unwrap();
        assert!(args.archive_only && args.no_work);
        assert_eq!(args.work_decision, "skipped");
        assert_eq!(args.state_dir, Some(PathBuf::from("/tmp/x")));
    }

    #[test]
    fn cleanup_lines_follow_the_plan() {
        assert_eq!(
            cleanup_line(&json!({"cleanup_profile": "camera_action_required", "cleanup": true})),
            "Liberación en cámara pendiente"
        );
        assert_eq!(
            cleanup_line(&json!({"cleanup_profile": "sony_clips_then_format", "cleanup": true})),
            "Borrar clips tras verificar; luego formatear en cámara"
        );
        assert_eq!(
            cleanup_line(&json!({"cleanup_profile": "files", "cleanup": true})),
            "Limpiar SD tras verificar"
        );
        assert_eq!(
            cleanup_line(&json!({"cleanup_profile": "files", "cleanup": false})),
            "Conservar origen"
        );
    }
}
