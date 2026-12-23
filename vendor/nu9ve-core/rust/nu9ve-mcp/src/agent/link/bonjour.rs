//! nu9ve-link-v1 §1 on macOS: announce `_nu9ve-link._tcp` with only the device id and fingerprint, and
//! browse for the paired devices that announce it, with the DNS-SD API of the system (libSystem). A found
//! device is kept in `link/seen.json` by its host name (`M4.local.`) and port: the address is looked up
//! again at each connection, and the TLS handshake decides whether it is that device.

use super::{Link, locked, log, read_json, tls, write_json};
use serde_json::json;
use std::ffi::{CStr, CString, c_char, c_void};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

type ServiceRef = *mut c_void;

const FLAGS_ADD: u32 = 0x2;
const NO_ERROR: i32 = 0;

type RegisterReply = Option<
    unsafe extern "C" fn(
        ServiceRef,
        u32,
        i32,
        *const c_char,
        *const c_char,
        *const c_char,
        *mut c_void,
    ),
>;
type BrowseReply = unsafe extern "C" fn(
    ServiceRef,
    u32,
    u32,
    i32,
    *const c_char,
    *const c_char,
    *const c_char,
    *mut c_void,
);
type ResolveReply = unsafe extern "C" fn(
    ServiceRef,
    u32,
    u32,
    i32,
    *const c_char,
    *const c_char,
    u16,
    u16,
    *const u8,
    *mut c_void,
);

// dns_sd.h, in libSystem.
unsafe extern "C" {
    fn DNSServiceRegister(
        sd: *mut ServiceRef,
        flags: u32,
        interface: u32,
        name: *const c_char,
        regtype: *const c_char,
        domain: *const c_char,
        host: *const c_char,
        port_be: u16,
        txt_len: u16,
        txt: *const c_void,
        reply: RegisterReply,
        context: *mut c_void,
    ) -> i32;
    fn DNSServiceBrowse(
        sd: *mut ServiceRef,
        flags: u32,
        interface: u32,
        regtype: *const c_char,
        domain: *const c_char,
        reply: BrowseReply,
        context: *mut c_void,
    ) -> i32;
    fn DNSServiceResolve(
        sd: *mut ServiceRef,
        flags: u32,
        interface: u32,
        name: *const c_char,
        regtype: *const c_char,
        domain: *const c_char,
        reply: ResolveReply,
        context: *mut c_void,
    ) -> i32;
    fn DNSServiceRefSockFD(sd: ServiceRef) -> i32;
    fn DNSServiceProcessResult(sd: ServiceRef) -> i32;
    fn DNSServiceRefDeallocate(sd: ServiceRef);
}

/// A DNS-SD reference, deallocated when dropped.
struct Ref(ServiceRef);

// SAFETY: a reference is used by one thread at a time: the registration only lives and dies with the
// service, and each browse or resolve reference stays in the thread that made it.
unsafe impl Send for Ref {}

impl Drop for Ref {
    fn drop(&mut self) {
        if !self.0.is_null() {
            // SAFETY: a reference the API gave and that nothing else deallocates.
            unsafe { DNSServiceRefDeallocate(self.0) };
        }
    }
}

impl Ref {
    /// Waits up to `ms` for a reply and processes it. False on timeout or error.
    fn process(&self, ms: i32) -> bool {
        // SAFETY: a live reference.
        let fd = unsafe { DNSServiceRefSockFD(self.0) };
        if fd < 0 {
            return false;
        }
        let mut poll = libc::pollfd {
            fd,
            events: libc::POLLIN,
            revents: 0,
        };
        // SAFETY: one pollfd that lives through the call.
        let ready = unsafe { libc::poll(&mut poll, 1, ms) };
        // SAFETY: a live reference with a reply waiting; the callbacks get the context they were given.
        ready > 0 && unsafe { DNSServiceProcessResult(self.0) } == NO_ERROR
    }
}

/// §1: the TXT record, as DNS-SD wants it (each entry a length byte and `key=value`).
fn txt_bytes(device_id: &str, fingerprint: &str) -> Vec<u8> {
    let mut out = Vec::new();
    for (k, v) in nu9ve_link::txt(device_id, fingerprint) {
        let entry = format!("{k}={v}");
        out.push(entry.len() as u8);
        out.extend_from_slice(entry.as_bytes());
    }
    out
}

