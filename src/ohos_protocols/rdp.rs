// Pure-Rust Microsoft RDP client (IronRDP) for MirageDesk HarmonyOS.
// Supports TLS + CredSSP/NLA authentication, bitmap/graphics decoding to
// RGBA8888 blitted directly into OH_NativeWindow, and full mouse/keyboard input.

use super::{
    emit_event, emit_peer_info, emit_ready, emit_rgba_frame,
    tailscale::connect_tcp_maybe_tsnet,
    ProtoCmd, ProtoConnectConfig,
};
use hbb_common::{
    tokio::{self, sync::mpsc},
    SessionID,
};
use ironrdp_connector::{
    BitmapConfig, ClientConnector, Config, Credentials, DesktopSize, ServerName,
};
use ironrdp_graphics::image_processing::PixelFormat;
use ironrdp_pdu::{
    gcc::{ConnectionType, KeyboardType},
    input::{
        fast_path::{FastPathInputEvent, KeyboardFlags},
        mouse::{MousePdu, PointerFlags},
    },
    rdp::{
        capability_sets::{BitmapCodecs, MajorPlatformType, RailSupportLevel},
        client_info::{PerformanceFlags, TimezoneInfo},
    },
};
use ironrdp_session::{
    image::DecodedImage,
    ActiveStageBuilder, ActiveStageOutput,
};
use ironrdp_tokio::{
    connect_begin, connect_finalize, mark_as_upgraded, FramedWrite as _, TokioFramed,
};
use std::time::{Duration, Instant};

