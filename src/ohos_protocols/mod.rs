// Multi-protocol session manager for MirageDesk HarmonyOS.
// Routes VNC (RFB 3.8), RDP (IronRDP), SSH (russh), Moonlight/Sunshine, and
// Tailscale Tailnet API through the existing NAPI event & OH_NativeWindow RGBA
// pipeline without duplicating UI or rendering infrastructure.

use hbb_common::{log, tokio, tokio::sync::mpsc, SessionID};
use lazy_static::lazy_static;
use serde::Deserialize;
use std::{
    collections::HashMap,
    sync::RwLock,
};

pub mod lan_scan;
pub mod moonlight;
pub mod rdp;
pub mod ssh;
pub mod tailscale;
pub mod vnc;

#[derive(Debug, Clone)]
pub enum ProtoCmd {
    Mouse {
        mask: i32,
        x: i32,
        y: i32,
        alt: bool,
        ctrl: bool,
        shift: bool,
        command: bool,
    },
    Key {
        name: String,
        down: bool,
        press: bool,
        alt: bool,
        ctrl: bool,
        shift: bool,
        command: bool,
    },
    Text(String),
    Clipboard(String),
    Refresh,
    SshInput(String),
    SshResize {
        cols: u32,
        rows: u32,
    },
    VncSetOptions {
        color_depth: Option<u8>,
        compress: Option<bool>,
        max_fps: Option<u32>,
        view_only: Option<bool>,
    },
    Close,
}

#[derive(Debug, Deserialize)]
pub struct ProtoConnectConfig {
    pub protocol: String,
    pub host: String,
    #[serde(default)]
    pub port: u16,
    #[serde(default)]
    pub username: String,
    #[serde(default)]
    pub password: String,
    #[serde(default)]
    pub passphrase: String,
    #[serde(default)]
    pub domain: String,
    #[serde(default)]
    pub private_key: String,
    #[serde(default)]
    pub width: u16,
    #[serde(default)]
    pub height: u16,
    #[serde(default)]
    pub cols: u32,
    #[serde(default)]
    pub rows: u32,
    #[serde(default)]
    pub pin: String,
    #[serde(default)]
    pub app_id: String,
    #[serde(default = "default_connect_timeout")]
    pub connect_timeout_sec: u64,
    // RDP options
    #[serde(default)]
    pub rdp_scale: u32,
    #[serde(default)]
    pub color_depth: u16,
    #[serde(default = "default_rdp_security")]
    pub rdp_security: String,
    #[serde(default = "default_rdp_perf")]
    pub rdp_perf_mode: String,
    #[serde(default = "default_true")]
    pub rdp_lossy_compression: bool,
    #[serde(default = "default_rdp_kbd_layout")]
    pub rdp_keyboard_layout: u32,
    #[serde(default = "default_true")]
    pub rdp_autologon: bool,
    #[serde(default = "default_true")]
    pub rdp_server_pointer: bool,
    #[serde(default)]
    pub rdp_audio: bool,
    #[serde(default)]
    pub rdp_shell: String,
    #[serde(default)]
    pub rdp_work_dir: String,
    #[serde(default = "default_rdp_max_fps")]
    pub rdp_max_fps: u32,
    // VNC options
    #[serde(default = "default_true")]
    pub vnc_shared: bool,
    #[serde(default = "default_true")]
    pub vnc_compress: bool,
    #[serde(default = "default_vnc_color_depth")]
    pub vnc_color_depth: u8,
    #[serde(default)]
    pub vnc_view_only: bool,
    #[serde(default = "default_true")]
    pub vnc_clipboard: bool,
    #[serde(default = "default_vnc_max_fps")]
    pub vnc_max_fps: u32,
    // SSH options
    #[serde(default = "default_ssh_keepalive")]
    pub ssh_keepalive: u64,
    #[serde(default = "default_ssh_term")]
    pub ssh_term: String,
    #[serde(default = "default_ssh_timeout")]
    pub ssh_timeout_sec: u64,
    #[serde(default = "default_ssh_auth_mode")]
    pub ssh_auth_mode: String,
    #[serde(default)]
    pub ssh_startup_cmd: String,
    // Moonlight options
    #[serde(default = "default_ml_res")]
    pub ml_res: String,
    #[serde(default = "default_ml_fps")]
    pub ml_fps: u32,
    #[serde(default = "default_ml_bitrate")]
    pub ml_bitrate_kbps: u32,
    #[serde(default = "default_ml_codec")]
    pub ml_codec: String,
    #[serde(default)]
    pub ml_hdr: bool,
    #[serde(default = "default_ml_audio")]
    pub ml_audio: String,
    #[serde(default)]
    pub ml_host_audio: bool,
    #[serde(default = "default_ml_pacing")]
    pub ml_frame_pacing: String,
    #[serde(default = "default_true")]
    pub ml_sops: bool,
    #[serde(default)]
    pub ml_quit_app: bool,
}

