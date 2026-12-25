// Tailscale Tailnet device discovery & local Tailnet IP detection for MirageDesk.
// Queries https://api.tailscale.com/api/v2/tailnet/{tailnet}/devices using the
// user's Tailscale API Key so they can 1-tap connect to any Tailnet machine via
// RDP, SSH, VNC, RustDesk Direct IP, or Moonlight.

use hbb_common::{
    libloading::Library,
    log,
    tokio::{
        io::{AsyncReadExt, AsyncWriteExt},
        net::TcpStream,
        time::timeout,
    },
};
use lazy_static::lazy_static;
use serde::{Deserialize, Deserializer, Serialize};
use std::{
    error::Error,
    ffi::{c_char, CStr, CString},
    net::{IpAddr, SocketAddr, UdpSocket},
    sync::{
        atomic::{AtomicU16, Ordering},
        Mutex, RwLock,
    },
    time::Duration,
};

type TsnetStartFn = unsafe extern "C" fn(
    dir: *const c_char,
    hostname: *const c_char,
    auth_key: *const c_char,
    control_url: *const c_char,
) -> *mut c_char;
type TsnetStatusFn = unsafe extern "C" fn() -> *mut c_char;
type TsnetStopFn = unsafe extern "C" fn() -> *mut c_char;
type TsnetLogoutFn = unsafe extern "C" fn() -> *mut c_char;
type TsnetFreeFn = unsafe extern "C" fn(p: *mut c_char);

struct TsnetLib {
    _lib: Library,
    start: TsnetStartFn,
    status: TsnetStatusFn,
    stop: TsnetStopFn,
    logout: TsnetLogoutFn,
    free: TsnetFreeFn,
}

unsafe impl Send for TsnetLib {}
unsafe impl Sync for TsnetLib {}

static TSNET_SOCKS_PORT: AtomicU16 = AtomicU16::new(0);

lazy_static! {
    static ref TSNET_LOCAL_IP: RwLock<String> = RwLock::new(String::new());
    static ref TSNET_LIB: Mutex<Option<&'static TsnetLib>> = Mutex::new(None);
}

fn load_tsnet_lib() -> Result<&'static TsnetLib, String> {
    let mut guard = TSNET_LIB
        .lock()
        .map_err(|_| "tsnet loader lock poisoned".to_owned())?;
    if let Some(lib) = *guard {
        return Ok(lib);
    }
    let lib_path = std::env::var("MIRAGE_TSNET_PATH")
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "libmirage_tsnet.so".to_owned());
    let loaded = unsafe {
        Library::new(&lib_path)
            .map_err(|e| format!("无法加载内置 Tailscale 核心库 {lib_path}: {e}"))?
    };
    let start: TsnetStartFn = unsafe {
        *loaded
            .get(b"tsnet_start\0")
            .map_err(|e| format!("missing tsnet_start: {e}"))?
    };
    let status: TsnetStatusFn = unsafe {
        *loaded
            .get(b"tsnet_status\0")
            .map_err(|e| format!("missing tsnet_status: {e}"))?
    };
    let stop: TsnetStopFn = unsafe {
        *loaded
            .get(b"tsnet_stop\0")
            .map_err(|e| format!("missing tsnet_stop: {e}"))?
    };
    let logout: TsnetLogoutFn = unsafe {
        *loaded
            .get(b"tsnet_logout\0")
            .map_err(|e| format!("missing tsnet_logout: {e}"))?
    };
    let free: TsnetFreeFn = unsafe {
        *loaded
            .get(b"tsnet_free\0")
            .map_err(|e| format!("missing tsnet_free: {e}"))?
    };
    let leaked: &'static TsnetLib = Box::leak(Box::new(TsnetLib {
        _lib: loaded,
        start,
        status,
        stop,
        logout,
        free,
    }));
    *guard = Some(leaked);
    Ok(leaked)
}

fn take_c_string(lib: &TsnetLib, ptr: *mut c_char) -> String {
    if ptr.is_null() {
        return String::new();
    }
    let s = unsafe { CStr::from_ptr(ptr).to_string_lossy().into_owned() };
    unsafe { (lib.free)(ptr) };
    s
}