pub async fn run_session(
    sid: SessionID,
    cfg: ProtoConnectConfig,
    mut rx: mpsc::UnboundedReceiver<ProtoCmd>,
) -> Result<(), String> {
    let port = if cfg.port == 0 { 3389 } else { cfg.port };
    let host = cfg.host.trim().to_owned();
    let req_w = if cfg.width == 0 { 1280 } else { cfg.width };
    let req_h = if cfg.height == 0 { 720 } else { cfg.height };
    let scale_factor = match cfg.rdp_scale {
        100 | 125 | 150 | 200 => cfg.rdp_scale,
        _ => 100,
    };
    let color_depth = if cfg.color_depth == 16 { 16 } else { 32 };
    let timeout_sec = cfg.connect_timeout_sec.clamp(5, 60);

    let (enable_credssp, enable_standard_rdp) = match cfg.rdp_security.to_lowercase().as_str() {
        "nla" => (true, false),
        "tls" => (false, true),
        _ => (!cfg.username.trim().is_empty(), true),
    };

    let (connection_type, performance_flags) = match cfg.rdp_perf_mode.to_lowercase().as_str() {
        "low" => (
            ConnectionType::BroadbandLow,
            PerformanceFlags::DISABLE_WALLPAPER
                | PerformanceFlags::DISABLE_FULLWINDOWDRAG
                | PerformanceFlags::DISABLE_MENUANIMATIONS
                | PerformanceFlags::DISABLE_THEMING
                | PerformanceFlags::DISABLE_CURSOR_SHADOW,
        ),
        "broadband" => (
            ConnectionType::BroadbandHigh,
            PerformanceFlags::DISABLE_WALLPAPER
                | PerformanceFlags::ENABLE_FONT_SMOOTHING
                | PerformanceFlags::ENABLE_DESKTOP_COMPOSITION,
        ),
        _ => (
            ConnectionType::Lan,
            PerformanceFlags::ENABLE_FONT_SMOOTHING
                | PerformanceFlags::ENABLE_DESKTOP_COMPOSITION,
        ),
    };

    let kbd_layout = if cfg.rdp_keyboard_layout == 0 {
        0x0409
    } else {
        cfg.rdp_keyboard_layout
    };

    let connect_started = Instant::now();
    let tcp = connect_tcp_maybe_tsnet(&host, port, Duration::from_secs(timeout_sec))
        .await
        .map_err(|e| format!("RDP {e}"))?;
    let rtt_ms = connect_started.elapsed().as_millis().clamp(1, 9999);
    let _ = tcp.set_nodelay(true);
    let local_addr = tcp
        .local_addr()
        .map_err(|e| format!("RDP local_addr failed: {e}"))?;

    let mut framed = TokioFramed::new(tcp);

    let rdp_cfg = Config {
        credentials: Credentials::UsernamePassword {
            username: cfg.username.clone(),
            password: cfg.password.clone(),
        },
        domain: if cfg.domain.trim().is_empty() {
            None
        } else {
            Some(cfg.domain.trim().to_owned())
        },
        enable_tls: true,
        enable_credssp,
        enable_standard_rdp_security: enable_standard_rdp,
        keyboard_type: KeyboardType::IBM_ENHANCED,
        keyboard_subtype: 0,
        keyboard_functional_keys_count: 12,
        keyboard_layout: kbd_layout,
        connection_type,
        ime_file_name: String::new(),
        dig_product_id: String::new(),
        desktop_size: DesktopSize {
            width: req_w,
            height: req_h,
        },
        monitor_layout: None,
        desktop_scale_factor: scale_factor,
        desktop_physical_size: None,
        desktop_orientation: None,
        device_scale_factor: None,
        monitor_extended_layout: None,
        relative_mouse_input: false,
        bitmap: Some(BitmapConfig {
            lossy_compression: cfg.rdp_lossy_compression,
            color_depth,
            codecs: BitmapCodecs(vec![]),
        }),
        client_build: 0,
        client_name: "MirageDesk".to_owned(),
        client_dir: "C:\\Windows\\System32\\mstscax.dll".to_owned(),
        alternate_shell: cfg.rdp_shell.trim().to_owned(),
        work_dir: cfg.rdp_work_dir.trim().to_owned(),
        remote_application_mode: false,
        rail_support_level: RailSupportLevel::empty(),
        platform: MajorPlatformType::UNSPECIFIED,
        hardware_id: None,
        request_data: None,
        autologon: cfg.rdp_autologon,
        enable_audio_playback: cfg.rdp_audio,
        enable_audio_capture: false,
        performance_flags,
        license_cache: None,
        timezone_info: TimezoneInfo::default(),
        compression_type: None,
        enable_server_pointer: cfg.rdp_server_pointer,
        pointer_software_rendering: cfg.rdp_server_pointer,
        multitransport_flags: None,
        support_dyn_vc_gfx_protocol: false,
    };

    let mut connector = ClientConnector::new(rdp_cfg, local_addr);
    let should_upgrade = connect_begin(&mut framed, &mut connector)
        .await
        .map_err(|e| format!("RDP handshake begin failed: {e}"))?;

    let initial_stream = framed.into_inner_no_leftover();
    let (upgraded_stream, server_cert) = ironrdp_tls::upgrade(initial_stream, &host)
        .await
        .map_err(|e| format!("RDP TLS upgrade failed: {e}"))?;
    let server_public_key = ironrdp_tls::extract_tls_server_public_key(&server_cert)
        .ok_or_else(|| "RDP server public key missing".to_owned())?
        .to_vec();

    let upgraded = mark_as_upgraded(should_upgrade, &mut connector);
    let mut framed = TokioFramed::new(upgraded_stream);

    let mut network_client = ironrdp_tokio::reqwest::ReqwestNetworkClient::new();
    let outcome = connect_finalize(
        upgraded,
        connector,
        &mut framed,
        &mut network_client,
        ServerName::new(host.clone()),
        server_public_key,
        None,
    )
    .await
    .map_err(|e| format!("RDP login/finalize failed: {e}"))?;

    let conn_result = outcome
        .into_connected()
        .map_err(|e| format!("RDP redirect unsupported: {e}"))?;

    let desk_w = conn_result.desktop_size.width;
    let desk_h = conn_result.desktop_size.height;

    let mut image = DecodedImage::new(PixelFormat::RgbA32, desk_w, desk_h);
    let mut active_stage = ActiveStageBuilder {
        static_channels: conn_result.static_channels,
        user_channel_id: conn_result.user_channel_id,
        io_channel_id: conn_result.io_channel_id,
        message_channel_id: conn_result.message_channel_id,
        share_id: conn_result.share_id,
        compression_type: conn_result.compression_type,
        enable_server_pointer: conn_result.enable_server_pointer,
        pointer_software_rendering: conn_result.pointer_software_rendering,
    }
    .build();

    emit_peer_info(
        sid,
        if cfg.username.is_empty() { &host } else { &cfg.username },
        "RDP",
        desk_w as u32,
        desk_h as u32,
    );
    emit_ready(sid, true, true);

    let mut frames_in_sec: u32 = 0;
    let mut bytes_in_sec: usize = 0;
    let mut last_stat = Instant::now();
    // Coalesce bursty RDP dirty-rect PDUs so scrolling/dragging doesn't blit the
    // entire RGBA framebuffer 50+ times per frame while sparse interactive updates
    // still flush with 0ms added latency.
    let min_frame_interval = if cfg.rdp_max_fps == 0 {
        Duration::from_millis(8)
    } else {
        Duration::from_millis((1000 / cfg.rdp_max_fps.clamp(10, 120)) as u64)
    };
    let mut dirty = false;
    let mut last_flush = Instant::now() - min_frame_interval;
    let flush_sleep = tokio::time::sleep(Duration::from_secs(3600));
    tokio::pin!(flush_sleep);

    loop {
        tokio::select! {
            biased;
            cmd = rx.recv() => {
                let Some(cmd) = cmd else { break; };
                match cmd {
                    ProtoCmd::Close => {
                        if let Ok(outputs) = active_stage.graceful_shutdown() {
                            for out in outputs {
                                if let ActiveStageOutput::ResponseFrame(bytes) = out {
                                    let _ = framed.write_all(&bytes).await;
                                }
                            }
                        }
                        break;
                    }
                    ProtoCmd::Mouse { mask, x, y, .. } => {
                        let events = map_mouse_to_rdp(mask, x, y, desk_w, desk_h);
                        if !events.is_empty() {
                            if let Ok(outputs) = active_stage.process_fastpath_input(&mut image, &events) {
                                for out in outputs {
                                    if let ActiveStageOutput::ResponseFrame(bytes) = out {
                                        let _ = framed.write_all(&bytes).await;
                                    }
                                }
                            }
                        }
                    }
                    ProtoCmd::Key { name, down, press, alt, ctrl, shift, command } => {
                        let events = map_key_to_rdp(&name, down, press, alt, ctrl, shift, command);
                        if !events.is_empty() {
                            if let Ok(outputs) = active_stage.process_fastpath_input(&mut image, &events) {
                                for out in outputs {
                                    if let ActiveStageOutput::ResponseFrame(bytes) = out {
                                        let _ = framed.write_all(&bytes).await;
                                    }
                                }
                            }
                        }
                    }
                    ProtoCmd::Text(text) => {
                        let mut events = Vec::new();
                        for u in text.encode_utf16() {
                            events.push(FastPathInputEvent::UnicodeKeyboardEvent(
                                KeyboardFlags::empty(),
                                u,
                            ));
                            events.push(FastPathInputEvent::UnicodeKeyboardEvent(
                                KeyboardFlags::RELEASE,
                                u,
                            ));
                        }
                        if !events.is_empty() {
                            if let Ok(outputs) = active_stage.process_fastpath_input(&mut image, &events) {
                                for out in outputs {
                                    if let ActiveStageOutput::ResponseFrame(bytes) = out {
                                        let _ = framed.write_all(&bytes).await;
                                    }
                                }
                            }
                        }
                    }
                    ProtoCmd::Refresh => {
                        emit_rgba_frame(
                            image.data(),
                            image.width() as u32,
                            image.height() as u32,
                        );
                        dirty = false;
                        last_flush = Instant::now();
                    }
                    _ => {}
                }
            }
            _ = &mut flush_sleep, if dirty => {
                emit_rgba_frame(
                    image.data(),
                    image.width() as u32,
                    image.height() as u32,
                );
                dirty = false;
                last_flush = Instant::now();
                frames_in_sec += 1;
                if last_stat.elapsed() >= Duration::from_secs(1) {
                    let elapsed_ms = last_stat.elapsed().as_millis().max(1) as f32;
                    let kb_per_sec = (bytes_in_sec as f32 * 1000.0 / elapsed_ms) / 1024.0;
                    emit_event(
                        sid,
                        "update_quality_status",
                        &[
                            ("fps", serde_json::json!(format!("{frames_in_sec}"))),
                            ("delay", serde_json::json!(format!("{rtt_ms}ms"))),
                            ("speed", serde_json::json!(format!("{kb_per_sec:.2}kB/s"))),
                            ("codec_format", serde_json::json!(format!("RDP {color_depth}b"))),
                        ],
                    );
                    frames_in_sec = 0;
                    bytes_in_sec = 0;
                    last_stat = Instant::now();
                }
            }
            pdu = framed.read_pdu() => {
                let (action, payload) = pdu.map_err(|e| format!("RDP stream read error: {e}"))?;
                bytes_in_sec += payload.len();
                let outputs = active_stage
                    .process(&mut image, action, &payload, None)
                    .map_err(|e| format!("RDP process error: {e}"))?;
                let mut got_gfx = false;
                for out in outputs {
                    match out {
                        ActiveStageOutput::ResponseFrame(bytes) => {
                            framed
                                .write_all(&bytes)
                                .await
                                .map_err(|e| format!("RDP write error: {e}"))?;
                        }
                        ActiveStageOutput::GraphicsUpdate(_region) => {
                            got_gfx = true;
                        }
                        ActiveStageOutput::Terminate(_reason) => {
                            return Ok(());
                        }
                        _ => {}
                    }
                }
                if got_gfx {
                    let elapsed = last_flush.elapsed();
                    if elapsed >= min_frame_interval {
                        emit_rgba_frame(
                            image.data(),
                            image.width() as u32,
                            image.height() as u32,
                        );
                        dirty = false;
                        last_flush = Instant::now();
                        frames_in_sec += 1;
                        if last_stat.elapsed() >= Duration::from_secs(1) {
                            let elapsed_ms = last_stat.elapsed().as_millis().max(1) as f32;
                            let kb_per_sec = (bytes_in_sec as f32 * 1000.0 / elapsed_ms) / 1024.0;
                            emit_event(
                                sid,
                                "update_quality_status",
                                &[
                                    ("fps", serde_json::json!(format!("{frames_in_sec}"))),
                                    ("delay", serde_json::json!(format!("{rtt_ms}ms"))),
                                    ("speed", serde_json::json!(format!("{kb_per_sec:.2}kB/s"))),
                                    ("codec_format", serde_json::json!(format!("RDP {color_depth}b"))),
                                ],
                            );
                            frames_in_sec = 0;
                            bytes_in_sec = 0;
                            last_stat = Instant::now();
                        }
                    } else if !dirty {
                        dirty = true;
                        flush_sleep.as_mut().reset(tokio::time::Instant::now() + (min_frame_interval - elapsed));
                    }
                }
            }
        }
    }

    Ok(())
}

