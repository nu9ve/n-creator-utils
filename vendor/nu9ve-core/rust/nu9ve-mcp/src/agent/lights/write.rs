//! L1: what changes the lights (nu9ve-lights-v1 §3 to §8). A request becomes, under the model's lock, a
//! plan: the state each fixture should show, what to send for it (the difference, or one command to a
//! whole group of the bridge), the holds it takes, and the model updated as expected so the next request
//! compares against it. The commands go to each protocol's thread after the lock is released.

use super::{Cmd, Model, Service, invalid};
use nu9ve_engine::RpcError;
use nu9ve_lights::library::{self, Body, Layer};
use nu9ve_lights::{Change, Error, State, Target, id};
use serde_json::{Map, Value, json};
use std::collections::BTreeMap;

/// What a request sends, and what it could not.
#[derive(Default)]
struct Plan {
    commands: Vec<(String, Cmd)>,
    queued: Vec<String>,
    unreachable: Vec<String>,
    skipped: Vec<Value>,
}

impl Plan {
    fn skip(&mut self, target: &str, reason: &str) {
        self.skipped
            .push(json!({"target": target, "reason": reason}));
    }

    /// A fixture the agent cannot write now: `unsupported`, with the protocol's own code and words.
    fn skip_read_only(&mut self, target: &str, why: &Error) {
        self.skipped
            .push(json!({"target": target, "reason": "unsupported",
            "code": why.code, "message": why.message}));
    }

    fn result(&self, transition_ms: u32) -> Value {
        json!({"transition_ms": transition_ms, "queued": self.queued,
            "unreachable": self.unreachable, "skipped": self.skipped})
    }
}

/// The fixtures a target names: `(slot key, fixture id)`, in the inventory's order.
fn members(
    m: &Model,
    suite_groups: &[library::SuiteGroup],
    target: &str,
) -> Option<Vec<(String, String)>> {
    let find = |f: &str| {
        m.fixtures()
            .find(|(_, x)| x.id == f)
            .map(|(s, x)| (s.key.clone(), x.id.clone()))
    };
    match id::kind(target)? {
        id::Kind::Fixture => find(target).map(|f| vec![f]),
        id::Kind::Room | id::Kind::Zone => m
            .slots
            .iter()
            .flat_map(|s| &s.snapshot.groups)
            .find(|g| g.id == target)
            .map(|g| g.members.iter().filter_map(|f| find(f)).collect()),
        id::Kind::Group => suite_groups
            .iter()
            .find(|g| g.id == target)
            .map(|g| g.members.iter().filter_map(|f| find(f)).collect()),
        _ => None,
    }
}

/// The group of the bridge that sets `target` in one command, with its slot, if there is one.
fn native_group(m: &Model, target: &str) -> Option<String> {
    m.slots
        .iter()
        .find(|s| s.snapshot.groups.iter().any(|g| g.id == target && g.native))
        .map(|s| s.key.clone())
}

impl Model {
    fn fixture_mut(&mut self, fixture: &str) -> Option<&mut nu9ve_lights::Fixture> {
        self.slots
            .iter_mut()
            .flat_map(|s| s.snapshot.fixtures.iter_mut())
            .find(|f| f.id == fixture)
    }

    /// What a fixture shows, with what is on its way.
    fn read(&self, fixture: &str) -> Option<State> {
        self.fixtures()
            .find(|(_, f)| f.id == fixture)
            .map(|(_, f)| self.shown(f))
    }

    /// What is expected after sending `sent`, and its event (§8: `state` with `expected`). The fixture's
    /// own state waits for the device to say so.
    fn expect(&mut self, fixture: &str, sent: &State) {
        let Some(read) = self.fixture_mut(fixture).map(|f| f.state.clone()) else {
            return;
        };
        let next = self
            .expected
            .get(fixture)
            .map_or_else(|| sent.clone(), |(e, _)| e.merge(sent));
        let preview = nu9ve_lights::state::preview(&read.merge(&next));
        self.expected
            .insert(fixture.to_owned(), (next, std::time::Instant::now()));
        let e = json!({"type": "state", "fixture": fixture, "state": sent.to_json(),
                       "expected": true, "preview": preview});
        self.event(e);
    }