fn sync_tunnel_cache(json: &str) {
    let Ok(v) = serde_json::from_str::<serde_json::Value>(json) else {
        return;
    };
    let running = v.get("running").and_then(|x| x.as_bool()).unwrap_or(false);
    let port = v
        .get("socks_port")
        .and_then(|x| x.as_u64())
        .unwrap_or(0) as u16;
    let local_ip = v
        .get("local_ip")
        .and_then(|x| x.as_str())
        .unwrap_or("")
        .to_owned();
    if running && port > 0 {
        TSNET_SOCKS_PORT.store(port, Ordering::Relaxed);
    } else {
        TSNET_SOCKS_PORT.store(0, Ordering::Relaxed);
    }
    if let Ok(mut ip_guard) = TSNET_LOCAL_IP.write() {
        if running && !local_ip.is_empty() {
            *ip_guard = local_ip;
        } else {
            ip_guard.clear();
        }
    }
}

fn tunnel_err_json(msg: &str) -> String {
    serde_json::json!({
        "ok": false,
        "running": false,
        "state": "Stopped",
        "auth_url": "",
        "local_ip": "",
        "self_name": "",
        "account": "",
        "tailnet": "",
        "socks_port": 0,
        "error": msg,
        "devices": []
    })
    .to_string()
}

fn tsnet_state_dir() -> String {
    let home = std::env::var("HOME").unwrap_or_else(|_| "/data/local/tmp".to_owned());
    format!("{home}/tsnet")
}

fn stopped_ok_json() -> String {
    serde_json::json!({
        "ok": true,
        "running": false,
        "state": "Stopped",
        "auth_url": "",
        "local_ip": "",
        "self_name": "",
        "account": "",
        "tailnet": "",
        "socks_port": 0,
        "error": "",
        "devices": []
    })
    .to_string()
}

fn clear_tsnet_state_dir(dir: &str) {
    if let Err(err) = std::fs::remove_dir_all(dir) {
        if err.kind() != std::io::ErrorKind::NotFound {
            log::warn!("failed to remove tsnet state dir {dir}: {err}");
        }
    }
}

pub fn tunnel_command_json(action: &str, params_json: &str) -> String {
    let act = action.trim();
    if matches!(act, "status" | "stop" | "logout") {
        let loaded = TSNET_LIB.lock().map(|g| g.is_some()).unwrap_or(false);
        if !loaded {
            if act == "logout" {
                let dir = tsnet_state_dir();
                clear_tsnet_state_dir(&dir);
                let res = stopped_ok_json();
                sync_tunnel_cache(&res);
                return res;
            }
            return stopped_ok_json();
        }
    }
    let lib = match load_tsnet_lib() {
        Ok(l) => l,
        Err(err) => {
            log::warn!("tailscale tunnel load failed: {err}");
            return tunnel_err_json(&err);
        }
    };
    let raw = match act {
        "start" => {
            let v: serde_json::Value = serde_json::from_str(params_json).unwrap_or_default();
            let dir = tsnet_state_dir();
            let default_hostname = if cfg!(target_os = "android") {
                "miragedesk-android"
            } else {
                "miragedesk-ohos"
            };
            let hostname = v
                .get("hostname")
                .and_then(|x| x.as_str())
                .filter(|s| !s.trim().is_empty())
                .unwrap_or(default_hostname);
            let auth_key = v.get("auth_key").and_then(|x| x.as_str()).unwrap_or("");
            let control_url = v.get("control_url").and_then(|x| x.as_str()).unwrap_or("");
            let (Ok(c_dir), Ok(c_host), Ok(c_key), Ok(c_ctrl)) = (
                CString::new(dir),
                CString::new(hostname),
                CString::new(auth_key),
                CString::new(control_url),
            ) else {
                return tunnel_err_json("invalid null byte in tailscale parameters");
            };
            unsafe { take_c_string(lib, (lib.start)(c_dir.as_ptr(), c_host.as_ptr(), c_key.as_ptr(), c_ctrl.as_ptr())) }
        }
        "status" => unsafe { take_c_string(lib, (lib.status)()) },
        "stop" => unsafe { take_c_string(lib, (lib.stop)()) },
        "logout" => {
            let out = unsafe { take_c_string(lib, (lib.logout)()) };
            clear_tsnet_state_dir(&tsnet_state_dir());
            out
        }
        other => return tunnel_err_json(&format!("unknown tunnel action: {other}")),
    };
    if raw.is_empty() {
        return tunnel_err_json("empty response from tsnet");
    }
    sync_tunnel_cache(&raw);
    raw
}

pub fn is_tailscale_host(host: &str) -> bool {
    let h = host
        .trim()
        .trim_start_matches('[')
        .trim_end_matches(']');
    if is_tailscale_cgnat(h) {
        return true;
    }
    let lower = h.to_ascii_lowercase();
    lower.starts_with("fd7a:115c:a1e0:") || lower.ends_with(".ts.net")
}