fn txt_get(txt: &[u8], key: &str) -> Option<String> {
    let mut rest = txt;
    while let Some((&len, tail)) = rest.split_first() {
        let len = usize::from(len);
        if tail.len() < len {
            return None;
        }
        let (entry, next) = tail.split_at(len);
        if let Some(value) = std::str::from_utf8(entry)
            .ok()
            .and_then(|e| e.strip_prefix(key))
            .and_then(|e| e.strip_prefix('='))
        {
            return Some(value.to_owned());
        }
        rest = next;
    }
    None
}

/// An announced service: its name (the `device_id`), the interface and the domain.
type Announced = (String, u32, String);

/// The registration (kept while the agent serves) and the browsing thread (stops with `stop`).
pub(super) struct Bonjour {
    _registered: Ref,
}

unsafe extern "C" fn on_browse(
    _: ServiceRef,
    flags: u32,
    interface: u32,
    error: i32,
    name: *const c_char,
    _: *const c_char,
    domain: *const c_char,
    context: *mut c_void,
) {
    if error != NO_ERROR || name.is_null() || domain.is_null() {
        return;
    }
    // SAFETY: the context is the Vec the browsing thread passed, alive during DNSServiceProcessResult;
    // the strings are valid C strings for the call.
    unsafe {
        let found = &mut *context.cast::<Vec<(bool, Announced)>>();
        let service = (
            CStr::from_ptr(name).to_string_lossy().into_owned(),
            interface,
            CStr::from_ptr(domain).to_string_lossy().into_owned(),
        );
        found.push((flags & FLAGS_ADD != 0, service));
    }
}

unsafe extern "C" fn on_resolve(
    _: ServiceRef,
    _: u32,
    _: u32,
    error: i32,
    _: *const c_char,
    host: *const c_char,
    port_be: u16,
    txt_len: u16,
    txt: *const u8,
    context: *mut c_void,
) {
    if error != NO_ERROR || host.is_null() {
        return;
    }
    // SAFETY: the context is the Option the resolving code passed, alive during DNSServiceProcessResult;
    // the host is a C string and the TXT has `txt_len` bytes, for the call.
    unsafe {
        let out = &mut *context.cast::<Option<(String, u16, Vec<u8>)>>();
        let txt = if txt.is_null() {
            Vec::new()
        } else {
            std::slice::from_raw_parts(txt, usize::from(txt_len)).to_vec()
        };
        *out = Some((
            CStr::from_ptr(host).to_string_lossy().into_owned(),
            u16::from_be(port_be),
            txt,
        ));
    }
}

fn resolve(name: &str, interface: u32, domain: &str) -> Option<(String, u16, Vec<u8>)> {
    let (name, kind, domain) = (
        CString::new(name).ok()?,
        CString::new(nu9ve_link::SERVICE).ok()?,
        CString::new(domain).ok()?,
    );
    let mut got: Option<(String, u16, Vec<u8>)> = None;
    let mut sd: ServiceRef = std::ptr::null_mut();
    // SAFETY: valid C strings, an out pointer, and a context that outlives the reference (dropped below).
    let error = unsafe {
        DNSServiceResolve(
            &mut sd,
            0,
            interface,
            name.as_ptr(),
            kind.as_ptr(),
            domain.as_ptr(),
            on_resolve,
            (&mut got as *mut Option<(String, u16, Vec<u8>)>).cast(),
        )
    };
    if error != NO_ERROR {
        return None;
    }
    let sd = Ref(sd);
    sd.process(5000);
    drop(sd);
    got
}

