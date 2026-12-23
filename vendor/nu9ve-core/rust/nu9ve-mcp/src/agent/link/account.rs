//! nu9ve-link-v1 §2.1: the machines the person approved in the suite account are peers here without pairing them
//! by hand. Each agent publishes its channel key as a document of the account (`nu9ve-link-key/1`, sealed with the
//! space key, so only approved devices write it or read it) and takes the keys the others publish.
//!
//! What came from the account is kept apart in `link/account.json` (`peers`), beside the names in `paired.json`
//! that everything else reads: a machine that leaves the account stops being a peer, and one paired by hand is
//! never touched. `off` are the machines the person disconnected here, which stay so while in the account.
//!
//! The same pass keeps one name for this machine: the one in the account and the one in `device.json`.

use super::super::{forget_in, locked, open, read_json, trade, write_json};
use super::{Link, device_like, failed, invalid, log};
use nu9ve_engine::RpcError;
use serde_json::{Map, Value, json};
use std::collections::{BTreeMap, HashSet};
use std::io;
use std::path::Path;

/// The document with a machine's channel key.
pub(in super::super) const DOC: &str = "nu9ve-link-key/1";

/// Runs one order of the cloud module, with bytes for its standard input.
pub(in super::super) type Module<'a> =
    &'a dyn Fn(&[&str], Option<&[u8]>) -> Result<Value, RpcError>;

/// A machine of the account with its channel key.
#[derive(Clone, Debug, PartialEq)]
struct Peer {
    device_id: String,
    key: [u8; 32],
    name: String,
    thumbprint: String,
}

fn text<'a>(v: &'a Value, key: &str) -> &'a str {
    v[key].as_str().unwrap_or_default()
}

/// A name as another machine gives it: shown as data, never empty of meaning nor with control characters.
fn shown_name(name: &str) -> String {
    name.chars().filter(|c| !c.is_control()).take(64).collect()
}

/// One entry of `doc-read`, when it is the key of the machine that published it.
fn peer_of(entry: &Value) -> Option<Peer> {
    let doc = &entry["document_untrusted"];
    let device_id = text(entry, "device_id");
    if doc["contract"] != DOC || doc["device_id"] != device_id || !device_like(device_id) {
        return None;
    }
    Some(Peer {
        device_id: device_id.to_owned(),
        key: nu9ve_exchange::decode_public(text(doc, "public_key"))?,
        name: shown_name(text(doc, "name")),
        thumbprint: text(&entry["writer"], "key_thumbprint").to_owned(),
    })
}

/// `link/account.json`: `enabled` (absent, on), `peers` taken from the account and `off`, the disconnected ones.
struct Book {
    enabled: bool,
    peers: Map<String, Value>,
    off: Map<String, Value>,
    /// The name this machine had here and in the account when they last agreed.
    name: Option<String>,
}

impl Book {
    fn read(dir: &Path) -> io::Result<Self> {
        let v = read_json(&dir.join("link/account.json"))?.unwrap_or_else(|| json!({}));
        let map = |key: &str| v[key].as_object().cloned().unwrap_or_default();
        Ok(Self {
            enabled: v["enabled"] != false,
            peers: map("peers"),
            off: map("off"),
            name: v["name"].as_str().map(str::to_owned),
        })
    }

    fn write(&self, dir: &Path) -> io::Result<()> {
        write_json(
            &dir.join("link/account.json"),
            &json!({"enabled": self.enabled, "peers": self.peers, "off": self.off, "name": self.name}),
        )
    }
}

/// What a reading of the account changes here.
#[derive(Debug, Default, PartialEq)]
struct Change {
    pair: Vec<Peer>,
    /// Peers whose key is the same and only their name or session changed.
    note: Vec<Peer>,
    drop: Vec<String>,
}

