// Pure-Rust asynchronous RFB 3.8 (VNC) client for MirageDesk HarmonyOS.
// Supports RFB 3.3/3.7/3.8 handshake, Security None & VNC Auth (RFC 6143 DES),
// Raw / CopyRect / Zlib / DesktopSize encodings, mouse + wheel + X11 keysym
// input, and bidirectional clipboard, blitting RGBA8888 directly into
// OH_NativeWindow.

use super::{
    emit_clipboard, emit_event, emit_peer_info, emit_ready, emit_rgba_frame,
    tailscale::connect_tcp_maybe_tsnet,
    ProtoCmd, ProtoConnectConfig,
};
use flate2::{Decompress, FlushDecompress};
use hbb_common::{
    tokio::{
        self,
        io::{AsyncReadExt, AsyncWriteExt, BufReader},
        sync::mpsc,
    },
    SessionID,
};
use std::time::{Duration, Instant};

const ENC_RAW: i32 = 0;
const ENC_COPYRECT: i32 = 1;
const ENC_ZLIB: i32 = 6;
const ENC_DESKTOP_SIZE: i32 = -223;

pub async fn run_session(
    sid: SessionID,
    cfg: ProtoConnectConfig,
    mut rx: mpsc::UnboundedReceiver<ProtoCmd>,
) -> Result<(), String> {
    let port = if cfg.port == 0 { 5900 } else { cfg.port };
    let host = cfg.host.trim();
    let timeout_sec = cfg.connect_timeout_sec.clamp(5, 60);
    let connect_started = Instant::now();
    let mut stream = connect_tcp_maybe_tsnet(host, port, Duration::from_secs(timeout_sec))
        .await
        .map_err(|e| format!("VNC {e}"))?;
    let rtt_ms = connect_started.elapsed().as_millis().clamp(1, 9999);
    let _ = stream.set_nodelay(true);

    // 1. ProtocolVersion handshake
    let mut ver_buf = [0u8; 12];
    stream
        .read_exact(&mut ver_buf)
        .await
        .map_err(|e| format!("VNC version read failed: {e}"))?;
    let ver_str = String::from_utf8_lossy(&ver_buf);
    if !ver_str.starts_with("RFB ") {
        return Err(format!("not a VNC server: {ver_str}"));
    }
    let minor: u32 = ver_str.get(8..11).and_then(|s| s.parse().ok()).unwrap_or(8);
    let reply_ver: &[u8; 12] = if minor >= 8 {
        b"RFB 003.008\n"
    } else if minor >= 7 {
        b"RFB 003.007\n"
    } else {
        b"RFB 003.003\n"
    };
    stream
        .write_all(reply_ver)
        .await
        .map_err(|e| format!("VNC version write failed: {e}"))?;

    // 2. Security handshake
    let chosen_sec = if minor >= 7 {
        let mut count_buf = [0u8; 1];
        stream
            .read_exact(&mut count_buf)
            .await
            .map_err(|e| format!("VNC sec count failed: {e}"))?;
        let count = count_buf[0] as usize;
        if count == 0 {
            let reason = read_vnc_string(&mut stream).await.unwrap_or_default();
            return Err(format!("VNC server rejected connection: {reason}"));
        }
        let mut types = vec![0u8; count];
        stream
            .read_exact(&mut types)
            .await
            .map_err(|e| format!("VNC sec types failed: {e}"))?;
        let sec = if types.contains(&1) && cfg.password.is_empty() {
            1u8
        } else if types.contains(&2) {
            2u8
        } else if types.contains(&1) {
            1u8
        } else {
            return Err(format!(
                "unsupported VNC security types: {types:?} (enable VNC Password or None)"
            ));
        };
        stream
            .write_all(&[sec])
            .await
            .map_err(|e| format!("VNC sec select failed: {e}"))?;
        sec
    } else {
        let mut sec_buf = [0u8; 4];
        stream
            .read_exact(&mut sec_buf)
            .await
            .map_err(|e| format!("VNC 3.3 sec read failed: {e}"))?;
        let sec = u32::from_be_bytes(sec_buf);
        if sec == 0 {
            let reason = read_vnc_string(&mut stream).await.unwrap_or_default();
            return Err(format!("VNC server rejected connection: {reason}"));
        }
        sec as u8
    };

    if chosen_sec == 2 {
        let mut challenge = [0u8; 16];
        stream
            .read_exact(&mut challenge)
            .await
            .map_err(|e| format!("VNC auth challenge read failed: {e}"))?;
        let response = vnc_des_challenge(&cfg.password, &challenge)?;
        stream
            .write_all(&response)
            .await
            .map_err(|e| format!("VNC auth response write failed: {e}"))?;
    }

    if chosen_sec == 2 || minor >= 8 {
        let mut status_buf = [0u8; 4];
        stream
            .read_exact(&mut status_buf)
            .await
            .map_err(|e| format!("VNC auth status read failed: {e}"))?;
        let status = u32::from_be_bytes(status_buf);
        if status != 0 {
            let reason = if minor >= 8 {
                read_vnc_string(&mut stream).await.unwrap_or_default()
            } else {
                "authentication failed".to_owned()
            };
            return Err(format!("VNC auth failed: {reason}"));
        }
    }

    // 3. ClientInit (shared flag from user VNC settings)
    stream
        .write_all(&[if cfg.vnc_shared { 1u8 } else { 0u8 }])
        .await
        .map_err(|e| format!("VNC ClientInit failed: {e}"))?;

    // 4. ServerInit
    let mut init_hdr = [0u8; 24];
    stream
        .read_exact(&mut init_hdr)
        .await
        .map_err(|e| format!("VNC ServerInit failed: {e}"))?;
    let mut fb_w = u16::from_be_bytes([init_hdr[0], init_hdr[1]]) as usize;
    let mut fb_h = u16::from_be_bytes([init_hdr[2], init_hdr[3]]) as usize;
    let name_len = u32::from_be_bytes([init_hdr[20], init_hdr[21], init_hdr[22], init_hdr[23]]) as usize;
    let mut name_bytes = vec![0u8; name_len.min(1024)];
    if !name_bytes.is_empty() {
        stream
            .read_exact(&mut name_bytes)
            .await
            .map_err(|e| format!("VNC desktop name failed: {e}"))?;
    }
    let desktop_name = String::from_utf8_lossy(&name_bytes).to_string();
    if fb_w == 0 || fb_h == 0 {
        return Err("VNC server reported 0x0 framebuffer".to_owned());
    }

    // 5. Request pixel format matching user's bandwidth/color depth setting:
    // 32bpp RGBA8888 (true color), 16bpp RGB565 (half bandwidth), or 8bpp RGB332 (low bandwidth).
    let mut bpp_mode: u8 = normalize_bpp(cfg.vnc_color_depth);
    let mut bytes_per_pixel: usize = (bpp_mode / 8) as usize;
    let set_pf = build_pixel_format(bpp_mode);
    stream
        .write_all(&set_pf)
        .await
        .map_err(|e| format!("VNC SetPixelFormat failed: {e}"))?;

    // 6. SetEncodings: prefer Zlib when compression is enabled, else Raw for LAN
    let mut vnc_compress = cfg.vnc_compress;
    let mut vnc_view_only = cfg.vnc_view_only;
    let enc_msg = build_encodings_msg(vnc_compress);
    stream
        .write_all(&enc_msg)
        .await
        .map_err(|e| format!("VNC SetEncodings failed: {e}"))?;

    emit_peer_info(
        sid,
        if desktop_name.is_empty() { &cfg.host } else { &desktop_name },
        "VNC",
        fb_w as u32,
        fb_h as u32,
    );
    emit_ready(sid, false, true);

    // Split stream and buffer reads (64KB) to eliminate per-rect tiny syscalls.
    let (read_half, mut writer) = stream.into_split();
    let mut reader = BufReader::with_capacity(64 * 1024, read_half);

    // Initial full framebuffer request
    send_fb_update_req(&mut writer, false, fb_w as u16, fb_h as u16).await?;
    let mut fbu_in_flight = true;
    let mut fbu_in_flight_incremental = false;
    let mut pending_bpp: Option<u8> = None;
    let mut pending_compress: Option<bool> = None;
    let mut pending_full_refresh = false;

    let mut fb = vec![0u8; fb_w * fb_h * 4];
    let mut scratch_raw: Vec<u8> = Vec::new();
    let mut scratch_zbuf: Vec<u8> = Vec::new();
    let mut scratch_out: Vec<u8> = Vec::new();
    let mut scratch_copy: Vec<u8> = Vec::new();
    let mut zlib_dec = Decompress::new(true);
    let mut btn_mask: u8 = 0;
    let mut frames_in_sec: u32 = 0;
    let mut bytes_in_sec: usize = 0;
    let mut last_stat = Instant::now();
    let mut last_frame_time = Instant::now();
    let mut min_frame_interval = if cfg.vnc_max_fps == 0 {
        Duration::ZERO
    } else {
        Duration::from_millis((1000 / cfg.vnc_max_fps.clamp(5, 60)) as u64)
    };
    let mut fbu_pending = false;
    let mut fbu_incremental = true;
    let fbu_sleep = tokio::time::sleep(Duration::from_secs(3600));
    tokio::pin!(fbu_sleep);
    let mut enc_label = if vnc_compress { "Zlib" } else { "Raw" };
    let mut msg_type = [0u8; 1];

    loop {
        tokio::select! {
            biased;
            cmd = rx.recv() => {
                let Some(cmd) = cmd else { break; };
                match cmd {
                    ProtoCmd::Close => break,
                    ProtoCmd::Refresh => {
                        fbu_pending = false;
                        if !fbu_in_flight || (fbu_in_flight_incremental && pending_bpp.is_none()) {
                            send_fb_update_req(&mut writer, false, fb_w as u16, fb_h as u16).await?;
                            fbu_in_flight = true;
                            fbu_in_flight_incremental = false;
                        } else {
                            pending_full_refresh = true;
                        }
                    }
                    ProtoCmd::VncSetOptions {
                        color_depth,
                        compress,
                        max_fps,
                        view_only,
                    } => {
                        if let Some(depth) = color_depth {
                            let next_bpp = normalize_bpp(depth);
                            if next_bpp != bpp_mode {
                                pending_bpp = Some(next_bpp);
                            } else {
                                pending_bpp = None;
                            }
                        }
                        if let Some(c) = compress {
                            if c != vnc_compress {
                                pending_compress = Some(c);
                            } else {
                                pending_compress = None;
                            }
                        }
                        if let Some(fps) = max_fps {
                            min_frame_interval = if fps == 0 {
                                Duration::ZERO
                            } else {
                                Duration::from_millis((1000 / fps.clamp(5, 60)) as u64)
                            };
                        }
                        if let Some(vo) = view_only {
                            vnc_view_only = vo;
                        }
                        // Only apply pixel format / encoding changes when no FramebufferUpdate
                        // is in flight so an already-sent server frame cannot misalign the stream.
                        if !fbu_in_flight && (pending_bpp.is_some() || pending_compress.is_some()) {
                            if let Some(next_bpp) = pending_bpp.take() {
                                bpp_mode = next_bpp;
                                bytes_per_pixel = (bpp_mode / 8) as usize;
                                let set_pf = build_pixel_format(bpp_mode);
                                writer
                                    .write_all(&set_pf)
                                    .await
                                    .map_err(|e| format!("VNC SetPixelFormat failed: {e}"))?;
                            }
                            if let Some(next_compress) = pending_compress.take() {
                                vnc_compress = next_compress;
                                enc_label = if vnc_compress { "Zlib" } else { "Raw" };
                                let enc_msg = build_encodings_msg(vnc_compress);
                                writer
                                    .write_all(&enc_msg)
                                    .await
                                    .map_err(|e| format!("VNC SetEncodings failed: {e}"))?;
                            }
                            fbu_pending = false;
                            send_fb_update_req(&mut writer, false, fb_w as u16, fb_h as u16).await?;
                            fbu_in_flight = true;
                            fbu_in_flight_incremental = false;
                            let elapsed_ms = last_stat.elapsed().as_millis().max(1) as f32;
                            let kb_per_sec = (bytes_in_sec as f32 * 1000.0 / elapsed_ms) / 1024.0;
                            emit_event(
                                sid,
                                "update_quality_status",
                                &[
                                    ("fps", serde_json::json!(format!("{frames_in_sec}"))),
                                    ("delay", serde_json::json!(format!("{rtt_ms}ms"))),
                                    ("speed", serde_json::json!(format!("{kb_per_sec:.2}kB/s"))),
                                    ("codec_format", serde_json::json!(format!("RFB {enc_label} {bpp_mode}b"))),
                                ],
                            );
                        } else if fbu_in_flight
                            && fbu_in_flight_incremental
                            && (pending_bpp.is_some() || pending_compress.is_some())
                        {
                            // A static screen may stall an incremental FramebufferUpdate indefinitely;
                            // send a 1x1 non-incremental nudge under the current pixel format so the
                            // pending format/encoding switch applies without misaligning the stream.
                            send_fb_update_req(&mut writer, false, 1, 1).await?;
                            fbu_in_flight_incremental = false;
                        }
                    }
                    ProtoCmd::Mouse { mask, x, y, .. } => {
                        let ev_type = mask & 0x07;
                        if vnc_view_only && ev_type != 2 {
                            continue;
                        }
                        let buttons = (mask >> 3) & 0x1f;
                        let px = x.clamp(0, (fb_w.saturating_sub(1)) as i32) as u16;
                        let py = y.clamp(0, (fb_h.saturating_sub(1)) as i32) as u16;
                        if ev_type == 3 {
                            // Wheel: button 4 (bit 3) = up, button 5 (bit 4) = down
                            let wb = if y > 0 { 1u8 << 3 } else { 1u8 << 4 };
                            let steps = y.unsigned_abs().clamp(1, 5);
                            for _ in 0..steps {
                                let _ = send_pointer(&mut writer, btn_mask | wb, px, py).await;
                                let _ = send_pointer(&mut writer, btn_mask, px, py).await;
                            }
                        } else {
                            let mut vnc_btn = 0u8;
                            if buttons & 0x01 != 0 { vnc_btn |= 0x01; } // left
                            if buttons & 0x04 != 0 { vnc_btn |= 0x02; } // middle
                            if buttons & 0x02 != 0 { vnc_btn |= 0x04; } // right
                            if ev_type == 1 {
                                btn_mask |= vnc_btn;
                            } else if ev_type == 2 {
                                btn_mask &= !vnc_btn;
                            } else if ev_type == 0 && buttons != 0 {
                                btn_mask = vnc_btn;
                            }
                            let _ = send_pointer(&mut writer, btn_mask, px, py).await;
                        }
                    }
                    ProtoCmd::Key { name, down, press, alt, ctrl, shift, command } => {
                        if vnc_view_only {
                            continue;
                        }
                        if let Some(seq) = special_combo_events(&name) {
                            if press || down {
                                for &(is_down, ks) in seq {
                                    let _ = send_key_event(&mut writer, is_down, ks).await;
                                }
                            }
                        } else if let Some(ks) = name_to_x11_keysym(&name) {
                            let _ = send_key_with_mods(&mut writer, ks, down, press, alt, ctrl, shift, command).await;
                        }
                    }
                    ProtoCmd::Text(text) => {
                        if vnc_view_only {
                            continue;
                        }
                        for ch in text.chars() {
                            let ks = char_to_x11_keysym(ch);
                            if ks != 0 {
                                let _ = send_key_event(&mut writer, true, ks).await;
                                let _ = send_key_event(&mut writer, false, ks).await;
                            }
                        }
                    }
                    ProtoCmd::Clipboard(text) => {
                        if !cfg.vnc_clipboard {
                            continue;
                        }
                        let bytes = text.as_bytes();
                        let mut pkt = Vec::with_capacity(8 + bytes.len());
                        pkt.extend_from_slice(&[6, 0, 0, 0]);
                        pkt.extend_from_slice(&(bytes.len() as u32).to_be_bytes());
                        pkt.extend_from_slice(bytes);
                        let _ = writer.write_all(&pkt).await;
                    }
                    _ => {}
                }
            }
            _ = &mut fbu_sleep, if fbu_pending => {
                fbu_pending = false;
                last_frame_time = Instant::now();
                send_fb_update_req(&mut writer, fbu_incremental, fb_w as u16, fb_h as u16).await?;
                fbu_in_flight = true;
                fbu_in_flight_incremental = fbu_incremental;
            }
            read_res = reader.read_exact(&mut msg_type) => {
                read_res.map_err(|e| format!("VNC read error: {e}"))?;
                match msg_type[0] {
                    0 => {
                        // FramebufferUpdate
                        let mut hdr = [0u8; 3];
                        reader.read_exact(&mut hdr).await.map_err(|e| format!("VNC fb hdr: {e}"))?;
                        bytes_in_sec += 4;
                        let n_rects = u16::from_be_bytes([hdr[1], hdr[2]]);
                        let mut resized = false;
                        for _ in 0..n_rects {
                            let mut rh = [0u8; 12];
                            reader.read_exact(&mut rh).await.map_err(|e| format!("VNC rect hdr: {e}"))?;
                            bytes_in_sec += 12;
                            let rx = u16::from_be_bytes([rh[0], rh[1]]) as usize;
                            let ry = u16::from_be_bytes([rh[2], rh[3]]) as usize;
                            let rw = u16::from_be_bytes([rh[4], rh[5]]) as usize;
                            let rh_px = u16::from_be_bytes([rh[6], rh[7]]) as usize;
                            let enc = i32::from_be_bytes([rh[8], rh[9], rh[10], rh[11]]);

                            match enc {
                                ENC_DESKTOP_SIZE => {
                                    if rw > 0 && rh_px > 0 {
                                        fb_w = rw;
                                        fb_h = rh_px;
                                        fb = vec![0u8; fb_w * fb_h * 4];
                                        resized = true;
                                        emit_event(
                                            sid,
                                            "switch_display",
                                            &[
                                                ("display", serde_json::json!(0)),
                                                ("width", serde_json::json!(fb_w)),
                                                ("height", serde_json::json!(fb_h)),
                                                ("cursor_embedded", serde_json::json!(true)),
                                            ],
                                        );
                                    }
                                }
                                ENC_RAW => {
                                    let byte_len = rw * rh_px * bytes_per_pixel;
                                    scratch_raw.resize(byte_len, 0);
                                    reader.read_exact(&mut scratch_raw).await.map_err(|e| format!("VNC raw: {e}"))?;
                                    bytes_in_sec += byte_len;
                                    blit_rect_bpp(&mut fb, fb_w, fb_h, rx, ry, rw, rh_px, &scratch_raw, bpp_mode);
                                }
                                ENC_COPYRECT => {
                                    let mut src = [0u8; 4];
                                    reader.read_exact(&mut src).await.map_err(|e| format!("VNC copyrect: {e}"))?;
                                    bytes_in_sec += 4;
                                    let sx = u16::from_be_bytes([src[0], src[1]]) as usize;
                                    let sy = u16::from_be_bytes([src[2], src[3]]) as usize;
                                    copy_rect(&mut fb, fb_w, fb_h, sx, sy, rx, ry, rw, rh_px, &mut scratch_copy);
                                }
                                ENC_ZLIB => {
                                    let mut len_buf = [0u8; 4];
                                    reader.read_exact(&mut len_buf).await.map_err(|e| format!("VNC zlib len: {e}"))?;
                                    let zlen = u32::from_be_bytes(len_buf) as usize;
                                    scratch_zbuf.resize(zlen, 0);
                                    reader.read_exact(&mut scratch_zbuf).await.map_err(|e| format!("VNC zlib data: {e}"))?;
                                    bytes_in_sec += 4 + zlen;
                                    let expected = rw * rh_px * bytes_per_pixel;
                                    scratch_out.resize(expected, 0);
                                    let before_out = zlib_dec.total_out();
                                    let mut consumed = 0usize;
                                    while ((zlib_dec.total_out() - before_out) as usize) < expected && consumed < scratch_zbuf.len() {
                                        let in_before = zlib_dec.total_in();
                                        let out_pos = (zlib_dec.total_out() - before_out) as usize;
                                        zlib_dec
                                            .decompress(&scratch_zbuf[consumed..], &mut scratch_out[out_pos..], FlushDecompress::Sync)
                                            .map_err(|e| format!("VNC zlib inflate: {e}"))?;
                                        let used = (zlib_dec.total_in() - in_before) as usize;
                                        if used == 0 {
                                            break;
                                        }
                                        consumed += used;
                                    }
                                    blit_rect_bpp(&mut fb, fb_w, fb_h, rx, ry, rw, rh_px, &scratch_out, bpp_mode);
                                }
                                other => {
                                    return Err(format!("unexpected VNC encoding: {other}"));
                                }
                            }
                        }
                        fbu_in_flight = false;
                        fbu_in_flight_incremental = false;
                        emit_rgba_frame(&fb, fb_w as u32, fb_h as u32);
                        frames_in_sec += 1;
                        let mut applied_pending_opt = false;
                        if pending_bpp.is_some() || pending_compress.is_some() {
                            if let Some(next_bpp) = pending_bpp.take() {
                                bpp_mode = next_bpp;
                                bytes_per_pixel = (bpp_mode / 8) as usize;
                                let set_pf = build_pixel_format(bpp_mode);
                                writer
                                    .write_all(&set_pf)
                                    .await
                                    .map_err(|e| format!("VNC SetPixelFormat failed: {e}"))?;
                            }
                            if let Some(next_compress) = pending_compress.take() {
                                vnc_compress = next_compress;
                                enc_label = if vnc_compress { "Zlib" } else { "Raw" };
                                let enc_msg = build_encodings_msg(vnc_compress);
                                writer
                                    .write_all(&enc_msg)
                                    .await
                                    .map_err(|e| format!("VNC SetEncodings failed: {e}"))?;
                            }
                            applied_pending_opt = true;
                        }
                        if applied_pending_opt || last_stat.elapsed() >= Duration::from_secs(1) {
                            let elapsed_ms = last_stat.elapsed().as_millis().max(1) as f32;
                            let kb_per_sec = (bytes_in_sec as f32 * 1000.0 / elapsed_ms) / 1024.0;
                            emit_event(
                                sid,
                                "update_quality_status",
                                &[
                                    ("fps", serde_json::json!(format!("{frames_in_sec}"))),
                                    ("delay", serde_json::json!(format!("{rtt_ms}ms"))),
                                    ("speed", serde_json::json!(format!("{kb_per_sec:.2}kB/s"))),
                                    ("codec_format", serde_json::json!(format!("RFB {enc_label} {bpp_mode}b"))),
                                ],
                            );
                            if last_stat.elapsed() >= Duration::from_secs(1) {
                                frames_in_sec = 0;
                                bytes_in_sec = 0;
                                last_stat = Instant::now();
                            }
                        }
                        let force_full =
                            resized || applied_pending_opt || std::mem::take(&mut pending_full_refresh);
                        let since_last = last_frame_time.elapsed();
                        if force_full || min_frame_interval.is_zero() || since_last >= min_frame_interval {
                            last_frame_time = Instant::now();
                            fbu_pending = false;
                            send_fb_update_req(&mut writer, !force_full, fb_w as u16, fb_h as u16).await?;
                            fbu_in_flight = true;
                            fbu_in_flight_incremental = !force_full;
                        } else {
                            // Non-blocking frame pacing so input commands stay 0ms responsive.
                            fbu_incremental = !force_full;
                            fbu_pending = true;
                            fbu_sleep.as_mut().reset(tokio::time::Instant::now() + (min_frame_interval - since_last));
                        }
                    }
                    1 => {
                        // SetColourMapEntries
                        let mut hdr = [0u8; 5];
                        reader.read_exact(&mut hdr).await.map_err(|e| format!("VNC cmap: {e}"))?;
                        let n = u16::from_be_bytes([hdr[3], hdr[4]]) as usize;
                        scratch_raw.resize(n * 6, 0);
                        reader.read_exact(&mut scratch_raw).await.map_err(|e| format!("VNC cmap skip: {e}"))?;
                    }
                    2 => {
                        // Bell
                    }
                    3 => {
                        // ServerCutText
                        let mut pad = [0u8; 3];
                        reader.read_exact(&mut pad).await.map_err(|e| format!("VNC cut pad: {e}"))?;
                        let text = read_vnc_string(&mut reader).await?;
                        if cfg.vnc_clipboard && !text.is_empty() {
                            emit_clipboard(&text);
                        }
                    }
                    other => {
                        return Err(format!("unknown VNC server msg type: {other}"));
                    }
                }
            }
        }
    }

    Ok(())
}