    /// §3 and §6: the plan for some `(target, state)` entries, in order (a later one wins per field).
    fn plan(
        &mut self,
        suite_groups: &[library::SuiteGroup],
        entries: &[(String, State)],
        hold: Option<&str>,
        transition_ms: u32,
    ) -> Plan {
        self.prune();
        let mut plan = Plan::default();
        let mut wanted: BTreeMap<String, (String, State)> = BTreeMap::new();
        let mut order: Vec<String> = Vec::new();
        for (target, state) in entries {
            let Some(found) = members(self, suite_groups, target) else {
                plan.skip(target, "not_found");
                continue;
            };
            for (slot, f) in found {
                let next = wanted
                    .get(&f)
                    .map_or_else(|| state.clone(), |(_, w)| w.merge(state));
                if !wanted.contains_key(&f) {
                    order.push(f.clone());
                }
                wanted.insert(f, (slot, next));
            }
        }
        // A whole group of the bridge in one command, when every member ends wanting just that.
        let mut grouped: BTreeMap<String, (String, String, State)> = BTreeMap::new();
        for (target, state) in entries {
            // When waking in a color, each member may need a different saved brightness.
            if state.on == Some(true)
                && state.brightness.is_none()
                && (state.xy.is_some() || state.mirek.is_some())
            {
                continue;
            }
            let Some(slot) = native_group(self, target) else {
                continue;
            };
            let Some(found) = members(self, suite_groups, target) else {
                continue;
            };
            let all = !found.is_empty()
                && found
                    .iter()
                    .all(|(s, f)| s == &slot && wanted.get(f).is_some_and(|(_, w)| w == state));
            if all {
                for (_, f) in found {
                    grouped.insert(f, (slot.clone(), target.clone(), state.clone()));
                }
            }
        }
        let mut groups_to_send: Vec<(String, String, State)> = Vec::new();
        for f in order {
            let (slot, want) = wanted[&f].clone();
            let Some((caps, read, reachable, read_only)) =
                self.fixtures().find(|(_, x)| x.id == f).map(|(_, x)| {
                    (
                        x.capabilities.clone(),
                        self.shown(x),
                        x.reachable,
                        x.read_only.clone(),
                    )
                })
            else {
                continue;
            };
            // Not written, not held, not expected: its state stays what it was read to show.
            if let Some(why) = read_only {
                plan.skip_read_only(&f, &why);
                continue;
            }
            let asked = want.only(&caps);
            if asked.is_empty() {
                plan.skip(&f, "unsupported");
                continue;
            }
            if let Some(h) = hold {
                self.holds.take(h, &f, &read, Some(&asked));
            }
            let diff = want.diff(&read, &caps);
            if diff.is_empty() {
                continue;
            }
            if !reachable {
                plan.unreachable.push(f.clone());
            }
            match grouped.get(&f) {
                Some((slot, group, state)) => {
                    if !groups_to_send.iter().any(|(_, g, _)| g == group) {
                        groups_to_send.push((slot.clone(), group.clone(), state.clone()));
                    }
                }
                None => {
                    plan.queued.push(f.clone());
                    plan.commands.push((
                        slot,
                        Cmd::Change(Change {
                            target: Target::Fixture(f.clone()),
                            state: diff.clone(),
                            transition_ms,
                        }),
                    ));
                }
            }
            self.expect(&f, &diff);
        }
        for (slot, group, state) in groups_to_send {
            plan.queued.push(group.clone());
            plan.commands.push((
                slot,
                Cmd::Change(Change {
                    target: Target::Group(group),
                    state,
                    transition_ms,
                }),
            ));
        }
        plan
    }
}

impl Service {
    fn send(&self, commands: Vec<(String, Cmd)>) {
        let Ok(drivers) = self.drivers.lock() else {
            return;
        };
        for (slot, cmd) in commands {
            if let Some(d) = drivers.iter().find(|d| d.key == slot) {
                d.signal.send(cmd);
            }
        }
    }

    fn suite_groups(&self) -> Vec<library::SuiteGroup> {
        self.read_layer(Layer::Suite, None, None)
            .0
            .map(|d| d.groups)
            .unwrap_or_default()
    }

    /// §8: `transition` as an id the app sees, or milliseconds; `default` when it is not given.
    fn transition_ms(&self, args: &Map<String, Value>, default: &str) -> Result<u32, RpcError> {
        let by_id = |name: &str| -> Result<u32, RpcError> {
            if let Some(t) = library::builtin_transitions()
                .into_iter()
                .find(|t| t.id == name)
            {
                return Ok(t.ms);
            }
            let view = self.view(args).ok();
            view.as_ref()
                .and_then(|v| v.transition(name))
                .map(|t| t.ms)
                .ok_or_else(|| RpcError::new("not_found", "No hay esa transición."))
        };
        match args.get("transition") {
            None | Some(Value::Null) => by_id(default),
            Some(Value::String(name)) => by_id(name),
            Some(v) => v
                .as_u64()
                .filter(|ms| *ms <= library::MAX_TRANSITION_MS)
                .and_then(|ms| u32::try_from(ms).ok())
                .ok_or_else(|| invalid("transition es un id o de 0 a 600000 ms.")),
        }
    }