/// `held` are the thumbprints of the active devices when the reading left something out (`refused`): a peer of one
/// of them whose document is missing stays. `None`, the reading was complete.
fn decide(
    me: (&str, &[u8; 32]),
    paired: &BTreeMap<String, [u8; 32]>,
    book: &Book,
    found: &[Peer],
    held: Option<&HashSet<String>>,
) -> Change {
    let mut out = Change::default();
    for p in found {
        let of_account = book.peers.contains_key(&p.device_id);
        let another = paired
            .iter()
            .any(|(id, key)| *id != p.device_id && *key == p.key);
        if p.device_id == me.0
            || p.key == *me.1
            || another
            || book.off.contains_key(&p.device_id)
            || (paired.contains_key(&p.device_id) && !of_account)
        {
            continue;
        }
        if paired.get(&p.device_id) != Some(&p.key) {
            out.pair.push(p.clone());
        } else {
            out.note.push(p.clone());
        }
    }
    for (id, was) in &book.peers {
        let here = found.iter().any(|p| p.device_id == *id);
        let hold = held.is_some_and(|active| active.contains(text(was, "key_thumbprint")));
        if !here && !hold {
            out.drop.push(id.clone());
        }
    }
    out
}

fn paired_map(value: &Value) -> BTreeMap<String, [u8; 32]> {
    value
        .as_object()
        .into_iter()
        .flatten()
        .filter_map(|(k, v)| Some((k.clone(), nu9ve_exchange::decode_public(v.as_str()?)?)))
        .collect()
}

/// Forgets what was accepted from a machine that is no longer a peer, as unpairing by hand does.
fn forget_peer(dir: &Path, id: &str) {
    if let Err(e) = forget_in(dir, id) {
        log(&format!("link: forget {id}: {e}"));
    }
    match open(false).and_then(|(agent, _)| trade::forget_device(&agent, id)) {
        Ok(()) => {}
        Err(e) => log(&format!("link: forget {id}: {e}")),
    }
}

/// Applies a reading of the account to `paired.json` and `account.json`. Whether the peers changed.
fn apply(link: &Link, found: &[Peer], held: Option<&HashSet<String>>) -> io::Result<bool> {
    let change = locked(&link.dir, || {
        let path = link.dir.join("paired.json");
        let mut paired = read_json(&path)?.unwrap_or_else(|| json!({}));
        let mut book = Book::read(&link.dir)?;
        let me = (link.device_id.as_str(), &link.public);
        let change = decide(me, &paired_map(&paired), &book, found, held);
        let mut noted = false;
        for p in change.pair.iter().chain(&change.note) {
            let entry = json!({"name": p.name, "key_thumbprint": p.thumbprint});
            noted |= book.peers.insert(p.device_id.clone(), entry.clone()) != Some(entry);
        }
        // The account's list names a peer before `paired.json` has it and until it is gone from there: cut in the
        // middle, nothing that came from the account is left looking paired by hand.
        if noted {
            book.write(&link.dir)?;
        }
        if !change.pair.is_empty() || !change.drop.is_empty() {
            for p in &change.pair {
                paired[&p.device_id] = json!(nu9ve_exchange::encode(&p.key));
            }
            if let Some(m) = paired.as_object_mut() {
                m.retain(|id, _| !change.drop.contains(id));
            }
            write_json(&path, &paired)?;
        }
        if !change.drop.is_empty() {
            book.peers.retain(|id, _| !change.drop.contains(id));
            book.write(&link.dir)?;
        }
        Ok(change)
    })?;
    for p in &change.pair {
        forget_in(&link.dir, &p.device_id)?;
        log(&format!("link: {} is a peer by the account", p.device_id));
    }
    for id in &change.drop {
        forget_peer(&link.dir, id);
        log(&format!("link: {id} is no longer in the account"));
    }
    Ok(!change.pair.is_empty() || !change.drop.is_empty())
}

// ---- one name -------------------------------------------------------------------------------------------------

/// Which of the two names of this machine changes.
#[derive(Debug, PartialEq, Eq)]
enum Rename {
    Nothing,
    Here,
    Account,
}

/// The side the person renamed since they last agreed wins. The first time, the name written here does, unless it
/// is the one a new machine gets by itself.
fn which_name(here: &str, account: &str, agreed: Option<&str>, by_itself: &str) -> Rename {
    if here == account {
        return Rename::Nothing;
    }
    match agreed {
        None if here == by_itself => Rename::Here,
        None => Rename::Account,
        Some(a) if a == account => Rename::Account,
        Some(_) => Rename::Here,
    }
}

