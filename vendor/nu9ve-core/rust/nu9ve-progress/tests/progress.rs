//! nu9ve-progress against data/action-examples-v1.json (written by scripts/action-examples.py) and the
//! rules of docs/actions-next.md §6.

use nu9ve_progress::{
    End, Heartbeat, Measure, Progress, Start, Store, Throttle, abandoned, apply, close_abandoned,
    expired, finish, fraction, instant_seconds, may_start, open, problem, step_problem, utc_at,
    valid_id, valid_stage,
};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::io;
use std::path::Path;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

const PID: &str = "ingreso-2026-11-26-1";

fn examples() -> Value {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../data/action-examples-v1.json");
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

fn parsed(text: &Value) -> Value {
    serde_json::from_str(text.as_str().unwrap()).unwrap()
}

#[test]
fn valid_and_invalid_records_match_the_examples() {
    let examples = examples();
    for case in examples["valid"].as_array().unwrap() {
        assert_eq!(
            problem(&parsed(&case["record"]), PID),
            None,
            "{}",
            case["name"]
        );
    }
    let invalid = examples["invalid"].as_array().unwrap();
    assert!(invalid.len() >= 20);
    for case in invalid {
        assert_eq!(
            problem(&parsed(&case["record"]), PID),
            case["problem"].as_str(),
            "{}",
            case["name"]
        );
    }
}

#[test]
fn steps_between_reads_match_the_examples() {
    for case in examples()["sequences"].as_array().unwrap() {
        let reads: Vec<Value> = case["reads"]
            .as_array()
            .unwrap()
            .iter()
            .map(|r| parsed(&r["reply"]))
            .collect();
        let want = case["steps"].as_array().unwrap();
        for (i, pair) in reads.windows(2).enumerate() {
            let got = if problem(&pair[0], PID).is_none() && problem(&pair[1], PID).is_none() {
                step_problem(&pair[0], &pair[1])
            } else {
                None
            };
            assert_eq!(got, want[i].as_str(), "{} step {i}", case["name"]);
        }
    }
}

#[test]
fn ids_and_stages_follow_the_contract() {
    assert!(valid_id("ingreso-2026-11-26-1") && valid_id("a.b:c_d") && !valid_id("a b"));
    assert!(valid_id("0") && valid_id(&"a".repeat(128)) && !valid_id(&"a".repeat(129)));
    assert!(!valid_id("-a") && !valid_id("A") && !valid_id(""));
    assert!(valid_stage("copying") && valid_stage("app.metadata_backup_after"));
    assert!(
        valid_stage("other-app.compose_canvas") && !valid_stage("unknown") && !valid_stage("App.x")
    );
}

#[test]
fn instants_read_and_write_the_same() {
    assert_eq!(instant_seconds("1970-01-01T00:00:00Z"), Some(0.0));
    assert_eq!(
        instant_seconds("2026-11-26T18:00:00.5Z"),
        Some(1_795_716_000.5)
    );
    assert_eq!(utc_at(1_795_716_000, 0), "2026-11-26T18:00:00Z");
    assert_eq!(utc_at(1_795_716_000, 250), "2026-11-26T18:00:00.250Z");
    for bad in [
        "2026-02-30T00:00:00Z",
        "2026-11-26T18:00:00+00:00",
        "2026-11-26 18:00:00Z",
        "2026-13-01T00:00:00Z",
    ] {
        assert_eq!(instant_seconds(bad), None, "{bad}");
    }
}

fn at(seconds: i64) -> String {
    utc_at(1_795_716_000 + seconds, 0)
}

fn started() -> Value {
    let mut start = Start::new(PID, "ingest", "copying", "bytes");
    start.cancellable = true;
    start.label = Some("Copiando y verificando la tarjeta A7S-03");
    start.files_total = Some(540);
    open(&start, &at(0)).unwrap()
}

fn measure(done: u64, total: u64) -> Measure {
    Measure {
        done,
        total: Some(total),
        ..Measure::default()
    }
}

#[test]
fn an_action_opens_measures_and_closes_as_the_contract_says() {
    let record = started();
    assert_eq!(problem(&record, PID), None);
    assert_eq!(record["overall_total"], Value::Null);
    let mut log: Vec<Value> = (0..70)
        .map(|i| json!({"at": at(1), "kind": "copied", "name": format!("C{i:04}.MP4")}))
        .collect();
    let mut m = measure(1000, 4000);
    m.current =
        Some(json!({"name": "C0001.MP4", "from": "A7S-03", "to": "MEDIA502", "action": "copy"}));
    m.log = Some(log.clone());
    m.files_done = Some(1);
    let running = apply(&record, &m, &at(1)).unwrap();
    assert_eq!(problem(&running, PID), None);
    assert_eq!(running["log"].as_array().unwrap().len(), 60);
    assert_eq!(
        running["log"][0]["name"], "C0010.MP4",
        "the oldest are dropped"
    );
    assert_eq!(running["progressed_at"], at(1));
    // 100 % waits for the close.
    let almost = apply(&running, &measure(4000, 4000), &at(2)).unwrap();
    assert_eq!(almost["overall_done"], 3999);
    assert_eq!(problem(&almost, PID), None);
    // Nothing moves: progressed_at stays, updated_at moves.
    let still = apply(&almost, &measure(10, 4000), &at(3)).unwrap();
    assert_eq!(still["overall_done"], 3999);
    assert_eq!(still["progressed_at"], at(2));
    assert_eq!(still["updated_at"], at(3));
    assert_eq!(step_problem(&almost, &still), None);
    log.truncate(3);
    let done = finish(
        &still,
        &End::Complete {
            summary: "540 archivos copiados y verificados en MEDIA502",
            warnings: vec![],
            receipt: Some("/Volumes/MEDIA502/recibo.json"),
        },
        &at(4),
    )
    .unwrap();
    assert_eq!(problem(&done, PID), None);
    assert_eq!(done["overall_done"], 4000);
    assert_eq!(
        done["progressed_at"],
        at(4),
        "the close moves progressed_at"
    );
    assert_eq!(done["cancellable"], false);
    assert!(done.get("current").is_none());
    assert_eq!(step_problem(&still, &done), None);
    // A closed record never reopens nor moves.
    assert_eq!(apply(&done, &measure(1, 2), &at(5)), Err("not_running"));
    assert_eq!(
        finish(
            &done,
            &End::Cancelled {
                summary: None,
                resumable: false
            },
            &at(5)
        ),
        Err("not_running")
    );
}

#[test]
fn a_new_total_never_moves_the_bar_back() {
    let record = apply(&started(), &measure(2000, 4000), &at(1)).unwrap();
    assert_eq!(fraction(&record), Some(0.5));
    // A file nobody expected: the total grows, the pending part is redistributed.
    let grown = apply(&record, &measure(2000, 8000), &at(2)).unwrap();
    assert!(fraction(&grown).unwrap() >= 0.5);
    assert_eq!(step_problem(&record, &grown), None);
    // A retry reads less: the floor holds.
    let retried = apply(&grown, &measure(100, 8000), &at(3)).unwrap();
    assert_eq!(step_problem(&grown, &retried), None);
    // A total so small it would reach 100 % keeps the old measure.
    let near = apply(&record, &measure(3990, 4000), &at(4)).unwrap();
    let small = apply(&near, &measure(5, 10), &at(5)).unwrap();
    assert_eq!(small["overall_total"], 4000);
    assert_eq!(step_problem(&near, &small), None);
    assert_eq!(problem(&small, PID), None);
}

#[test]
fn a_measure_without_a_total_counts_against_the_records_total() {
    let record = apply(&started(), &measure(1000, 4000), &at(1)).unwrap();
    let next = apply(
        &record,
        &Measure {
            done: 3000,
            ..Measure::default()
        },
        &at(2),
    )
    .unwrap();
    assert_eq!(next["overall_total"], 4000);
    assert_eq!(next["overall_done"], 3000);
    assert_eq!(fraction(&next), Some(0.75));
    assert_eq!(next["progressed_at"], at(2));
    assert_eq!(step_problem(&record, &next), None);
}

#[test]
fn without_a_total_the_bar_is_indeterminate_and_the_count_shows() {
    let record = open(&Start::new("scan-1", "scan", "scanning", "items"), &at(0)).unwrap();
    let counted = apply(
        &record,
        &Measure {
            done: 12,
            ..Measure::default()
        },
        &at(1),
    )
    .unwrap();
    assert_eq!(counted["overall_done"], 12);
    assert_eq!(counted["overall_total"], Value::Null);
    assert_eq!(counted["progressed_at"], at(1));
    assert_eq!(problem(&counted, "scan-1"), None);
    // files_total is never written as 0 when it is not known.
    assert!(record.get("files_total").is_none());
}

#[test]
fn failures_and_cancellations_close_with_what_was_done() {
    let running = apply(&started(), &measure(1000, 4000), &at(1)).unwrap();
    let failed = finish(
        &running,
        &End::Failed {
            code: "disk_full",
            message: "MEDIA502 se llenó",
            resumable: true,
            summary: Some("108 de 540 archivos copiados"),
        },
        &at(2),
    )
    .unwrap();
    assert_eq!(problem(&failed, PID), None);
    assert_eq!(failed["overall_done"], 1000, "a failure keeps its measure");
    assert_eq!(failed["resumable"], true);
    let cancelled = finish(
        &running,
        &End::Cancelled {
            summary: None,
            resumable: false,
        },
        &at(2),
    )
    .unwrap();
    assert_eq!(problem(&cancelled, PID), None);
    assert!(cancelled.get("outcome").is_none());
    assert_eq!(
        finish(
            &running,
            &End::Failed {
                code: "Bad Code",
                message: "x",
                resumable: false,
                summary: None
            },
            &at(2)
        ),
        Err("bad_error")
    );
}

#[test]
fn a_running_record_whose_process_died_is_closed_as_failed() {
    let running = apply(&started(), &measure(1000, 4000), &at(1)).unwrap();
    // A beat 30 s ago: still running, a second action with the id is refused.
    assert!(!abandoned(&running, &at(31), None));
    assert_eq!(
        may_start(Some(&running), &at(31), None),
        Err("action_running")
    );
    // No beat for over 60 s: the process is gone.
    assert!(abandoned(&running, &at(62), None));
    assert_eq!(may_start(Some(&running), &at(62), None), Ok(()));
    let closed = close_abandoned(&running, &at(62), None, None).unwrap();
    assert_eq!(closed["state"], "failed");
    assert_eq!(closed["error"]["code"], "internal_error");
    assert_eq!(closed["resumable"], false);
    assert_eq!(problem(&closed, PID), None);
    // The app knows its process died (an engine closing what it left at start): closed at once, whatever the beat.
    assert!(close_abandoned(&running, &at(2), Some(false), Some("El motor se cerró")).is_some());
    assert!(close_abandoned(&running, &at(200), Some(true), None).is_none());
    // A finished record is replaced and never closed again.
    assert_eq!(may_start(Some(&closed), &at(63), None), Ok(()));
    assert!(close_abandoned(&closed, &at(500), None, None).is_none());
    assert_eq!(may_start(None, &at(0), None), Ok(()));
}

#[test]
fn finished_records_expire_after_a_day_and_running_ones_never() {
    let running = started();
    let closed = close_abandoned(&running, &at(100), Some(false), None).unwrap();
    assert!(!expired(
        &closed,
        &at(100 + 3600),
        nu9ve_progress::KEEP_SECONDS
    ));
    assert!(expired(
        &closed,
        &at(100 + 24 * 3600 + 1),
        nu9ve_progress::KEEP_SECONDS
    ));
    assert!(!expired(
        &running,
        &at(10 * 24 * 3600),
        nu9ve_progress::KEEP_SECONDS
    ));
}

#[test]
fn the_throttle_writes_four_times_a_second_and_always_on_a_new_stage() {
    let mut throttle = Throttle::default();
    let t0 = Instant::now();
    assert!(throttle.admit("copying", t0));
    assert!(!throttle.admit("copying", t0 + Duration::from_millis(100)));
    assert!(
        throttle.admit("verifying", t0 + Duration::from_millis(120)),
        "a new stage goes in"
    );
    assert!(!throttle.admit("verifying", t0 + Duration::from_millis(200)));
    assert!(throttle.flush(), "what was held back is written at the end");
    assert!(!throttle.flush());
    assert!(throttle.admit("verifying", t0 + Duration::from_millis(400)));
    throttle.force();
    assert!(
        throttle.admit("verifying", t0 + Duration::from_millis(401)),
        "a finished file goes in"
    );
}

#[derive(Default)]
struct Memory(Mutex<HashMap<String, Value>>);

impl Store for Memory {
    fn load(&self, id: &str) -> io::Result<Option<Value>> {
        Ok(self.0.lock().unwrap().get(id).cloned())
    }
    fn save(&self, id: &str, record: &Value) -> io::Result<()> {
        self.0.lock().unwrap().insert(id.to_owned(), record.clone());
        Ok(())
    }
}

#[test]
fn the_heartbeat_moves_updated_at_until_the_record_ends() {
    let store = Arc::new(Memory::default());
    let old = started();
    store.save(PID, &old).unwrap();
    let beat = Heartbeat::start(store.clone(), PID.into(), Duration::from_millis(20));
    std::thread::sleep(Duration::from_millis(120));
    let beaten = store.load(PID).unwrap().unwrap();
    assert_ne!(beaten["updated_at"], old["updated_at"]);
    assert_eq!(
        beaten["progressed_at"], old["progressed_at"],
        "a beat is not progress"
    );
    assert_eq!(problem(&beaten, PID), None);
    beat.stop();
}

#[test]
fn progress_puts_the_rules_the_throttle_and_the_beat_together() {
    let store = Arc::new(Memory::default());
    let mut start = Start::new(PID, "ingest", "copying", "bytes");
    start.cancellable = true;
    let mut progress =
        Progress::open_every(store.clone(), &start, None, Duration::from_millis(20)).unwrap();
    // A second action with the same id is refused while the first runs.
    let again = Progress::open(store.clone(), &start, None).err().unwrap();
    assert_eq!(again.to_string(), "action_running");
    progress.report(measure(10, 100), false).unwrap();
    progress.report(measure(20, 100), false).unwrap(); // held back
    assert_eq!(store.load(PID).unwrap().unwrap()["overall_done"], 10);
    std::thread::sleep(Duration::from_millis(60));
    let done = progress
        .finish(&End::Complete {
            summary: "Hecho",
            warnings: vec![],
            receipt: None,
        })
        .unwrap();
    assert_eq!(done["state"], "complete");
    assert_eq!(done["overall_done"], 100);
    assert_eq!(problem(&done, PID), None);
    // Finished: the same id starts again.
    let reopened = Progress::open(store.clone(), &start, None).unwrap();
    assert_eq!(reopened.record()["state"], "running");
}