    fn hold_of(args: &Map<String, Value>) -> Result<Option<&str>, RpcError> {
        match args.get("hold") {
            None | Some(Value::Null) => Ok(None),
            Some(v) => v
                .as_str()
                .filter(|h| id::name_ok(h))
                .map(Some)
                .ok_or_else(|| invalid("hold es un nombre como el de un look.")),
        }
    }

    /// `lights_set`: one target to one state.
    pub(super) fn set(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let target = args
            .get("target")
            .and_then(Value::as_str)
            .filter(|t| id::kind(t).is_some_and(id::Kind::is_target))
            .ok_or_else(|| {
                invalid("target es un aparato, una habitación, una zona o un grupo de la suite.")
            })?;
        let state = State::parse(args.get("state").unwrap_or(&Value::Null))
            .map_err(|p| invalid(format!("state: {p}")))?;
        let hold = Self::hold_of(args)?;
        let ms = self.transition_ms(args, library::DEFAULT_TRANSITION)?;
        let groups = self.suite_groups();
        let mut plan = Plan::default();
        self.shared.with(|m| {
            plan = m.plan(&groups, &[(target.to_owned(), state.clone())], hold, ms);
            m.event(json!({"type": "look", "target": target, "app": args.get("app").and_then(Value::as_str), "hold": hold, "transition_ms": ms}));
        });
        if plan.queued.is_empty() && !plan.skipped.is_empty() && plan.unreachable.is_empty() {
            let all_missing = plan.skipped.iter().all(|s| s["reason"] == "not_found");
            if all_missing {
                return Err(RpcError::new("not_found", "No hay ese destino."));
            }
        }
        let out = plan.result(ms);
        self.send(std::mem::take(&mut plan.commands));
        Ok(out)
    }

    /// `lights_look_set`: a look of the app's view (or a scene of a bridge), maybe as a hold.
    pub(super) fn look_set(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let hold = Self::hold_of(args)?;
        let (look_id, body, default) = match (args.get("look"), args.get("scene")) {
            (Some(l), None) => {
                let name = l
                    .as_str()
                    .filter(|l| id::name_ok(l))
                    .ok_or_else(|| invalid("look es el id de un look."))?;
                let view = self.view(args)?;
                let look = view
                    .look(name)
                    .ok_or_else(|| RpcError::new("not_found", "Esa app no ve ese look."))?;
                let default = look
                    .transition
                    .clone()
                    .unwrap_or_else(|| library::DEFAULT_TRANSITION.to_owned());
                (Some(name.to_owned()), look.body.clone(), default)
            }
            (None, Some(s)) => {
                let scene = s
                    .as_str()
                    .filter(|s| id::kind(s) == Some(id::Kind::Scene))
                    .ok_or_else(|| invalid("scene es el id de una escena del puente."))?;
                (
                    None,
                    Body::Scene(scene.to_owned()),
                    library::DEFAULT_TRANSITION.to_owned(),
                )
            }
            _ => return Err(invalid("Da look o scene, no los dos.")),
        };
        let ms = self.transition_ms(args, &default)?;
        self.apply(
            look_id,
            body,
            ms,
            hold,
            args.get("app").and_then(Value::as_str),
        )
    }

    /// Puts a look's body (or a scene) with `ms`, under `hold` if any: what `lights_look_set` and the
    /// recording trigger (§6.1) share.
    pub(super) fn apply(
        &self,
        look_id: Option<String>,
        body: Body,
        ms: u32,
        hold: Option<&str>,
        app: Option<&str>,
    ) -> Result<Value, RpcError> {
        let groups = self.suite_groups();
        let mut plan = Plan::default();
        let mut missing = false;
        self.shared.with(|m| {
            match &body {
                Body::States(entries) => plan = m.plan(&groups, entries, hold, ms),
                Body::Scene(scene) => {
                    let found = m.slots.iter().find_map(|s| {
                        s.snapshot
                            .scenes
                            .iter()
                            .find(|x| &x.id == scene)
                            .map(|x| (s.key.clone(), x.group.clone()))
                    });
                    let Some((slot, group)) = found else {
                        missing = true;
                        return;
                    };
                    if let Some(h) = hold {
                        let fixtures = group
                            .as_deref()
                            .and_then(|g| members(m, &groups, g))
                            .unwrap_or_default();
                        for (_, f) in fixtures {
                            let read = m.read(&f).unwrap_or_default();
                            m.holds.take(h, &f, &read, None);
                        }
                    }
                    plan.queued.push(scene.clone());
                    plan.commands.push((slot, Cmd::Recall(scene.clone(), ms)));
                }
            }
            let mut e = json!({"type": "look", "app": app, "hold": hold, "transition_ms": ms});
            match (&look_id, &body) {
                (Some(l), _) => e["look"] = json!(l),
                (None, Body::Scene(s)) => e["scene"] = json!(s),
                _ => {}
            }
            if !missing {
                m.event(e);
            }
        });
        if missing {
            return Err(RpcError::new("not_found", "No hay esa escena."));
        }
        let mut out = plan.result(ms);
        out["look"] = json!(look_id);
        if let Body::Scene(s) = &body {
            out["scene"] = json!(s);
        }
        self.send(std::mem::take(&mut plan.commands));
        Ok(out)
    }