fn normalize_bpp(depth: u8) -> u8 {
    match depth {
        8 => 8,
        16 => 16,
        _ => 32,
    }
}

fn build_pixel_format(bpp_mode: u8) -> [u8; 20] {
    match bpp_mode {
        8 => [
            0, 0, 0, 0,
            8, 8, 0, 1,
            0, 7,   // red-max = 7 (3 bits)
            0, 7,   // green-max = 7 (3 bits)
            0, 3,   // blue-max = 3 (2 bits)
            5, 2, 0,
            0, 0, 0,
        ],
        16 => [
            0, 0, 0, 0,
            16, 16, 0, 1,
            0, 31,  // red-max = 31 (5 bits)
            0, 63,  // green-max = 63 (6 bits)
            0, 31,  // blue-max = 31 (5 bits)
            11, 5, 0,
            0, 0, 0,
        ],
        _ => [
            0, 0, 0, 0,
            32, 24, 0, 1,
            0, 255,
            0, 255,
            0, 255,
            0, 8, 16,
            0, 0, 0,
        ],
    }
}

fn build_encodings_msg(compress: bool) -> Vec<u8> {
    let encs: &[i32] = if compress {
        &[ENC_COPYRECT, ENC_ZLIB, ENC_RAW, ENC_DESKTOP_SIZE]
    } else {
        &[ENC_COPYRECT, ENC_RAW, ENC_DESKTOP_SIZE]
    };
    let mut enc_msg = Vec::with_capacity(4 + encs.len() * 4);
    enc_msg.push(2);
    enc_msg.push(0);
    enc_msg.extend_from_slice(&(encs.len() as u16).to_be_bytes());
    for &enc in encs {
        enc_msg.extend_from_slice(&enc.to_be_bytes());
    }
    enc_msg
}