/// A device found: kept if it is paired and announces the fingerprint paired for it. Whether it is that device.
fn found(link: &Link, name: &str, interface: u32, domain: &str) -> bool {
    if name == link.device_id || !super::device_like(name) {
        return false;
    }
    let Some(key) = tls::paired(&link.dir).get(name).copied() else {
        return false;
    };
    let Some((host, port, txt)) = resolve(name, interface, domain) else {
        return false;
    };
    if txt_get(&txt, "id").as_deref() != Some(name)
        || txt_get(&txt, "fp") != Some(nu9ve_exchange::fingerprint(&key))
    {
        return false;
    }
    let address = format!("{host}:{port}");
    let path = link.file("seen.json");
    let saved = locked(&link.dir, || {
        let mut all = read_json(&path)?.unwrap_or_else(|| json!({}));
        if all[name]["address"] == address.as_str() {
            return Ok(false);
        }
        all[name] = json!({"address": address, "at": nu9ve_device::now_utc()});
        write_json(&path, &all).map(|()| true)
    });
    if let Ok(true) = saved {
        log(&format!("link: {name} is at {address}"));
    }
    true
}

impl Bonjour {
    pub(super) fn start(link: Arc<Link>, port: u16, stop: Arc<AtomicBool>) -> Option<Self> {
        let fingerprint = nu9ve_exchange::fingerprint(&link.public);
        let txt = txt_bytes(&link.device_id, &fingerprint);
        let (name, kind) = (
            CString::new(link.device_id.as_str()).ok()?,
            CString::new(nu9ve_link::SERVICE).ok()?,
        );
        let mut sd: ServiceRef = std::ptr::null_mut();
        // SAFETY: valid C strings and TXT bytes for the call; no callback, no context.
        let error = unsafe {
            DNSServiceRegister(
                &mut sd,
                0,
                0,
                name.as_ptr(),
                kind.as_ptr(),
                std::ptr::null(),
                std::ptr::null(),
                port.to_be(),
                txt.len() as u16,
                txt.as_ptr().cast(),
                None,
                std::ptr::null_mut(),
            )
        };
        if error != NO_ERROR {
            log(&format!("link: Bonjour registration failed ({error})"));
            return None;
        }
        let registered = Ref(sd);
        let spawned = std::thread::Builder::new()
            .name("nu9ve link bonjour".into())
            .spawn(move || browse(&link, &stop));
        if let Err(e) = spawned {
            log(&format!("link: no Bonjour browsing: {e}"));
        }
        Some(Self {
            _registered: registered,
        })
    }
}

/// When the list of pairs was last written.
fn pairs_at(link: &Link) -> Option<std::time::SystemTime> {
    std::fs::metadata(link.dir.join("paired.json"))
        .and_then(|m| m.modified())
        .ok()
}

fn browse(link: &Link, stop: &AtomicBool) {
    let Ok(kind) = CString::new(nu9ve_link::SERVICE) else {
        return;
    };
    let mut batch: Box<Vec<(bool, Announced)>> = Box::default();
    // The services announced now: one seen before its device was paired is looked at again when the pairs change.
    let mut here: Vec<Announced> = Vec::new();
    let mut pairs = pairs_at(link);
    let mut sd: ServiceRef = std::ptr::null_mut();
    // SAFETY: a valid C string, an out pointer, and a boxed context that outlives the reference.
    let error = unsafe {
        DNSServiceBrowse(
            &mut sd,
            0,
            0,
            kind.as_ptr(),
            std::ptr::null(),
            on_browse,
            (&mut *batch as *mut Vec<(bool, Announced)>).cast(),
        )
    };
    if error != NO_ERROR {
        log(&format!("link: Bonjour browsing failed ({error})"));
        return;
    }
    let sd = Ref(sd);
    while !stop.load(Ordering::SeqCst) {
        let some = sd.process(1000);
        let now = pairs_at(link);
        let mut look = Vec::new();
        if now != pairs {
            pairs = now;
            look.clone_from(&here);
        }
        let mut tell = false;
        if some {
            for (added, service) in std::mem::take(&mut *batch) {
                here.retain(|s| *s != service);
                if added {
                    here.push(service.clone());
                    if !look.contains(&service) {
                        look.push(service);
                    }
                } else {
                    // A peer went away (its last interface): the apps read it as not here.
                    tell |= !here.iter().any(|s| s.0 == service.0)
                        && tls::paired(&link.dir).contains_key(&service.0);
                }
            }
        }
        for (name, interface, domain) in look {
            tell |= found(link, &name, interface, &domain);
        }
        if tell {
            link.notice();
        }
    }
    drop(sd);
    drop(batch);
}