fn one_name(link: &Link, module: Module) -> Result<(), RpcError> {
    let status = module(&["status"], None)?;
    let account = text(&status["device"], "name").to_owned();
    let Some(here) = link.name().as_str().map(str::to_owned) else {
        return Ok(());
    };
    if account.is_empty() {
        return Ok(());
    }
    let agreed = Book::read(&link.dir).map_err(failed)?.name;
    let own = nu9ve_device::default_name(std::env::consts::OS, &link.device_id);
    let name = match which_name(&here, &account, agreed.as_deref(), &own) {
        Rename::Nothing => here,
        Rename::Here => {
            nu9ve_device::rename(&link.device_file, &account).map_err(failed)?;
            account
        }
        // The module reads its arguments by position: a name that looks like an option stays here only.
        Rename::Account if here.starts_with('-') => return Ok(()),
        Rename::Account => {
            module(&["rename", &here], None)?;
            here
        }
    };
    if agreed.as_deref() != Some(&name) {
        locked(&link.dir, || {
            let mut book = Book::read(&link.dir)?;
            book.name = Some(name);
            book.write(&link.dir)
        })
        .map_err(failed)?;
    }
    Ok(())
}

// ---- the pass -------------------------------------------------------------------------------------------------

fn publish(link: &Link, module: Module) -> Result<(), RpcError> {
    let doc = json!({"contract": DOC, "device_id": link.device_id, "name": link.name(),
        "public_key": nu9ve_exchange::encode(&link.public)});
    let bytes = serde_json::to_vec(&doc).unwrap_or_default();
    match module(&["doc-publish", DOC], Some(&bytes)) {
        Err(e) if e.error().code == "not_enabled" => {
            module(&["doc-set", DOC, "on"], None)?;
            module(&["doc-publish", DOC], Some(&bytes)).map(|_| ())
        }
        other => other.map(|_| ()),
    }
}

fn read(link: &Link, module: Module) -> Result<bool, RpcError> {
    let answer = module(&["doc-read", DOC], None)?;
    let entries = answer["docs"].as_array().cloned().unwrap_or_default();
    let found: Vec<Peer> = entries.iter().filter_map(peer_of).collect();
    let whole = answer["refused"].as_u64() == Some(0) && found.len() == entries.len();
    let held = if whole {
        None
    } else {
        let devices = module(&["devices"], None)?;
        Some(
            devices["devices"]
                .as_array()
                .into_iter()
                .flatten()
                .map(|d| text(d, "key_thumbprint").to_owned())
                .collect::<HashSet<_>>(),
        )
    };
    apply(link, &found, held.as_ref()).map_err(failed)
}

/// After each pass of the cloud: the name, this machine's key out and the others' in. Whether the peers changed.
/// Without the network or the space key nothing changes; without a session there are no peers by the account.
pub(in super::super) fn pass(link: &Link, module: Module) -> bool {
    let enabled = match Book::read(&link.dir) {
        Ok(book) => book.enabled,
        Err(e) => {
            log(&format!("link: account: {e}"));
            return false;
        }
    };
    let result = one_name(link, module).and_then(|()| {
        if enabled {
            publish(link, module)?;
            read(link, module)
        } else {
            module(&["doc-set", DOC, "off"], None)?;
            apply(link, &[], None).map_err(failed)
        }
    });
    match result {
        Ok(changed) => changed,
        Err(e) => match e.error().code.as_ref() {
            "not_logged_in" | "device_revoked" => signed_out(link),
            "no_space" | "space_locked" | "cloud_unreachable" => false,
            code => {
                log(&format!("link: account: {code}"));
                false
            }
        },
    }
}

/// This machine is out of the account: the peers it had by it are not peers any more.
pub(in super::super) fn signed_out(link: &Link) -> bool {
    apply(link, &[], None).unwrap_or_else(|e| {
        log(&format!("link: account: {e}"));
        false
    })
}

// ---- what the person changes ----------------------------------------------------------------------------------

/// Unpaired by hand: a machine that is a peer by the account stays disconnected here.
pub(in super::super) fn unpaired(dir: &Path, device: &str) -> io::Result<()> {
    let mut book = Book::read(dir)?;
    if let Some(was) = book.peers.remove(device) {
        book.off.insert(device.to_owned(), was);
        book.write(dir)?;
    }
    Ok(())
}