fn special_combo_events(name: &str) -> Option<&'static [(bool, u32)]> {
    match name {
        "CTRL_ALT_DEL" => Some(&[
            (true, 0xffe3),
            (true, 0xffe9),
            (true, 0xffff),
            (false, 0xffff),
            (false, 0xffe9),
            (false, 0xffe3),
        ]),
        "LOCK_SCREEN" => Some(&[
            (true, 0xffeb),
            (true, 0x006c),
            (false, 0x006c),
            (false, 0xffeb),
        ]),
        _ => None,
    }
}

async fn read_vnc_string<R: AsyncReadExt + Unpin>(stream: &mut R) -> Result<String, String> {
    let mut len_buf = [0u8; 4];
    stream
        .read_exact(&mut len_buf)
        .await
        .map_err(|e| format!("VNC string len: {e}"))?;
    let len = (u32::from_be_bytes(len_buf) as usize).min(256 * 1024);
    let mut buf = vec![0u8; len];
    if len > 0 {
        stream
            .read_exact(&mut buf)
            .await
            .map_err(|e| format!("VNC string body: {e}"))?;
    }
    Ok(String::from_utf8_lossy(&buf).to_string())
}

async fn send_fb_update_req<W: AsyncWriteExt + Unpin>(
    stream: &mut W,
    incremental: bool,
    w: u16,
    h: u16,
) -> Result<(), String> {
    let mut req = [0u8; 10];
    req[0] = 3;
    req[1] = if incremental { 1 } else { 0 };
    req[6..8].copy_from_slice(&w.to_be_bytes());
    req[8..10].copy_from_slice(&h.to_be_bytes());
    stream
        .write_all(&req)
        .await
        .map_err(|e| format!("VNC FBU req failed: {e}"))
}