pub fn active_socks_port_for(host: &str) -> Option<u16> {
    let port = TSNET_SOCKS_PORT.load(Ordering::Relaxed);
    if port > 0 && is_tailscale_host(host) {
        Some(port)
    } else {
        None
    }
}

pub async fn connect_tcp_maybe_tsnet(
    host: &str,
    port: u16,
    timeout_dur: Duration,
) -> Result<TcpStream, String> {
    let trimmed = host.trim().trim_start_matches('[').trim_end_matches(']');
    if let Some(socks_port) = active_socks_port_for(trimmed) {
        return timeout(
            timeout_dur,
            socks5_connect(socks_port, trimmed, port),
        )
        .await
        .map_err(|_| format!("Tailscale tunnel connect timeout ({trimmed}:{port})"))?;
    }
    let addr = format_host_port(trimmed, port);
    timeout(timeout_dur, TcpStream::connect(&addr))
        .await
        .map_err(|_| format!("connect timeout ({addr}){}", tailscale_vpn_hint(trimmed)))?
        .map_err(|e| format!("connect failed ({addr}): {e}{}", tailscale_vpn_hint(trimmed)))
}

async fn socks5_connect(socks_port: u16, host: &str, port: u16) -> Result<TcpStream, String> {
    let mut stream = TcpStream::connect(("127.0.0.1", socks_port))
        .await
        .map_err(|e| format!("Tailscale SOCKS5 proxy unreachable: {e}"))?;
    let _ = stream.set_nodelay(true);
    stream
        .write_all(&[0x05, 0x01, 0x00])
        .await
        .map_err(|e| format!("SOCKS5 greeting write failed: {e}"))?;
    let mut greet = [0u8; 2];
    stream
        .read_exact(&mut greet)
        .await
        .map_err(|e| format!("SOCKS5 greeting read failed: {e}"))?;
    if greet[0] != 0x05 || greet[1] != 0x00 {
        return Err("SOCKS5 greeting rejected".to_owned());
    }
    let mut req = Vec::with_capacity(6 + host.len());
    req.extend_from_slice(&[0x05, 0x01, 0x00]);
    if let Ok(ip) = host.parse::<IpAddr>() {
        match ip {
            IpAddr::V4(v4) => {
                req.push(0x01);
                req.extend_from_slice(&v4.octets());
            }
            IpAddr::V6(v6) => {
                req.push(0x04);
                req.extend_from_slice(&v6.octets());
            }
        }
    } else {
        if host.len() > 255 {
            return Err("hostname too long for SOCKS5".to_owned());
        }
        req.push(0x03);
        req.push(host.len() as u8);
        req.extend_from_slice(host.as_bytes());
    }
    req.extend_from_slice(&port.to_be_bytes());
    stream
        .write_all(&req)
        .await
        .map_err(|e| format!("SOCKS5 connect write failed: {e}"))?;

    let mut resp = [0u8; 4];
    stream
        .read_exact(&mut resp)
        .await
        .map_err(|e| format!("SOCKS5 connect read failed: {e}"))?;
    if resp[0] != 0x05 || resp[1] != 0x00 {
        return Err(format!(
            "Tailscale 隧道无法连接 {host}:{port}（SOCKS5 错误码 {}），请确认目标节点在线且已开启对应端口",
            resp[1]
        ));
    }
    match resp[3] {
        0x01 => {
            let mut skip = [0u8; 6];
            stream
                .read_exact(&mut skip)
                .await
                .map_err(|e| format!("SOCKS5 addr drain failed: {e}"))?;
        }
        0x04 => {
            let mut skip = [0u8; 18];
            stream
                .read_exact(&mut skip)
                .await
                .map_err(|e| format!("SOCKS5 v6 addr drain failed: {e}"))?;
        }
        0x03 => {
            let mut len_buf = [0u8; 1];
            stream
                .read_exact(&mut len_buf)
                .await
                .map_err(|e| format!("SOCKS5 domain len read failed: {e}"))?;
            let mut skip = vec![0u8; len_buf[0] as usize + 2];
            stream
                .read_exact(&mut skip)
                .await
                .map_err(|e| format!("SOCKS5 domain drain failed: {e}"))?;
        }
        _ => {}
    }
    Ok(stream)
}

fn de_null_default<'de, D, T>(deserializer: D) -> Result<T, D::Error>
where
    D: Deserializer<'de>,
    T: Default + Deserialize<'de>,
{
    Ok(Option::<T>::deserialize(deserializer)?.unwrap_or_default())
}