fn map_mouse_to_rdp(mask: i32, x: i32, y: i32, desk_w: u16, desk_h: u16) -> Vec<FastPathInputEvent> {
    let ev_type = mask & 0x07;
    let buttons = (mask >> 3) & 0x1f;
    let px = x.clamp(0, desk_w.saturating_sub(1) as i32) as u16;
    let py = y.clamp(0, desk_h.saturating_sub(1) as i32) as u16;

    if ev_type == 3 {
        let mut flags = PointerFlags::VERTICAL_WHEEL;
        let units = (y.clamp(-10, 10) * 120) as i16;
        let rot = (units as u16) & 0x01ff;
        if units < 0 {
            flags |= PointerFlags::WHEEL_NEGATIVE;
        }
        return vec![FastPathInputEvent::MouseEvent(MousePdu {
            flags,
            number_of_wheel_rotation_units: rot as i16,
            x_position: px,
            y_position: py,
        })];
    }

    let mut flags = PointerFlags::empty();
    if ev_type == 0 {
        flags |= PointerFlags::MOVE;
    } else {
        if ev_type == 1 {
            flags |= PointerFlags::DOWN;
        }
        if buttons & 0x01 != 0 {
            flags |= PointerFlags::LEFT_BUTTON;
        } else if buttons & 0x02 != 0 {
            flags |= PointerFlags::RIGHT_BUTTON;
        } else if buttons & 0x04 != 0 {
            flags |= PointerFlags::MIDDLE_BUTTON_OR_WHEEL;
        }
    }

    vec![FastPathInputEvent::MouseEvent(MousePdu {
        flags,
        number_of_wheel_rotation_units: 0,
        x_position: px,
        y_position: py,
    })]
}