async fn send_pointer<W: AsyncWriteExt + Unpin>(stream: &mut W, mask: u8, x: u16, y: u16) -> Result<(), String> {
    let mut pkt = [0u8; 6];
    pkt[0] = 5;
    pkt[1] = mask;
    pkt[2..4].copy_from_slice(&x.to_be_bytes());
    pkt[4..6].copy_from_slice(&y.to_be_bytes());
    stream
        .write_all(&pkt)
        .await
        .map_err(|e| format!("VNC pointer write: {e}"))
}

async fn send_key_event<W: AsyncWriteExt + Unpin>(stream: &mut W, down: bool, keysym: u32) -> Result<(), String> {
    let mut pkt = [0u8; 8];
    pkt[0] = 4;
    pkt[1] = if down { 1 } else { 0 };
    pkt[4..8].copy_from_slice(&keysym.to_be_bytes());
    stream
        .write_all(&pkt)
        .await
        .map_err(|e| format!("VNC key write: {e}"))
}

async fn send_key_with_mods<W: AsyncWriteExt + Unpin>(
    stream: &mut W,
    ks: u32,
    down: bool,
    press: bool,
    alt: bool,
    ctrl: bool,
    shift: bool,
    command: bool,
) -> Result<(), String> {
    if press {
        if ctrl { send_key_event(stream, true, 0xffe3).await?; }
        if alt { send_key_event(stream, true, 0xffe9).await?; }
        if shift { send_key_event(stream, true, 0xffe1).await?; }
        if command { send_key_event(stream, true, 0xffeb).await?; }
        send_key_event(stream, true, ks).await?;
        send_key_event(stream, false, ks).await?;
        if command { send_key_event(stream, false, 0xffeb).await?; }
        if shift { send_key_event(stream, false, 0xffe1).await?; }
        if alt { send_key_event(stream, false, 0xffe9).await?; }
        if ctrl { send_key_event(stream, false, 0xffe3).await?; }
    } else {
        send_key_event(stream, down, ks).await?;
    }
    Ok(())
}

