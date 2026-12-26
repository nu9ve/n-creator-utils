//! nu9ve-link-v1 §1 on Windows, with the DNS-SD of the system (`DnsServiceRegister`, `DnsServiceBrowse`, Windows 10
//! or newer): the same announcement and the same `link/seen.json` as [`super::bonjour`] on macOS.
//!
//! The replies come on threads of the system and only go into a channel; one thread of the agent decides. The
//! channel lives as long as the process: a late reply always has where to go.

use super::{Link, log, note, pairs_at};
use std::collections::HashMap;
use std::ffi::c_void;
use std::ptr;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender, channel};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use windows_sys::Win32::Foundation::{DNS_REQUEST_PENDING, ERROR_CANCELLED};
use windows_sys::Win32::NetworkManagement::Dns::{
    DNS_QUERY_REQUEST_VERSION1, DNS_RECORDW, DNS_SERVICE_BROWSE_REQUEST,
    DNS_SERVICE_BROWSE_REQUEST_0, DNS_SERVICE_CANCEL, DNS_SERVICE_INSTANCE,
    DNS_SERVICE_REGISTER_REQUEST, DNS_SERVICE_RESOLVE_REQUEST, DNS_TYPE_PTR, DnsFree,
    DnsFreeRecordList, DnsServiceBrowse, DnsServiceBrowseCancel, DnsServiceConstructInstance,
    DnsServiceDeRegister, DnsServiceFreeInstance, DnsServiceRegister, DnsServiceResolve,
};
use windows_sys::Win32::System::SystemInformation::{ComputerNameDnsHostname, GetComputerNameExW};

const TICK: Duration = Duration::from_secs(1);
/// How long the agent waits, on its way out, for the system to say goodbye on the network.
const GOODBYE: Duration = Duration::from_secs(1);

/// What a thread of the system saw.
enum Seen {
    /// A device announces itself, or says goodbye.
    Here {
        name: String,
        here: bool,
    },
    /// Where a device is and what its TXT says; `None` when nobody answered.
    At(String, Option<Place>),
    /// The announcement of this machine went out or came off, with the status.
    Announced(u32),
    Browsing(u32),
}

struct Place {
    host: String,
    port: u16,
    txt: Vec<(String, String)>,
}

type Replies = Mutex<Sender<Seen>>;

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(Some(0)).collect()
}

/// # Safety
/// `text` is null or a NUL-terminated string that lives through the call.
unsafe fn text(text: *const u16) -> String {
    if text.is_null() {
        return String::new();
    }
    // SAFETY: as the caller promises.
    unsafe {
        let len = (0..).take_while(|i| *text.add(*i) != 0).count();
        String::from_utf16_lossy(std::slice::from_raw_parts(text, len))
    }
}

/// # Safety
/// `context` is what [`start`] leaked.
unsafe fn reply(context: *const c_void, seen: Seen) {
    // SAFETY: as the caller promises.
    let replies = unsafe { &*context.cast::<Replies>() };
    if let Ok(to) = replies.lock() {
        let _ = to.send(seen);
    }
}

fn domain() -> String {
    format!("{}.local", nu9ve_link::SERVICE)
}

/// The device of a full name, `<device_id>._nu9ve-link._tcp.local`, whatever the case and with or without the
/// last dot.
fn device_of(full: &str) -> Option<String> {
    let full = full.trim_end_matches('.').to_ascii_lowercase();
    let name = full.strip_suffix(&format!(".{}", domain()))?;
    super::device_like(name).then(|| name.to_owned())
}

unsafe extern "system" fn on_browse(
    status: u32,
    context: *const c_void,
    records: *const DNS_RECORDW,
) {
    // SAFETY: the context of `start`, and the list of records the system gives us to read and free.
    unsafe {
        if status != 0 {
            if status != ERROR_CANCELLED {
                reply(context, Seen::Browsing(status));
            }
        } else {
            let mut record = records;
            while let Some(r) = record.as_ref() {
                if r.wType == DNS_TYPE_PTR
                    && let Some(name) = device_of(&text(r.Data.PTR.pNameHost))
                {
                    // A goodbye is a record that lives no longer.
                    let here = r.dwTtl > 0;
                    reply(context, Seen::Here { name, here });
                }
                record = r.pNext;
            }
        }
        if !records.is_null() {
            DnsFree(records.cast(), DnsFreeRecordList);
        }
    }
}

unsafe extern "system" fn on_resolve(
    status: u32,
    context: *const c_void,
    instance: *const DNS_SERVICE_INSTANCE,
) {
    // SAFETY: the context of `resolve`, freed here: the system replies once. An instance is ours to free.
    unsafe {
        let asked = Box::from_raw(context.cast_mut().cast::<Asked>());
        let place = instance.as_ref().filter(|_| status == 0).map(|i| Place {
            host: text(i.pszHostName),
            port: i.wPort,
            txt: (0..i.dwPropertyCount as usize)
                .map(|n| (text(*i.keys.add(n)), text(*i.values.add(n))))
                .collect(),
        });
        if !instance.is_null() {
            DnsServiceFreeInstance(instance);
        }
        reply(
            ptr::from_ref(asked.replies).cast(),
            Seen::At(asked.name, place),
        );
    }
}