fn map_key_to_rdp(
    name: &str,
    down: bool,
    press: bool,
    alt: bool,
    ctrl: bool,
    shift: bool,
    command: bool,
) -> Vec<FastPathInputEvent> {
    let mut out = Vec::new();
    let Some((sc, ext)) = name_to_scancode(name) else {
        if name.chars().count() == 1 {
            if let Some(u) = name.encode_utf16().next() {
                if press || down {
                    out.push(FastPathInputEvent::UnicodeKeyboardEvent(KeyboardFlags::empty(), u));
                }
                if press || !down {
                    out.push(FastPathInputEvent::UnicodeKeyboardEvent(KeyboardFlags::RELEASE, u));
                }
            }
        }
        return out;
    };

    let push_sc = |v: &mut Vec<FastPathInputEvent>, code: u8, is_ext: bool, is_down: bool| {
        let mut flags = if is_down {
            KeyboardFlags::empty()
        } else {
            KeyboardFlags::RELEASE
        };
        if is_ext {
            flags |= KeyboardFlags::EXTENDED;
        }
        v.push(FastPathInputEvent::KeyboardEvent(flags, code));
    };

    if press {
        if ctrl { push_sc(&mut out, 0x1d, false, true); }
        if alt { push_sc(&mut out, 0x38, false, true); }
        if shift { push_sc(&mut out, 0x2a, false, true); }
        if command { push_sc(&mut out, 0x5b, true, true); }
        push_sc(&mut out, sc, ext, true);
        push_sc(&mut out, sc, ext, false);
        if command { push_sc(&mut out, 0x5b, true, false); }
        if shift { push_sc(&mut out, 0x2a, false, false); }
        if alt { push_sc(&mut out, 0x38, false, false); }
        if ctrl { push_sc(&mut out, 0x1d, false, false); }
    } else {
        push_sc(&mut out, sc, ext, down);
    }
    out
}