/// Paired by hand: it no longer depends on the account.
pub(in super::super) fn paired_by_hand(dir: &Path, device: &str) -> io::Result<()> {
    let mut book = Book::read(dir)?;
    let was = book.peers.remove(device).is_some() | book.off.remove(device).is_some();
    if was { book.write(dir) } else { Ok(()) }
}

/// The name and session of a peer by the account, for `link_peers`.
pub(super) fn known(dir: &Path) -> Map<String, Value> {
    Book::read(dir).map(|b| b.peers).unwrap_or_default()
}

fn view(dir: &Path) -> io::Result<Value> {
    let book = Book::read(dir)?;
    let list = |m: &Map<String, Value>| -> Vec<Value> {
        m.iter()
            .map(|(id, v)| json!({"device_id": id, "name_untrusted": v["name"], "key_thumbprint": v["key_thumbprint"]}))
            .collect()
    };
    Ok(json!({"enabled": book.enabled, "peers": list(&book.peers), "off": list(&book.off)}))
}

/// `link_account`: without arguments, how it is; `{enabled}`, for all; `{device, enabled}`, for one machine.
pub(super) fn method(link: &Link, args: &Map<String, Value>) -> Result<Value, RpcError> {
    if args.keys().any(|k| k != "enabled" && k != "device") {
        return Err(invalid("link_account recibe {enabled?, device?}."));
    }
    let enabled = match args.get("enabled") {
        None => None,
        Some(Value::Bool(b)) => Some(*b),
        Some(_) => return Err(invalid("enabled es true o false.")),
    };
    let device = match args.get("device") {
        None => None,
        Some(_) => Some(Link::device_arg(args)?),
    };
    match (device, enabled) {
        (None, None) => {}
        (Some(_), None) => return Err(invalid("Falta enabled.")),
        (None, Some(on)) => {
            locked(&link.dir, || {
                let mut book = Book::read(&link.dir)?;
                book.enabled = on;
                book.write(&link.dir)
            })
            .map_err(failed)?;
            if !on {
                apply(link, &[], None).map_err(failed)?;
            }
        }
        (Some(id), Some(on)) => {
            let dropped = locked(&link.dir, || {
                let mut book = Book::read(&link.dir)?;
                if on {
                    book.off.remove(id);
                    book.write(&link.dir)?;
                    return Ok(false);
                }
                let Some(was) = book.peers.get(id).cloned() else {
                    return Ok(false);
                };
                book.off.insert(id.to_owned(), was);
                book.write(&link.dir)?;
                let path = link.dir.join("paired.json");
                let mut paired = read_json(&path)?.unwrap_or_else(|| json!({}));
                if let Some(m) = paired.as_object_mut() {
                    m.remove(id);
                }
                write_json(&path, &paired)?;
                book.peers.remove(id);
                book.write(&link.dir)?;
                Ok(true)
            })
            .map_err(failed)?;
            if dropped {
                forget_peer(&link.dir, id);
            }
        }
    }
    view(&link.dir).map_err(failed)
}

#[cfg(test)]
mod tests {
    use super::*;

    const ME: &str = "11111111-1111-4111-8111-111111111111";
    const A: &str = "22222222-2222-4222-8222-222222222222";
    const B: &str = "33333333-3333-4333-8333-333333333333";

    fn peer(id: &str, key: u8, thumbprint: &str) -> Peer {
        Peer {
            device_id: id.into(),
            key: [key; 32],
            name: "Mac".into(),
            thumbprint: thumbprint.into(),
        }
    }

    fn book(peers: &[(&str, &str)], off: &[&str]) -> Book {
        Book {
            enabled: true,
            peers: peers
                .iter()
                .map(|(id, t)| {
                    (
                        (*id).to_owned(),
                        json!({"name": "Mac", "key_thumbprint": t}),
                    )
                })
                .collect(),
            off: off.iter().map(|id| ((*id).to_owned(), json!({}))).collect(),
            name: None,
        }
    }