fn default_true() -> bool {
    true
}

fn default_connect_timeout() -> u64 {
    15
}

fn default_rdp_security() -> String {
    "auto".to_owned()
}

fn default_rdp_perf() -> String {
    "lan".to_owned()
}

fn default_rdp_kbd_layout() -> u32 {
    0x0409
}

fn default_rdp_max_fps() -> u32 {
    60
}

fn default_vnc_color_depth() -> u8 {
    32
}

fn default_vnc_max_fps() -> u32 {
    30
}

fn default_ssh_keepalive() -> u64 {
    20
}

fn default_ssh_term() -> String {
    "xterm-256color".to_owned()
}

fn default_ssh_timeout() -> u64 {
    300
}

fn default_ssh_auth_mode() -> String {
    "auto".to_owned()
}

fn default_ml_res() -> String {
    "1920x1080".to_owned()
}

fn default_ml_fps() -> u32 {
    60
}

fn default_ml_bitrate() -> u32 {
    20000
}

fn default_ml_codec() -> String {
    "auto".to_owned()
}

fn default_ml_audio() -> String {
    "stereo".to_owned()
}

fn default_ml_pacing() -> String {
    "lowest_latency".to_owned()
}

lazy_static! {
    static ref PROTO_SESSIONS: RwLock<HashMap<SessionID, mpsc::UnboundedSender<ProtoCmd>>> =
        RwLock::new(HashMap::new());
}

pub fn has_session(sid: &SessionID) -> bool {
    PROTO_SESSIONS
        .read()
        .map(|m| m.contains_key(sid))
        .unwrap_or(false)
}

pub fn register_session(sid: SessionID, tx: mpsc::UnboundedSender<ProtoCmd>) {
    if let Ok(mut map) = PROTO_SESSIONS.write() {
        map.insert(sid, tx);
    }
}

pub fn unregister_session(sid: &SessionID) {
    if let Ok(mut map) = PROTO_SESSIONS.write() {
        map.remove(sid);
    }
}

fn send_cmd(sid: &SessionID, cmd: ProtoCmd) -> bool {
    let tx = PROTO_SESSIONS
        .read()
        .ok()
        .and_then(|m| m.get(sid).cloned());
    if let Some(tx) = tx {
        let _ = tx.send(cmd);
        true
    } else {
        false
    }
}

pub fn connect(config_json: &str) -> Result<SessionID, String> {
    let cfg: ProtoConnectConfig =
        serde_json::from_str(config_json).map_err(|e| format!("invalid config json: {e}"))?;
    let sid = SessionID::new_v4();
    let (tx, rx) = mpsc::unbounded_channel();
    register_session(sid, tx);

    let proto = cfg.protocol.to_lowercase();
    std::thread::spawn(move || {
        let rt = match tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
        {
            Ok(rt) => rt,
            Err(e) => {
                emit_error(sid, &format!("runtime init failed: {e}"));
                unregister_session(&sid);
                return;
            }
        };
        let res = rt.block_on(async move {
            match proto.as_str() {
                "vnc" => vnc::run_session(sid, cfg, rx).await,
                "rdp" => rdp::run_session(sid, cfg, rx).await,
                "ssh" => ssh::run_session(sid, cfg, rx).await,
                "moonlight" => moonlight::run_session(sid, cfg, rx).await,
                other => Err(format!("unsupported protocol: {other}")),
            }
        });
        if let Err(err) = res {
            log::warn!("proto session {sid} ended with error: {err}");
            emit_error(sid, &err);
        }
        emit_event(sid, "connection_closed", &[]);
        unregister_session(&sid);
    });
    Ok(sid)
}

pub fn send_mouse(
    sid: &SessionID,
    mask: i32,
    x: i32,
    y: i32,
    alt: bool,
    ctrl: bool,
    shift: bool,
    command: bool,
) -> bool {
    send_cmd(
        sid,
        ProtoCmd::Mouse {
            mask,
            x,
            y,
            alt,
            ctrl,
            shift,
            command,
        },
    )
}

