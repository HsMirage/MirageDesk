// Sunshine / GameStream (Moonlight) host discovery, server info probe, and
// capability inspection for MirageDesk HarmonyOS.
// Connects to Sunshine HTTP (:47989) endpoints to inspect host capabilities,
// codec support (H.264/HEVC/AV1), pair status, and advertised stream state.

use super::{
    emit_event,
    tailscale::{active_socks_port_for, format_host_port, tailscale_vpn_hint},
    ProtoCmd, ProtoConnectConfig,
};
use hbb_common::{tokio::sync::mpsc, SessionID};
use std::time::Duration;

pub async fn run_session(
    sid: SessionID,
    cfg: ProtoConnectConfig,
    mut rx: mpsc::UnboundedReceiver<ProtoCmd>,
) -> Result<(), String> {
    let host = cfg.host.trim().to_owned();
    let http_port = if cfg.port == 0 { 47989 } else { cfg.port };
    let unique_id = "0123456789abcdef";
    let host_port = format_host_port(&host, http_port);
    let url = format!("http://{host_port}/serverinfo?uniqueid={unique_id}");
    let timeout_sec = cfg.connect_timeout_sec.clamp(5, 30);

    let mut client_builder = reqwest::Client::builder()
        .use_rustls_tls()
        .danger_accept_invalid_certs(true)
        .timeout(Duration::from_secs(timeout_sec));
    if let Some(socks_port) = active_socks_port_for(&host) {
        let proxy = reqwest::Proxy::all(format!("socks5h://127.0.0.1:{socks_port}"))
            .map_err(|e| format!("Moonlight SOCKS5 proxy init failed: {e}"))?;
        client_builder = client_builder.proxy(proxy);
    }
    let client = client_builder
        .build()
        .map_err(|e| format!("Moonlight HTTP client init failed: {e}"))?;

    let resp = client
        .get(&url)
        .send()
        .await
        .map_err(|e| {
            format!(
                "无法连接 Sunshine/Moonlight 主机 ({host_port}): {e}{}",
                tailscale_vpn_hint(&host)
            )
        })?;

    let xml = resp
        .text()
        .await
        .map_err(|e| format!("读取 Sunshine 响应失败: {e}"))?;

    let hostname = xml_tag(&xml, "hostname").unwrap_or_else(|| host.clone());
    let app_ver = xml_tag(&xml, "appversion").unwrap_or_else(|| "unknown".to_owned());
    let gfe_ver = xml_tag(&xml, "GfeVersion").unwrap_or_default();
    let pair_status = xml_tag(&xml, "PairStatus").unwrap_or_else(|| "0".to_owned());
    let state = xml_tag(&xml, "state").unwrap_or_else(|| "READY".to_owned());
    let current_game = xml_tag(&xml, "currentgame").unwrap_or_else(|| "0".to_owned());
    let https_port = xml_tag(&xml, "HttpsPort").unwrap_or_else(|| "47984".to_owned());
    let codec_mask: u32 = xml_tag(&xml, "ServerCodecModeSupport")
        .and_then(|s| s.parse().ok())
        .unwrap_or(0);
    let supports_hevc = (codec_mask & 0x0100) != 0;
    let supports_hevc_hdr = (codec_mask & 0x0200) != 0;
    let supports_av1 = (codec_mask & 0x10000) != 0;

    let mut codec_caps = vec!["H.264"];
    if supports_hevc {
        codec_caps.push(if supports_hevc_hdr { "HEVC/HDR10" } else { "HEVC" });
    }
    if supports_av1 {
        codec_caps.push("AV1");
    }

    emit_event(
        sid,
        "moonlight_info",
        &[
            ("host", serde_json::json!(host)),
            ("hostname", serde_json::json!(hostname)),
            ("appversion", serde_json::json!(app_ver)),
            ("gfe_version", serde_json::json!(gfe_ver)),
            ("https_port", serde_json::json!(https_port)),
            ("paired", serde_json::json!(pair_status == "1")),
            ("state", serde_json::json!(state)),
            ("current_game", serde_json::json!(current_game)),
            ("codecs", serde_json::json!(codec_caps.join(" / "))),
        ],
    );

    let mbps = (cfg.ml_bitrate_kbps as f32) / 1000.0;
    let target_summary = format!(
        "{}@{}fps · {:.0}Mbps · {}{} · {}",
        cfg.ml_res,
        cfg.ml_fps,
        mbps,
        cfg.ml_codec.to_uppercase(),
        if cfg.ml_hdr { "+HDR" } else { "" },
        cfg.ml_audio,
    );

    let msg = format!(
        "已探测到 Sunshine/GameStream 主机「{hostname}」\n\
         版本: v{app_ver} · HTTPS: {https_port} · 状态: {state}\n\
         配对: {} · 宿主机编码支持: {}\n\
         当前串流预设: {target_summary}\n\n\
         当前已打通 Sunshine 宿主机探测、能力解析与串流参数配置；ENet + RTP/FEC 低延迟媒体流管线将在后续版本对接 OH_AVCodec 硬解面。现阶段可使用同主机的 RustDesk / RDP / VNC 进行远程操控。",
        if pair_status == "1" { "已配对" } else { "未配对" },
        codec_caps.join(" / "),
    );
    return Err(msg);
    #[allow(unreachable_code)]
    {
        let _ = rx.recv().await;
        Ok(())
    }
}

fn xml_tag(xml: &str, tag: &str) -> Option<String> {
    let open = format!("<{tag}>");
    let close = format!("</{tag}>");
    let start = xml.find(&open)? + open.len();
    let end = xml[start..].find(&close)? + start;
    Some(xml[start..end].trim().to_owned())
}