    /// `lights_look_release`: gives back what each fixture of the hold showed, unless changed by hand.
    pub(super) fn release(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let hold = Self::hold_of(args)?.ok_or_else(|| invalid("Falta hold."))?;
        let ms = self.transition_ms(args, library::DEFAULT_RELEASE)?;
        self.release_hold(hold, ms)
    }

    /// Gives back what each fixture of `hold` showed, with `ms` (§6).
    pub(super) fn release_hold(&self, hold: &str, ms: u32) -> Result<Value, RpcError> {
        let mut plan = Plan::default();
        let (mut restored, mut kept) = (Vec::new(), Vec::new());
        let mut found = true;
        self.shared.with(|m| {
            let before = m.holds.active().remove(hold).unwrap_or_default();
            if before.is_empty() {
                found = false;
                return;
            }
            let back = {
                let reads: BTreeMap<String, State> = before
                    .iter()
                    .filter_map(|f| Some((f.clone(), m.read(f)?)))
                    .collect();
                m.holds.release(hold, |f| reads.get(f).cloned())
            };
            for f in &before {
                if !back.iter().any(|(x, _)| x == f)
                    && !m.holds.active().values().flatten().any(|x| x == f)
                {
                    kept.push(f.clone());
                }
            }
            for (f, previous) in back {
                let Some((slot, caps, read)) = m
                    .fixtures()
                    .find(|(_, x)| x.id == f)
                    .map(|(s, x)| (s.key.clone(), x.capabilities.clone(), m.shown(x)))
                else {
                    continue;
                };
                restored.push(f.clone());
                let diff = previous.diff(&read, &caps);
                if diff.is_empty() {
                    continue;
                }
                plan.queued.push(f.clone());
                plan.commands.push((
                    slot,
                    Cmd::Change(Change {
                        target: Target::Fixture(f.clone()),
                        state: diff.clone(),
                        transition_ms: ms,
                    }),
                ));
                m.expect(&f, &diff);
            }
            m.event(json!({"type": "released", "hold": hold, "transition_ms": ms}));
        });
        if !found {
            return Err(RpcError::new("not_found", "No hay esa retención activa."));
        }
        self.send(std::mem::take(&mut plan.commands));
        Ok(
            json!({"hold": hold, "transition_ms": ms, "restored": restored, "kept": kept, "queued": plan.queued}),
        )
    }

    /// `lights_library_write`: the agent is the only writer of the library (§5).
    pub(super) fn library_write(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let layer = super::layer_of(args)?;
        let (app, profile) = super::app_profile(args)?;
        super::check_layer_args(layer, app, profile)?;
        let document = args
            .get("document")
            .filter(|d| d.is_object())
            .ok_or_else(|| invalid("document es el archivo entero, un objeto."))?;
        let bytes = serde_json::to_vec(document).map_err(|e| invalid(e.to_string()))?;
        library::parse(&bytes, layer, app).map_err(|p| invalid(format!("document: {p}")))?;
        let _writing = self.library_lock.lock().unwrap_or_else(|e| e.into_inner());
        let path = self
            .layer_path(layer, app, profile)
            .ok_or_else(|| invalid("Falta app o profile_id."))?;
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir)
                .map_err(|e| RpcError::new("internal_error", e.to_string()))?;
        }
        nu9ve_fs::atomic_write(&path, &bytes)
            .map_err(|e| RpcError::new("internal_error", e.to_string()))?;
        let mut revision = 0;
        self.shared.with(|m| {
            m.event(json!({"type": "library", "layer": layer.as_str(), "app": app, "profile_id": profile}));
            revision = m.revision;
        });
        Ok(json!({"written": true, "revision": revision}))
    }
}