// RFC 6143 VNC authentication: reverse bits in each byte of the 8-byte key and
// encrypt the 16-byte challenge in two 8-byte DES-ECB blocks (no padding).
// Pure-Rust RFC 6143 VNC DES challenge-response (OpenSSL 3.x disables DES
// unless the legacy provider is explicitly loaded).
fn vnc_des_challenge(password: &str, challenge: &[u8; 16]) -> Result<[u8; 16], String> {
    let mut key = [0u8; 8];
    for (i, b) in password.as_bytes().iter().take(8).enumerate() {
        key[i] = b.reverse_bits();
    }
    let subkeys = des_key_schedule(u64::from_be_bytes(key));
    let mut res = [0u8; 16];
    let b0 = des_encrypt_block(
        u64::from_be_bytes([
            challenge[0], challenge[1], challenge[2], challenge[3],
            challenge[4], challenge[5], challenge[6], challenge[7],
        ]),
        &subkeys,
    );
    let b1 = des_encrypt_block(
        u64::from_be_bytes([
            challenge[8], challenge[9], challenge[10], challenge[11],
            challenge[12], challenge[13], challenge[14], challenge[15],
        ]),
        &subkeys,
    );
    res[..8].copy_from_slice(&b0.to_be_bytes());
    res[8..].copy_from_slice(&b1.to_be_bytes());
    Ok(res)
}

fn permute(input: u64, table: &[u8], in_bits: u8) -> u64 {
    let mut out = 0u64;
    for &pos in table {
        out = (out << 1) | ((input >> (in_bits - pos)) & 1);
    }
    out
}

fn des_key_schedule(key: u64) -> [u64; 16] {
    const PC1: [u8; 56] = [
        57, 49, 41, 33, 25, 17, 9, 1, 58, 50, 42, 34, 26, 18,
        10, 2, 59, 51, 43, 35, 27, 19, 11, 3, 60, 52, 44, 36,
        63, 55, 47, 39, 31, 23, 15, 7, 62, 54, 46, 38, 30, 22,
        14, 6, 61, 53, 45, 37, 29, 21, 13, 5, 28, 20, 12, 4,
    ];
    const PC2: [u8; 48] = [
        14, 17, 11, 24, 1, 5, 3, 28, 15, 6, 21, 10,
        23, 19, 12, 4, 26, 8, 16, 7, 27, 20, 13, 2,
        41, 52, 31, 37, 47, 55, 30, 40, 51, 45, 33, 48,
        44, 49, 39, 56, 34, 53, 46, 42, 50, 36, 29, 32,
    ];
    const SHIFTS: [u32; 16] = [1, 1, 2, 2, 2, 2, 2, 2, 1, 2, 2, 2, 2, 2, 2, 1];
    let k56 = permute(key, &PC1, 64);
    let mut c = ((k56 >> 28) & 0x0FFF_FFFF) as u32;
    let mut d = (k56 & 0x0FFF_FFFF) as u32;
    let mut subkeys = [0u64; 16];
    for (i, &s) in SHIFTS.iter().enumerate() {
        c = ((c << s) | (c >> (28 - s))) & 0x0FFF_FFFF;
        d = ((d << s) | (d >> (28 - s))) & 0x0FFF_FFFF;
        let cd = ((c as u64) << 28) | (d as u64);
        subkeys[i] = permute(cd, &PC2, 56);
    }
    subkeys
}