unsafe extern "system" fn on_register(
    status: u32,
    context: *const c_void,
    instance: *const DNS_SERVICE_INSTANCE,
) {
    // SAFETY: the context of `start`; an instance is a copy for us to free.
    unsafe {
        if !instance.is_null() {
            DnsServiceFreeInstance(instance);
        }
        reply(context, Seen::Announced(status));
    }
}

/// The question about one device, until its answer.
struct Asked {
    name: String,
    replies: &'static Replies,
}

/// Asks where `name` is; the answer comes as [`Seen::At`].
fn resolve(name: &str, replies: &'static Replies) -> bool {
    let mut full = wide(&format!("{name}.{}", domain()));
    let asked = Box::into_raw(Box::new(Asked {
        name: name.to_owned(),
        replies,
    }));
    let request = DNS_SERVICE_RESOLVE_REQUEST {
        Version: DNS_QUERY_REQUEST_VERSION1,
        InterfaceIndex: 0,
        QueryName: full.as_mut_ptr(),
        pResolveCompletionCallback: Some(on_resolve),
        pQueryContext: asked.cast(),
    };
    let mut cancel = DNS_SERVICE_CANCEL::default();
    // SAFETY: a request whose texts live through the call, which copies them, and a context that `on_resolve` frees.
    let status = unsafe { DnsServiceResolve(&request, &mut cancel) };
    if status != DNS_REQUEST_PENDING {
        // SAFETY: there will be no reply.
        drop(unsafe { Box::from_raw(asked) });
    }
    status == DNS_REQUEST_PENDING
}

/// The name other machines look this one up by, `<name>.local`.
fn host() -> Option<String> {
    let mut name = [0_u16; 256];
    let mut len = name.len() as u32;
    // SAFETY: a buffer of `len` units.
    let ok = unsafe { GetComputerNameExW(ComputerNameDnsHostname, name.as_mut_ptr(), &mut len) };
    (ok != 0 && len > 0)
        .then(|| format!("{}.local", String::from_utf16_lossy(&name[..len as usize])))
}

/// The announcement of this machine, taken back when dropped.
struct Announcement {
    instance: *mut DNS_SERVICE_INSTANCE,
    replies: &'static Replies,
}

// SAFETY: the instance is only read, by calls that take it from any thread.
unsafe impl Send for Announcement {}

impl Announcement {
    fn new(link: &Link, port: u16, replies: &'static Replies) -> Result<Self, String> {
        let name = wide(&format!("{}.{}", link.device_id, domain()));
        let host = wide(&host().ok_or("this machine has no name")?);
        let fingerprint = nu9ve_exchange::fingerprint(&link.public);
        let txt: Vec<(Vec<u16>, Vec<u16>)> = nu9ve_link::txt(&link.device_id, &fingerprint)
            .iter()
            .map(|(k, v)| (wide(k), wide(v)))
            .collect();
        let keys: Vec<_> = txt.iter().map(|(k, _)| k.as_ptr()).collect();
        let values: Vec<_> = txt.iter().map(|(_, v)| v.as_ptr()).collect();
        // SAFETY: NUL-terminated texts and two lists of the same length, copied by the call; no addresses: the
        // system answers for its own name.
        let instance = unsafe {
            DnsServiceConstructInstance(
                name.as_ptr(),
                host.as_ptr(),
                ptr::null(),
                ptr::null(),
                port,
                0,
                0,
                txt.len() as u32,
                keys.as_ptr(),
                values.as_ptr(),
            )
        };
        if instance.is_null() {
            return Err("the system did not take the announcement".into());
        }
        let announcement = Self { instance, replies };
        let request = announcement.request();
        // SAFETY: a request whose instance lives as long as the announcement.
        let status = unsafe { DnsServiceRegister(&request, ptr::null_mut()) };
        if status != DNS_REQUEST_PENDING as u32 {
            return Err(format!("status {status}"));
        }
        Ok(announcement)
    }

    fn request(&self) -> DNS_SERVICE_REGISTER_REQUEST {
        DNS_SERVICE_REGISTER_REQUEST {
            Version: DNS_QUERY_REQUEST_VERSION1,
            pServiceInstance: self.instance,
            pRegisterCompletionCallback: Some(on_register),
            pQueryContext: ptr::from_ref(self.replies).cast_mut().cast(),
            ..DNS_SERVICE_REGISTER_REQUEST::default()
        }
    }

    /// Says goodbye on the network and waits a moment for it.
    fn take_back(self, from: &Receiver<Seen>) {
        // SAFETY: the request of the registration.
        let status = unsafe { DnsServiceDeRegister(&self.request(), ptr::null_mut()) };
        if status == DNS_REQUEST_PENDING as u32 {
            let until = std::time::Instant::now() + GOODBYE;
            while let Ok(seen) =
                from.recv_timeout(until.saturating_duration_since(std::time::Instant::now()))
            {
                if matches!(seen, Seen::Announced(_)) {
                    break;
                }
            }
        }
        // SAFETY: made by DnsServiceConstructInstance, freed once.
        unsafe { DnsServiceFreeInstance(self.instance) };
    }
}