fn format_error_chain(err: &dyn Error) -> String {
    let mut out = err.to_string();
    let mut cur = err.source();
    while let Some(src) = cur {
        out.push_str(": ");
        out.push_str(&src.to_string());
        cur = src.source();
    }
    out
}

#[derive(Debug, Deserialize)]
struct TsApiResp {
    #[serde(default, deserialize_with = "de_null_default")]
    devices: Vec<TsApiDevice>,
}

#[derive(Debug, Deserialize)]
struct TsApiDevice {
    #[serde(default, deserialize_with = "de_null_default")]
    id: String,
    #[serde(default, deserialize_with = "de_null_default")]
    name: String,
    #[serde(default, deserialize_with = "de_null_default")]
    hostname: String,
    #[serde(default, deserialize_with = "de_null_default")]
    os: String,
    #[serde(default, deserialize_with = "de_null_default")]
    addresses: Vec<String>,
    #[serde(default, deserialize_with = "de_null_default")]
    tags: Vec<String>,
    #[serde(default, rename = "lastSeen", deserialize_with = "de_null_default")]
    last_seen: String,
    #[serde(default, rename = "expires", deserialize_with = "de_null_default")]
    expires: String,
    #[serde(default, rename = "keyExpiryDisabled", deserialize_with = "de_null_default")]
    key_expiry_disabled: bool,
    #[serde(default, rename = "clientVersion", deserialize_with = "de_null_default")]
    client_version: String,
    #[serde(default, rename = "connectedToControl", deserialize_with = "de_null_default")]
    connected_to_control: bool,
}

#[derive(Debug, Serialize)]
pub struct TailscaleDeviceItem {
    pub id: String,
    pub name: String,
    pub hostname: String,
    pub os: String,
    pub ipv4: String,
    pub ipv6: String,
    pub tags: Vec<String>,
    pub online: bool,
    pub last_seen: String,
    pub expires: String,
    pub key_expiry_disabled: bool,
    pub client_version: String,
}

#[derive(Debug, Serialize)]
pub struct TailscaleListResult {
    pub ok: bool,
    pub error: String,
    pub local_ip: String,
    pub devices: Vec<TailscaleDeviceItem>,
}

pub fn list_devices_json(api_key: &str, tailnet: &str) -> String {
    let local_ip = detect_local_tailscale_ip();
    let key = api_key.trim();
    if key.is_empty() {
        return serde_json::to_string(&TailscaleListResult {
            ok: false,
            error: "Please enter a Tailscale API key (tskey-api-...)".to_owned(),
            local_ip,
            devices: vec![],
        })
        .unwrap_or_default();
    }
    // Optional custom control server / API proxy format: "https://custom.api|tailnet"
    let raw_tn = tailnet.trim();
    let (base_url, tn) = if let Some((url_part, tn_part)) = raw_tn.split_once('|') {
        let base = url_part.trim().trim_end_matches('/');
        let resolved_base = if base.starts_with("http://") || base.starts_with("https://") {
            base
        } else {
            "https://api.tailscale.com"
        };
        let resolved_tn = if tn_part.trim().is_empty() {
            "-"
        } else {
            tn_part.trim()
        };
        (resolved_base, resolved_tn)
    } else if raw_tn.is_empty() {
        ("https://api.tailscale.com", "-")
    } else {
        ("https://api.tailscale.com", raw_tn)
    };
    let url = format!("{base_url}/api/v2/tailnet/{tn}/devices");
    // Default reqwest TLS picks native-tls (vendored OpenSSL), which cannot
    // access system CA directories inside the HarmonyOS sandbox; use rustls
    // with bundled webpki roots instead.
    let mut client_builder = reqwest::blocking::Client::builder().timeout(Duration::from_secs(12));
    client_builder = match hbb_common::verifier::client_config(false) {
        Ok(tls) => client_builder.use_preconfigured_tls(tls),
        Err(_) => client_builder.use_rustls_tls(),
    };
    let client = match client_builder.build() {
        Ok(c) => c,
        Err(e) => {
            return serde_json::to_string(&TailscaleListResult {
                ok: false,
                error: format!("HTTP client error: {}", format_error_chain(&e)),
                local_ip,
                devices: vec![],
            })
            .unwrap_or_default();
        }
    };
    let resp = match client.get(&url).bearer_auth(key).send() {
        Ok(r) => r,
        Err(e) => {
            return serde_json::to_string(&TailscaleListResult {
                ok: false,
                error: format!("Tailscale API request failed: {}", format_error_chain(&e)),
                local_ip,
                devices: vec![],
            })
            .unwrap_or_default();
        }
    };
    if !resp.status().is_success() {
        let code = resp.status();
        let body = resp.text().unwrap_or_default();
        return serde_json::to_string(&TailscaleListResult {
            ok: false,
            error: format!("Tailscale API {code}: {}", body.chars().take(160).collect::<String>()),
            local_ip,
            devices: vec![],
        })
        .unwrap_or_default();
    }
    let parsed: TsApiResp = match resp.json() {
        Ok(p) => p,
        Err(e) => {
            return serde_json::to_string(&TailscaleListResult {
                ok: false,
                error: format!("Tailscale JSON parse error: {e}"),
                local_ip,
                devices: vec![],
            })
            .unwrap_or_default();
        }
    };
    let devices: Vec<TailscaleDeviceItem> = parsed
        .devices
        .into_iter()
        .map(|d| {
            let ipv4 = d
                .addresses
                .iter()
                .find(|a| !a.contains(':'))
                .cloned()
                .unwrap_or_default();
            let ipv6 = d
                .addresses
                .iter()
                .find(|a| a.contains(':'))
                .cloned()
                .unwrap_or_default();
            TailscaleDeviceItem {
                id: d.id,
                name: d.name,
                hostname: d.hostname,
                os: d.os,
                ipv4,
                ipv6,
                tags: d.tags,
                online: d.connected_to_control,
                last_seen: d.last_seen,
                expires: d.expires,
                key_expiry_disabled: d.key_expiry_disabled,
                client_version: d.client_version,
            }
        })
        .collect();

    serde_json::to_string(&TailscaleListResult {
        ok: true,
        error: String::new(),
        local_ip,
        devices,
    })
    .unwrap_or_default()
}