fn des_encrypt_block(block: u64, subkeys: &[u64; 16]) -> u64 {
    const IP: [u8; 64] = [
        58, 50, 42, 34, 26, 18, 10, 2, 60, 52, 44, 36, 28, 20, 12, 4,
        62, 54, 46, 38, 30, 22, 14, 6, 64, 56, 48, 40, 32, 24, 16, 8,
        57, 49, 41, 33, 25, 17, 9, 1, 59, 51, 43, 35, 27, 19, 11, 3,
        61, 53, 45, 37, 29, 21, 13, 5, 63, 55, 47, 39, 31, 23, 15, 7,
    ];
    const FP: [u8; 64] = [
        40, 8, 48, 16, 56, 24, 64, 32, 39, 7, 47, 15, 55, 23, 63, 31,
        38, 6, 46, 14, 54, 22, 62, 30, 37, 5, 45, 13, 53, 21, 61, 29,
        36, 4, 44, 12, 52, 20, 60, 28, 35, 3, 43, 11, 51, 19, 59, 27,
        34, 2, 42, 10, 50, 18, 58, 26, 33, 1, 41, 9, 49, 17, 57, 25,
    ];
    const E: [u8; 48] = [
        32, 1, 2, 3, 4, 5, 4, 5, 6, 7, 8, 9,
        8, 9, 10, 11, 12, 13, 12, 13, 14, 15, 16, 17,
        16, 17, 18, 19, 20, 21, 20, 21, 22, 23, 24, 25,
        24, 25, 26, 27, 28, 29, 28, 29, 30, 31, 32, 1,
    ];
    const P: [u8; 32] = [
        16, 7, 20, 21, 29, 12, 28, 17, 1, 15, 23, 26, 5, 18, 31, 10,
        2, 8, 24, 14, 32, 27, 3, 9, 19, 13, 30, 6, 22, 11, 4, 25,
    ];
    const SBOX: [[u8; 64]; 8] = [
        [
            14, 4, 13, 1, 2, 15, 11, 8, 3, 10, 6, 12, 5, 9, 0, 7,
            0, 15, 7, 4, 14, 2, 13, 1, 10, 6, 12, 11, 9, 5, 3, 8,
            4, 1, 14, 8, 13, 6, 2, 11, 15, 12, 9, 7, 3, 10, 5, 0,
            15, 12, 8, 2, 4, 9, 1, 7, 5, 11, 3, 14, 10, 0, 6, 13,
        ],
        [
            15, 1, 8, 14, 6, 11, 3, 4, 9, 7, 2, 13, 12, 0, 5, 10,
            3, 13, 4, 7, 15, 2, 8, 14, 12, 0, 1, 10, 6, 9, 11, 5,
            0, 14, 7, 11, 10, 4, 13, 1, 5, 8, 12, 6, 9, 3, 2, 15,
            13, 8, 10, 1, 3, 15, 4, 2, 11, 6, 7, 12, 0, 5, 14, 9,
        ],
        [
            10, 0, 9, 14, 6, 3, 15, 5, 1, 13, 12, 7, 11, 4, 2, 8,
            13, 7, 0, 9, 3, 4, 6, 10, 2, 8, 5, 14, 12, 11, 15, 1,
            13, 6, 4, 9, 8, 15, 3, 0, 11, 1, 2, 12, 5, 10, 14, 7,
            1, 10, 13, 0, 6, 9, 8, 7, 4, 15, 14, 3, 11, 5, 2, 12,
        ],
        [
            7, 13, 14, 3, 0, 6, 9, 10, 1, 2, 8, 5, 11, 12, 4, 15,
            13, 8, 11, 5, 6, 15, 0, 3, 4, 7, 2, 12, 1, 10, 14, 9,
            10, 6, 9, 0, 12, 11, 7, 13, 15, 1, 3, 14, 5, 2, 8, 4,
            3, 15, 0, 6, 10, 1, 13, 8, 9, 4, 5, 11, 12, 7, 2, 14,
        ],
        [
            2, 12, 4, 1, 7, 10, 11, 6, 8, 5, 3, 15, 13, 0, 14, 9,
            14, 11, 2, 12, 4, 7, 13, 1, 5, 0, 15, 10, 3, 9, 8, 6,
            4, 2, 1, 11, 10, 13, 7, 8, 15, 9, 12, 5, 6, 3, 0, 14,
            11, 8, 12, 7, 1, 14, 2, 13, 6, 15, 0, 9, 10, 4, 5, 3,
        ],
        [
            12, 1, 10, 15, 9, 2, 6, 8, 0, 13, 3, 4, 14, 7, 5, 11,
            10, 15, 4, 2, 7, 12, 9, 5, 6, 1, 13, 14, 0, 11, 3, 8,
            9, 14, 15, 5, 2, 8, 12, 3, 7, 0, 4, 10, 1, 13, 11, 6,
            4, 3, 2, 12, 9, 5, 15, 10, 11, 14, 1, 7, 6, 0, 8, 13,
        ],
        [
            4, 11, 2, 14, 15, 0, 8, 13, 3, 12, 9, 7, 5, 10, 6, 1,
            13, 0, 11, 7, 4, 9, 1, 10, 14, 3, 5, 12, 2, 15, 8, 6,
            1, 4, 11, 13, 12, 3, 7, 14, 10, 15, 6, 8, 0, 5, 9, 2,
            6, 11, 13, 8, 1, 4, 10, 7, 9, 5, 0, 15, 14, 2, 3, 12,
        ],
        [
            13, 2, 8, 4, 6, 15, 11, 1, 10, 9, 3, 14, 5, 0, 12, 7,
            1, 15, 13, 8, 10, 3, 7, 4, 12, 5, 6, 11, 0, 14, 9, 2,
            7, 11, 4, 1, 9, 12, 14, 2, 0, 6, 10, 13, 15, 3, 5, 8,
            2, 1, 14, 7, 4, 10, 8, 13, 15, 12, 9, 0, 3, 5, 6, 11,
        ],
    ];
    let ip = permute(block, &IP, 64);
    let mut l = (ip >> 32) as u32;
    let mut r = ip as u32;
    for &k in subkeys {
        let er = permute(r as u64, &E, 32) ^ k;
        let mut s_out = 0u32;
        for (i, box_tbl) in SBOX.iter().enumerate() {
            let chunk = ((er >> (42 - i * 6)) & 0x3F) as usize;
            let row = ((chunk & 0x20) >> 4) | (chunk & 0x01);
            let col = (chunk >> 1) & 0x0F;
            s_out = (s_out << 4) | (box_tbl[row * 16 + col] as u32);
        }
        let f = permute(s_out as u64, &P, 32) as u32;
        let next_r = l ^ f;
        l = r;
        r = next_r;
    }
    let pre = ((r as u64) << 32) | (l as u64);
    permute(pre, &FP, 64)
}