    fn run(
        paired: &[(&str, u8)],
        book: &Book,
        found: &[Peer],
        held: Option<&[&str]>,
    ) -> (Vec<String>, Vec<String>) {
        let paired = paired
            .iter()
            .map(|(id, k)| ((*id).to_owned(), [*k; 32]))
            .collect();
        let held = held.map(|h| h.iter().map(|t| (*t).to_owned()).collect());
        let out = decide((ME, &[1; 32]), &paired, book, found, held.as_ref());
        (
            out.pair.into_iter().map(|p| p.device_id).collect(),
            out.drop,
        )
    }

    #[test]
    fn a_machine_of_the_account_is_a_peer_and_stops_when_it_leaves() {
        let none: Vec<String> = vec![];
        let a = || vec![A.to_owned()];
        assert_eq!(
            run(&[], &book(&[], &[]), &[peer(A, 2, "ta")], None),
            (a(), none.clone())
        );
        let had = book(&[(A, "ta")], &[]);
        assert_eq!(
            run(&[(A, 2)], &had, &[peer(A, 2, "ta")], None),
            (none.clone(), none.clone())
        );
        assert_eq!(run(&[(A, 2)], &had, &[], None), (none.clone(), a()));
        // A new key of the same machine replaces the old one.
        assert_eq!(
            run(&[(A, 2)], &had, &[peer(A, 9, "tb")], None),
            (a(), none.clone())
        );
        // Something could not be read: only the peers of a device that is gone leave.
        assert_eq!(
            run(&[(A, 2)], &had, &[], Some(&["ta"])),
            (none.clone(), none.clone())
        );
        assert_eq!(run(&[(A, 2)], &had, &[], Some(&["tb"])), (none, a()));
    }

    #[test]
    fn what_the_person_did_by_hand_is_not_touched() {
        let none = (Vec::<String>::new(), Vec::<String>::new());
        // Paired by hand, with this key or another, in the account or not.
        assert_eq!(
            run(&[(A, 7)], &book(&[], &[]), &[peer(A, 2, "ta")], None),
            none
        );
        assert_eq!(run(&[(A, 7)], &book(&[], &[]), &[], None), none);
        // Disconnected here.
        assert_eq!(run(&[], &book(&[], &[A]), &[peer(A, 2, "ta")], None), none);
        // This machine, its key under another name, and a key that already is of another peer.
        assert_eq!(
            run(
                &[],
                &book(&[], &[]),
                &[peer(ME, 2, "t"), peer(A, 1, "t")],
                None
            ),
            none
        );
        assert_eq!(
            run(&[(B, 2)], &book(&[], &[]), &[peer(A, 2, "ta")], None),
            none
        );
    }

    #[test]
    fn a_document_is_of_the_machine_that_published_it() {
        let key = nu9ve_exchange::encode(&[2; 32]);
        let entry = |device: &str, doc: Value| json!({"device_id": device, "writer": {"key_thumbprint": "ta"}, "document_untrusted": doc});
        let good = json!({"contract": DOC, "device_id": A, "name": "M4\u{7}", "public_key": key});
        let p = peer_of(&entry(A, good.clone())).unwrap();
        assert_eq!((p.name.as_str(), p.thumbprint.as_str()), ("M4", "ta"));
        assert!(peer_of(&entry(B, good.clone())).is_none());
        for (field, value) in [
            ("contract", json!("other/1")),
            ("public_key", json!("short")),
            ("public_key", Value::Null),
        ] {
            let mut bad = good.clone();
            bad[field] = value;
            assert!(peer_of(&entry(A, bad)).is_none(), "{field}");
        }
    }

    #[test]
    fn the_name_changed_last_wins() {
        let own = "Mac 1111";
        for (here, account, agreed, want) in [
            ("M4", "M4", None, Rename::Nothing),
            ("Mac 1111", "Estudio", None, Rename::Here),
            ("M4", "Estudio", None, Rename::Account),
            ("M4", "Estudio", Some("Estudio"), Rename::Account),
            ("M4", "Estudio", Some("M4"), Rename::Here),
        ] {
            assert_eq!(
                which_name(here, account, agreed, own),
                want,
                "{here} {account}"
            );
        }
    }
}