/// The thread that announces and browses, until the link stops.
pub(super) struct Bonjour(Option<std::thread::JoinHandle<()>>);

impl Bonjour {
    pub(super) fn start(link: Arc<Link>, port: u16, stop: Arc<AtomicBool>) -> Option<Self> {
        std::thread::Builder::new()
            .name("nu9ve link bonjour".into())
            .spawn(move || run(&link, port, &stop))
            .map_err(|e| log(&format!("link: no Bonjour: {e}")))
            .ok()
            .map(|t| Self(Some(t)))
    }
}

impl Drop for Bonjour {
    /// After the link raised its stop: waits for the goodbye.
    fn drop(&mut self) {
        if let Some(t) = self.0.take() {
            let _ = t.join();
        }
    }
}

fn run(link: &Link, port: u16, stop: &AtomicBool) {
    let (to, from) = channel();
    let replies: &'static Replies = Box::leak(Box::new(Mutex::new(to)));
    let announcement = Announcement::new(link, port, replies)
        .map_err(|e| log(&format!("link: Bonjour registration failed ({e})")))
        .ok();
    let query = wide(&domain());
    let request = DNS_SERVICE_BROWSE_REQUEST {
        Version: DNS_QUERY_REQUEST_VERSION1,
        InterfaceIndex: 0,
        QueryName: query.as_ptr(),
        Anonymous: DNS_SERVICE_BROWSE_REQUEST_0 {
            pBrowseCallback: Some(on_browse),
        },
        pQueryContext: ptr::from_ref(replies).cast_mut().cast(),
    };
    let mut cancel = DNS_SERVICE_CANCEL::default();
    // SAFETY: a request and a name that live through the browsing, and a context that is never freed.
    let status = unsafe { DnsServiceBrowse(&request, &mut cancel) };
    let browsing = status == DNS_REQUEST_PENDING;
    if !browsing {
        log(&format!("link: Bonjour browsing failed ({status})"));
    }
    look(link, replies, &from, stop);
    if browsing {
        // SAFETY: the handle of the browsing above, canceled once.
        unsafe { DnsServiceBrowseCancel(&cancel) };
    }
    if let Some(a) = announcement {
        a.take_back(&from);
    }
}

fn look(link: &Link, replies: &'static Replies, from: &Receiver<Seen>, stop: &AtomicBool) {
    // The devices announced now, and whether one is being asked about: one seen before it was paired is asked
    // about again when the pairs change.
    let mut here: HashMap<String, bool> = HashMap::new();
    let mut pairs = pairs_at(link);
    while !stop.load(Ordering::SeqCst) {
        let seen = match from.recv_timeout(TICK) {
            Ok(seen) => Some(seen),
            Err(RecvTimeoutError::Timeout) => None,
            Err(RecvTimeoutError::Disconnected) => return,
        };
        let paired = |name: &str| super::tls::paired(&link.dir).contains_key(name);
        let mut ask = Vec::new();
        match seen {
            Some(Seen::Here { name, here: true }) if name != link.device_id => {
                here.entry(name.clone()).or_default();
                ask.push(name);
            }
            Some(Seen::Here { name, here: false }) => {
                if here.remove(&name).is_some() && paired(&name) {
                    link.notice();
                }
            }
            Some(Seen::At(name, place)) => {
                if let Some(asking) = here.get_mut(&name) {
                    *asking = false;
                }
                let kept = place.is_some_and(|p| {
                    let get = |key: &str| p.txt.iter().find(|(k, _)| k == key).map(|(_, v)| &**v);
                    note(link, &name, &p.host, p.port, get("id"), get("fp"))
                });
                if kept {
                    link.notice();
                }
            }
            Some(Seen::Announced(status) | Seen::Browsing(status)) if status != 0 => {
                log(&format!("link: Bonjour said {status}"));
            }
            _ => {}
        }
        let now = pairs_at(link);
        if now != pairs {
            pairs = now;
            ask = here.keys().cloned().collect();
        }
        for name in ask {
            if paired(&name)
                && let Some(asking) = here.get_mut(&name).filter(|asking| !**asking)
            {
                *asking = resolve(&name, replies);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const ID: &str = "0b0c2a4e-9b1d-4c3a-8e5f-0a1b2c3d4e5f";

    #[test]
    fn a_device_is_read_from_its_full_name() {
        for full in [
            format!("{ID}._nu9ve-link._tcp.local"),
            format!("{}._NU9VE-LINK._tcp.LOCAL.", ID.to_uppercase()),
        ] {
            assert_eq!(device_of(&full).as_deref(), Some(ID), "{full}");
        }
        assert_eq!(device_of("printer._ipp._tcp.local"), None);
        assert_eq!(device_of("Some name._nu9ve-link._tcp.local"), None);
        assert!(host().unwrap().ends_with(".local"));
    }
}