fn blit_rect_bpp(
    fb: &mut [u8],
    fb_w: usize,
    fb_h: usize,
    rx: usize,
    ry: usize,
    rw: usize,
    rh: usize,
    raw: &[u8],
    bpp: u8,
) {
    match bpp {
        8 => {
            for row in 0..rh {
                let dy = ry + row;
                if dy >= fb_h {
                    break;
                }
                let copy_w = rw.min(fb_w.saturating_sub(rx));
                let src_off = row * rw;
                let dst_off = (dy * fb_w + rx) * 4;
                for col in 0..copy_w {
                    let s = src_off + col;
                    let d = dst_off + col * 4;
                    if s < raw.len() && d + 4 <= fb.len() {
                        let px = raw[s];
                        let r = ((px >> 5) & 0x07) as u16;
                        let g = ((px >> 2) & 0x07) as u16;
                        let b = (px & 0x03) as u16;
                        fb[d] = (r * 255 / 7) as u8;
                        fb[d + 1] = (g * 255 / 7) as u8;
                        fb[d + 2] = (b * 255 / 3) as u8;
                        fb[d + 3] = 255;
                    }
                }
            }
        }
        16 => {
            for row in 0..rh {
                let dy = ry + row;
                if dy >= fb_h {
                    break;
                }
                let copy_w = rw.min(fb_w.saturating_sub(rx));
                let src_off = row * rw * 2;
                let dst_off = (dy * fb_w + rx) * 4;
                for col in 0..copy_w {
                    let s = src_off + col * 2;
                    let d = dst_off + col * 4;
                    if s + 2 <= raw.len() && d + 4 <= fb.len() {
                        let px = u16::from_le_bytes([raw[s], raw[s + 1]]);
                        let r = (px >> 11) & 0x1f;
                        let g = (px >> 5) & 0x3f;
                        let b = px & 0x1f;
                        fb[d] = ((r << 3) | (r >> 2)) as u8;
                        fb[d + 1] = ((g << 2) | (g >> 4)) as u8;
                        fb[d + 2] = ((b << 3) | (b >> 2)) as u8;
                        fb[d + 3] = 255;
                    }
                }
            }
        }
        _ => blit_rect(fb, fb_w, fb_h, rx, ry, rw, rh, raw),
    }
}

fn blit_rect(
    fb: &mut [u8],
    fb_w: usize,
    fb_h: usize,
    rx: usize,
    ry: usize,
    rw: usize,
    rh: usize,
    raw: &[u8],
) {
    let copy_w = rw.min(fb_w.saturating_sub(rx));
    let copy_bytes = copy_w * 4;
    if copy_bytes == 0 {
        return;
    }
    for row in 0..rh {
        let dy = ry + row;
        if dy >= fb_h {
            break;
        }
        let src_off = row * rw * 4;
        let dst_off = (dy * fb_w + rx) * 4;
        if src_off + copy_bytes > raw.len() || dst_off + copy_bytes > fb.len() {
            break;
        }
        let dst_row = &mut fb[dst_off..dst_off + copy_bytes];
        dst_row.copy_from_slice(&raw[src_off..src_off + copy_bytes]);
        for px in dst_row.chunks_exact_mut(4) {
            px[3] = 255;
        }
    }
}

fn copy_rect(
    fb: &mut [u8],
    fb_w: usize,
    fb_h: usize,
    sx: usize,
    sy: usize,
    rx: usize,
    ry: usize,
    rw: usize,
    rh: usize,
    tmp: &mut Vec<u8>,
) {
    let need = rw * rh * 4;
    tmp.resize(need, 0);
    for row in 0..rh {
        if sy + row >= fb_h {
            break;
        }
        let copy_w = rw.min(fb_w.saturating_sub(sx));
        let s = ((sy + row) * fb_w + sx) * 4;
        let d = row * rw * 4;
        if s + copy_w * 4 <= fb.len() && d + copy_w * 4 <= tmp.len() {
            tmp[d..d + copy_w * 4].copy_from_slice(&fb[s..s + copy_w * 4]);
        }
    }
    blit_rect(fb, fb_w, fb_h, rx, ry, rw, rh, tmp);
}

fn char_to_x11_keysym(ch: char) -> u32 {
    let c = ch as u32;
    if (0x20..=0x7e).contains(&c) {
        c
    } else if c >= 0x100 {
        0x0100_0000 | c
    } else {
        0
    }
}