// Detect whether the built-in tsnet tunnel or a system 100.64.0.0/10 Tailscale VPN is active.
pub fn detect_local_tailscale_ip() -> String {
    if let Ok(ip_guard) = TSNET_LOCAL_IP.read() {
        if !ip_guard.is_empty() {
            return ip_guard.clone();
        }
    }
    for iface in default_net::get_interfaces() {
        for v4 in &iface.ipv4 {
            let ip = v4.addr.to_string();
            if is_tailscale_cgnat(&ip) {
                return ip;
            }
        }
    }
    if let Ok(sock) = UdpSocket::bind("0.0.0.0:0") {
        if sock.connect("100.100.100.100:53").is_ok() {
            if let Ok(SocketAddr::V4(v4)) = sock.local_addr() {
                let ip = v4.ip().to_string();
                if is_tailscale_cgnat(&ip) {
                    return ip;
                }
            }
        }
    }
    let Ok(text) = std::fs::read_to_string("/proc/net/fib_trie") else {
        return String::new();
    };
    let mut prev_ip = String::new();
    for line in text.lines() {
        let trimmed = line.trim();
        if let Some(rest) = trimmed.strip_prefix("|-- ") {
            if is_tailscale_cgnat(rest) {
                prev_ip = rest.to_owned();
            } else {
                prev_ip.clear();
            }
        } else if trimmed.contains("LOCAL") && !prev_ip.is_empty() {
            return prev_ip;
        }
    }
    String::new()
}

pub fn format_host_port(host: &str, port: u16) -> String {
    let h = host.trim();
    if h.contains(':') && !h.starts_with('[') {
        format!("[{h}]:{port}")
    } else {
        format!("{h}:{port}")
    }
}

pub fn tailscale_vpn_hint(host: &str) -> &'static str {
    if is_tailscale_host(host) && detect_local_tailscale_ip().is_empty() {
        "\n提示：内置 Tailscale 隧道未开启，请前往底部「组网」页登录并开启隧道。"
    } else {
        ""
    }
}

pub fn is_tailscale_cgnat(s: &str) -> bool {
    let mut parts = s.split('.');
    let Some(a) = parts.next().and_then(|x| x.parse::<u8>().ok()) else {
        return false;
    };
    let Some(b) = parts.next().and_then(|x| x.parse::<u8>().ok()) else {
        return false;
    };
    let Some(_) = parts.next().and_then(|x| x.parse::<u8>().ok()) else {
        return false;
    };
    let Some(_) = parts.next().and_then(|x| x.parse::<u8>().ok()) else {
        return false;
    };
    parts.next().is_none() && a == 100 && (64..=127).contains(&b)
}