pub fn send_key(
    sid: &SessionID,
    name: &str,
    down: bool,
    press: bool,
    alt: bool,
    ctrl: bool,
    shift: bool,
    command: bool,
) -> bool {
    send_cmd(
        sid,
        ProtoCmd::Key {
            name: name.to_owned(),
            down,
            press,
            alt,
            ctrl,
            shift,
            command,
        },
    )
}

pub fn send_text(sid: &SessionID, value: &str) -> bool {
    send_cmd(sid, ProtoCmd::Text(value.to_owned()))
}

pub fn send_clipboard(sid: &SessionID, value: &str) -> bool {
    send_cmd(sid, ProtoCmd::Clipboard(value.to_owned()))
}

pub fn refresh(sid: &SessionID) -> bool {
    send_cmd(sid, ProtoCmd::Refresh)
}

pub fn close(sid: &SessionID) -> bool {
    let removed = PROTO_SESSIONS
        .write()
        .ok()
        .and_then(|mut m| m.remove(sid));
    if let Some(tx) = removed {
        let _ = tx.send(ProtoCmd::Close);
        true
    } else {
        false
    }
}

pub fn handle_action(sid: &SessionID, action_json: &str) -> Result<(), String> {
    let v: serde_json::Value =
        serde_json::from_str(action_json).map_err(|e| format!("bad action json: {e}"))?;
    let kind = v.get("type").and_then(|x| x.as_str()).unwrap_or("");
    match kind {
        "ssh_input" => {
            let data = v.get("data").and_then(|x| x.as_str()).unwrap_or("");
            if send_cmd(sid, ProtoCmd::SshInput(data.to_owned())) {
                Ok(())
            } else {
                Err("session not found".to_owned())
            }
        }
        "ssh_resize" => {
            let cols = v.get("cols").and_then(|x| x.as_u64()).unwrap_or(80) as u32;
            let rows = v.get("rows").and_then(|x| x.as_u64()).unwrap_or(24) as u32;
            if send_cmd(sid, ProtoCmd::SshResize { cols, rows }) {
                Ok(())
            } else {
                Err("session not found".to_owned())
            }
        }
        "vnc_set_options" => {
            let color_depth = v
                .get("color_depth")
                .and_then(|x| x.as_u64())
                .map(|n| n as u8);
            let compress = v.get("compress").and_then(|x| x.as_bool());
            let max_fps = v.get("max_fps").and_then(|x| x.as_u64()).map(|n| n as u32);
            let view_only = v.get("view_only").and_then(|x| x.as_bool());
            if send_cmd(
                sid,
                ProtoCmd::VncSetOptions {
                    color_depth,
                    compress,
                    max_fps,
                    view_only,
                },
            ) {
                Ok(())
            } else {
                Err("session not found".to_owned())
            }
        }
        _ => Err(format!("unknown action type: {kind}")),
    }
}

pub fn emit_event(sid: SessionID, name: &str, fields: &[(&str, serde_json::Value)]) {
    crate::ohos_ffi::push_event_for_session(sid, name, fields);
}

pub fn emit_error(sid: SessionID, msg: &str) {
    emit_event(
        sid,
        "msgbox",
        &[
            ("type", serde_json::json!("error")),
            ("text", serde_json::json!(msg)),
            ("hasRetry", serde_json::json!(false)),
        ],
    );
}

pub fn emit_peer_info(sid: SessionID, title: &str, platform: &str, width: u32, height: u32) {
    let displays = serde_json::json!([{
        "x": 0,
        "y": 0,
        "width": width,
        "height": height,
        "cursor_embedded": true
    }])
    .to_string();
    emit_event(
        sid,
        "peer_info",
        &[
            ("username", serde_json::json!(title)),
            ("hostname", serde_json::json!(platform)),
            ("platform", serde_json::json!(platform)),
            ("current_display", serde_json::json!(0)),
            ("displays", serde_json::json!(displays)),
        ],
    );
}

pub fn emit_ready(sid: SessionID, secure: bool, direct: bool) {
    emit_event(
        sid,
        "connection_ready",
        &[
            ("secure", serde_json::json!(secure)),
            ("direct", serde_json::json!(direct)),
        ],
    );
}

pub fn emit_rgba_frame(rgba: &[u8], width: u32, height: u32) {
    crate::ohos_ffi::push_rgba_frame(0, rgba, width as i32, height as i32);
}

pub fn emit_clipboard(text: &str) {
    crate::ohos_ffi::push_clipboard_text(text);
}