fn name_to_x11_keysym(name: &str) -> Option<u32> {
    if name.chars().count() == 1 {
        let ch = name.chars().next()?;
        let ks = char_to_x11_keysym(ch);
        return (ks != 0).then_some(ks);
    }
    match name {
        "VK_BACK" => Some(0xff08),
        "VK_TAB" => Some(0xff09),
        "VK_RETURN" => Some(0xff0d),
        "VK_ESCAPE" => Some(0xff1b),
        "VK_SPACE" | " " => Some(0x0020),
        "VK_DELETE" => Some(0xffff),
        "VK_HOME" => Some(0xff50),
        "VK_LEFT" => Some(0xff51),
        "VK_UP" => Some(0xff52),
        "VK_RIGHT" => Some(0xff53),
        "VK_DOWN" => Some(0xff54),
        "VK_PRIOR" => Some(0xff55),
        "VK_NEXT" => Some(0xff56),
        "VK_END" => Some(0xff57),
        "VK_INSERT" => Some(0xff63),
        "VK_SHIFT" => Some(0xffe1),
        "RShift" => Some(0xffe2),
        "VK_CONTROL" => Some(0xffe3),
        "RControl" => Some(0xffe4),
        "VK_MENU" => Some(0xffe9),
        "RAlt" => Some(0xffea),
        "Meta" | "Super" => Some(0xffeb),
        "RWin" => Some(0xffec),
        "VK_OEM_MINUS" => Some(0x002d),
        "VK_OEM_PLUS" => Some(0x003d),
        "VK_OEM_1" => Some(0x003b),
        "VK_OEM_2" => Some(0x002f),
        "VK_OEM_3" => Some(0x0060),
        "VK_OEM_4" => Some(0x005b),
        "VK_OEM_5" => Some(0x005c),
        "VK_OEM_6" => Some(0x005d),
        "VK_OEM_7" => Some(0x0027),
        "VK_OEM_COMMA" => Some(0x002c),
        "VK_OEM_PERIOD" => Some(0x002e),
        "VK_NUMPAD0" => Some(0xffb0),
        "VK_NUMPAD1" => Some(0xffb1),
        "VK_NUMPAD2" => Some(0xffb2),
        "VK_NUMPAD3" => Some(0xffb3),
        "VK_NUMPAD4" => Some(0xffb4),
        "VK_NUMPAD5" => Some(0xffb5),
        "VK_NUMPAD6" => Some(0xffb6),
        "VK_NUMPAD7" => Some(0xffb7),
        "VK_NUMPAD8" => Some(0xffb8),
        "VK_NUMPAD9" => Some(0xffb9),
        "VK_MULTIPLY" => Some(0xffaa),
        "VK_ADD" => Some(0xffab),
        "VK_SUBTRACT" => Some(0xffad),
        "VK_DECIMAL" => Some(0xffae),
        "VK_DIVIDE" => Some(0xffaf),
        "VK_F1" => Some(0xffbe),
        "VK_F2" => Some(0xffbf),
        "VK_F3" => Some(0xffc0),
        "VK_F4" => Some(0xffc1),
        "VK_F5" => Some(0xffc2),
        "VK_F6" => Some(0xffc3),
        "VK_F7" => Some(0xffc4),
        "VK_F8" => Some(0xffc5),
        "VK_F9" => Some(0xffc6),
        "VK_F10" => Some(0xffc7),
        "VK_F11" => Some(0xffc8),
        "VK_F12" => Some(0xffc9),
        "VK_CAPITAL" => Some(0xffe5),
        "VK_NUMLOCK" => Some(0xff7f),
        "VK_SCROLL" => Some(0xff14),
        "VK_SNAPSHOT" => Some(0xff61),
        "VK_PAUSE" => Some(0xff13),
        "VK_APPS" => Some(0xff67),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_extended_keysyms() {
        assert_eq!(name_to_x11_keysym("VK_SPACE"), Some(0x0020));
        assert_eq!(name_to_x11_keysym(" "), Some(0x0020));
        assert_eq!(name_to_x11_keysym("VK_NUMPAD0"), Some(0xffb0));
        assert_eq!(name_to_x11_keysym("VK_NUMPAD9"), Some(0xffb9));
        assert_eq!(name_to_x11_keysym("VK_ADD"), Some(0xffab));
        assert_eq!(name_to_x11_keysym("VK_SUBTRACT"), Some(0xffad));
        assert_eq!(name_to_x11_keysym("VK_MULTIPLY"), Some(0xffaa));
        assert_eq!(name_to_x11_keysym("VK_DIVIDE"), Some(0xffaf));
        assert_eq!(name_to_x11_keysym("VK_DECIMAL"), Some(0xffae));
        assert_eq!(name_to_x11_keysym("Super"), Some(0xffeb));
        assert_eq!(name_to_x11_keysym("VK_OEM_MINUS"), Some(0x002d));
        assert_eq!(name_to_x11_keysym("VK_OEM_PLUS"), Some(0x003d));
        assert_eq!(name_to_x11_keysym("VK_OEM_1"), Some(0x003b));
        assert_eq!(name_to_x11_keysym("VK_OEM_2"), Some(0x002f));
        assert_eq!(name_to_x11_keysym("VK_OEM_3"), Some(0x0060));
        assert_eq!(name_to_x11_keysym("VK_OEM_4"), Some(0x005b));
        assert_eq!(name_to_x11_keysym("VK_OEM_5"), Some(0x005c));
        assert_eq!(name_to_x11_keysym("VK_OEM_6"), Some(0x005d));
        assert_eq!(name_to_x11_keysym("VK_OEM_7"), Some(0x0027));
        assert_eq!(name_to_x11_keysym("VK_OEM_COMMA"), Some(0x002c));
        assert_eq!(name_to_x11_keysym("VK_OEM_PERIOD"), Some(0x002e));
    }

    #[test]
    fn test_special_combos() {
        assert_eq!(
            special_combo_events("CTRL_ALT_DEL"),
            Some(&[
                (true, 0xffe3),
                (true, 0xffe9),
                (true, 0xffff),
                (false, 0xffff),
                (false, 0xffe9),
                (false, 0xffe3),
            ][..])
        );
        assert_eq!(
            special_combo_events("LOCK_SCREEN"),
            Some(&[
                (true, 0xffeb),
                (true, 0x006c),
                (false, 0x006c),
                (false, 0xffeb),
            ][..])
        );
        assert_eq!(special_combo_events("VK_RETURN"), None);
    }

    #[test]
    fn test_build_pixel_format_and_encodings() {
        let pf8 = build_pixel_format(8);
        assert_eq!(pf8.len(), 20);
        assert_eq!(pf8[0], 0);
        assert_eq!(pf8[4], 8);
        assert_eq!(pf8[5], 8);
        assert_eq!(pf8[9], 7);
        assert_eq!(pf8[11], 7);
        assert_eq!(pf8[13], 3);

        let pf16 = build_pixel_format(16);
        assert_eq!(pf16.len(), 20);
        assert_eq!(pf16[4], 16);
        assert_eq!(pf16[5], 16);
        assert_eq!(pf16[9], 31);
        assert_eq!(pf16[11], 63);
        assert_eq!(pf16[13], 31);

        let pf32 = build_pixel_format(32);
        assert_eq!(pf32.len(), 20);
        assert_eq!(pf32[4], 32);
        assert_eq!(pf32[5], 24);
        assert_eq!(&pf32[14..17], &[0, 8, 16]);

        let enc_zlib = build_encodings_msg(true);
        assert_eq!(enc_zlib.len(), 4 + 4 * 4);
        assert_eq!(enc_zlib[0], 2);
        assert_eq!(u16::from_be_bytes([enc_zlib[2], enc_zlib[3]]), 4);
        assert_eq!(
            i32::from_be_bytes([enc_zlib[8], enc_zlib[9], enc_zlib[10], enc_zlib[11]]),
            ENC_ZLIB
        );

        let enc_raw = build_encodings_msg(false);
        assert_eq!(enc_raw.len(), 4 + 3 * 4);
        assert_eq!(enc_raw[0], 2);
        assert_eq!(u16::from_be_bytes([enc_raw[2], enc_raw[3]]), 3);
        assert_eq!(
            i32::from_be_bytes([enc_raw[8], enc_raw[9], enc_raw[10], enc_raw[11]]),
            ENC_RAW
        );
    }
}