fn name_to_scancode(name: &str) -> Option<(u8, bool)> {
    match name {
        "VK_ESCAPE" => Some((0x01, false)),
        "1" | "!" => Some((0x02, false)),
        "2" | "@" => Some((0x03, false)),
        "3" | "#" => Some((0x04, false)),
        "4" | "$" => Some((0x05, false)),
        "5" | "%" => Some((0x06, false)),
        "6" | "^" => Some((0x07, false)),
        "7" | "&" => Some((0x08, false)),
        "8" | "*" => Some((0x09, false)),
        "9" | "(" => Some((0x0a, false)),
        "0" | ")" => Some((0x0b, false)),
        "-" | "_" => Some((0x0c, false)),
        "=" | "+" => Some((0x0d, false)),
        "VK_BACK" => Some((0x0e, false)),
        "VK_TAB" => Some((0x0f, false)),
        "q" | "Q" => Some((0x10, false)),
        "w" | "W" => Some((0x11, false)),
        "e" | "E" => Some((0x12, false)),
        "r" | "R" => Some((0x13, false)),
        "t" | "T" => Some((0x14, false)),
        "y" | "Y" => Some((0x15, false)),
        "u" | "U" => Some((0x16, false)),
        "i" | "I" => Some((0x17, false)),
        "o" | "O" => Some((0x18, false)),
        "p" | "P" => Some((0x19, false)),
        "[" | "{" => Some((0x1a, false)),
        "]" | "}" => Some((0x1b, false)),
        "VK_RETURN" => Some((0x1c, false)),
        "VK_CONTROL" => Some((0x1d, false)),
        "RControl" => Some((0x1d, true)),
        "a" | "A" => Some((0x1e, false)),
        "s" | "S" => Some((0x1f, false)),
        "d" | "D" => Some((0x20, false)),
        "f" | "F" => Some((0x21, false)),
        "g" | "G" => Some((0x22, false)),
        "h" | "H" => Some((0x23, false)),
        "j" | "J" => Some((0x24, false)),
        "k" | "K" => Some((0x25, false)),
        "l" | "L" => Some((0x26, false)),
        ";" | ":" => Some((0x27, false)),
        "'" | "\"" => Some((0x28, false)),
        "`" | "~" => Some((0x29, false)),
        "VK_SHIFT" => Some((0x2a, false)),
        "\\" | "|" => Some((0x2b, false)),
        "z" | "Z" => Some((0x2c, false)),
        "x" | "X" => Some((0x2d, false)),
        "c" | "C" => Some((0x2e, false)),
        "v" | "V" => Some((0x2f, false)),
        "b" | "B" => Some((0x30, false)),
        "n" | "N" => Some((0x31, false)),
        "m" | "M" => Some((0x32, false)),
        "," | "<" => Some((0x33, false)),
        "." | ">" => Some((0x34, false)),
        "/" | "?" => Some((0x35, false)),
        "RShift" => Some((0x36, false)),
        "VK_SNAPSHOT" => Some((0x37, true)),
        "VK_MENU" => Some((0x38, false)),
        "RAlt" => Some((0x38, true)),
        " " => Some((0x39, false)),
        "VK_CAPITAL" => Some((0x3a, false)),
        "VK_F1" => Some((0x3b, false)),
        "VK_F2" => Some((0x3c, false)),
        "VK_F3" => Some((0x3d, false)),
        "VK_F4" => Some((0x3e, false)),
        "VK_F5" => Some((0x3f, false)),
        "VK_F6" => Some((0x40, false)),
        "VK_F7" => Some((0x41, false)),
        "VK_F8" => Some((0x42, false)),
        "VK_F9" => Some((0x43, false)),
        "VK_F10" => Some((0x44, false)),
        "VK_NUMLOCK" => Some((0x45, false)),
        "VK_SCROLL" => Some((0x46, false)),
        "VK_HOME" => Some((0x47, true)),
        "VK_UP" => Some((0x48, true)),
        "VK_PRIOR" => Some((0x49, true)),
        "VK_LEFT" => Some((0x4b, true)),
        "VK_RIGHT" => Some((0x4d, true)),
        "VK_END" => Some((0x4f, true)),
        "VK_DOWN" => Some((0x50, true)),
        "VK_NEXT" => Some((0x51, true)),
        "VK_INSERT" => Some((0x52, true)),
        "VK_DELETE" => Some((0x53, true)),
        "VK_F11" => Some((0x57, false)),
        "VK_F12" => Some((0x58, false)),
        "Meta" => Some((0x5b, true)),
        "RWin" => Some((0x5c, true)),
        "VK_APPS" => Some((0x5d, true)),
        _ => None,
    }
}
