// Fast local-network (LAN) host discovery for MirageDesk HarmonyOS.
//
// Supported scopes:
//   - "rustdesk"  : Native RustDesk UDP 21119 broadcast discovery (returns real
//                   RustDesk ID, hostname, platform) + TCP 21118 sweep fallback.
//   - "rdp"       : Parallel TCP 3389 sweep across active local /24 subnets +
//                   NetBIOS Node Status (UDP 137) hostname lookup.
//   - "moonlight" : Parallel TCP 47989 sweep + Sunshine /serverinfo XML probe
//                   (hostname, version, pair status).
//   - "tailscale" : Local Tailscale CGNAT IP detection + multi-protocol LAN
//                   sweep (RustDesk + RDP + Moonlight + VNC + SSH), grouped by IP.

use hbb_common::{
    config::{Config, RENDEZVOUS_PORT},
    log,
    protobuf::Message as _,
    rendezvous_proto::{rendezvous_message, PeerDiscovery, RendezvousMessage},
    tokio::{
        self,
        net::TcpStream,
        sync::Semaphore,
        time::{timeout, Duration},
    },
};
use serde::Serialize;
use std::{
    collections::{BTreeMap, HashMap, HashSet},
    net::{IpAddr, Ipv4Addr, SocketAddr, UdpSocket},
    sync::Arc,
};

#[derive(Debug, Clone, Serialize)]
pub struct LanDeviceItem {
    pub ip: String,
    pub port: u16,
    pub protocol: String,
    pub name: String,
    pub peer_id: String,
    pub platform: String,
    pub detail: String,
    pub services: Vec<String>,
}

#[derive(Debug, Serialize)]
pub struct LanScanResult {
    pub ok: bool,
    pub scope: String,
    pub subnet: String,
    pub local_tailscale_ip: String,
    pub error: String,
    pub devices: Vec<LanDeviceItem>,
}

pub fn scan_lan_json(scope: &str) -> String {
    let scope_norm = scope.trim().to_lowercase();
    let local_ts_ip = detect_tailscale_ip();
    let local_lans = detect_local_lan_ipv4s();
    let subnet_label = local_lans
        .iter()
        .map(|ip| {
            let o = ip.octets();
            format!("{}.{}.{}.0/24", o[0], o[1], o[2])
        })
        .collect::<Vec<_>>()
        .join(", ");

    if local_lans.is_empty() && scope_norm != "rustdesk" {
        return serde_json::to_string(&LanScanResult {
            ok: false,
            scope: scope_norm,
            subnet: String::new(),
            local_tailscale_ip: local_ts_ip,
            error: "未检测到局域网 Wi-Fi IP，请确认手机已连接局域网".to_owned(),
            devices: vec![],
        })
        .unwrap_or_default();
    }

    let rt = match tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
    {
        Ok(rt) => rt,
        Err(e) => {
            return serde_json::to_string(&LanScanResult {
                ok: false,
                scope: scope_norm,
                subnet: subnet_label,
                local_tailscale_ip: local_ts_ip,
                error: format!("LAN scan runtime init failed: {e}"),
                devices: vec![],
            })
            .unwrap_or_default();
        }
    };

    let devices = rt.block_on(async {
        match scope_norm.as_str() {
            "rustdesk" => scan_rustdesk(&local_lans).await,
            "rdp" => scan_rdp(&local_lans).await,
            "vnc" => scan_vnc(&local_lans).await,
            "ssh" => scan_ssh(&local_lans).await,
            "moonlight" => scan_moonlight(&local_lans).await,
            "tailscale" | "all" => scan_tailscale_lan(&local_lans).await,
            _ => vec![],
        }
    });

    log::info!(
        "lan scan scope={} subnets=[{}] found={}",
        scope_norm,
        subnet_label,
        devices.len()
    );

    serde_json::to_string(&LanScanResult {
        ok: true,
        scope: scope_norm,
        subnet: subnet_label,
        local_tailscale_ip: local_ts_ip,
        error: String::new(),
        devices,
    })
    .unwrap_or_default()
}

// ---------------------------------------------------------------------------
// Local interface / subnet discovery
// ---------------------------------------------------------------------------

fn is_rfc1918(ip: Ipv4Addr) -> bool {
    let o = ip.octets();
    o[0] == 10 || (o[0] == 172 && (16..=31).contains(&o[1])) || (o[0] == 192 && o[1] == 168)
}

fn is_cgnat(ip: Ipv4Addr) -> bool {
    let o = ip.octets();
    o[0] == 100 && (64..=127).contains(&o[1])
}

fn detect_tailscale_ip() -> String {
    for iface in default_net::get_interfaces() {
        for v4 in &iface.ipv4 {
            if is_cgnat(v4.addr) {
                return v4.addr.to_string();
            }
        }
    }
    if let Ok(text) = std::fs::read_to_string("/proc/net/fib_trie") {
        let mut prev_ip = String::new();
        for line in text.lines() {
            let trimmed = line.trim();
            if let Some(rest) = trimmed.strip_prefix("|-- ") {
                if let Ok(ip) = rest.parse::<Ipv4Addr>() {
                    if is_cgnat(ip) {
                        prev_ip = rest.to_owned();
                    } else {
                        prev_ip.clear();
                    }
                } else {
                    prev_ip.clear();
                }
            } else if trimmed.contains("LOCAL") && !prev_ip.is_empty() {
                return prev_ip;
            }
        }
    }
    String::new()
}

fn detect_local_lan_ipv4s() -> Vec<Ipv4Addr> {
    let mut found: Vec<Ipv4Addr> = Vec::new();
    let mut seen_subnets: HashSet<[u8; 3]> = HashSet::new();

    for iface in default_net::get_interfaces() {
        for v4 in &iface.ipv4 {
            if is_rfc1918(v4.addr) {
                let o = v4.addr.octets();
                if seen_subnets.insert([o[0], o[1], o[2]]) {
                    found.push(v4.addr);
                }
            }
        }
    }

    // Fallback: ask kernel routing table for preferred local IPv4 if default_net
    // returns no private addresses inside a strict sandbox.
    if found.is_empty() {
        for probe in ["192.168.1.1:80", "10.0.0.1:80", "172.16.0.1:80", "223.5.5.5:80"] {
            if let Ok(sock) = UdpSocket::bind("0.0.0.0:0") {
                if sock.connect(probe).is_ok() {
                    if let Ok(SocketAddr::V4(v4)) = sock.local_addr() {
                        let ip = *v4.ip();
                        let o = ip.octets();
                        if is_rfc1918(ip) && seen_subnets.insert([o[0], o[1], o[2]]) {
                            found.push(ip);
                        }
                    }
                }
            }
        }
    }
    // Cap at 2 subnets so scans always finish within ~2 seconds.
    found.truncate(2);
    found
}

fn target_ips_for_subnets(locals: &[Ipv4Addr]) -> Vec<Ipv4Addr> {
    let self_set: HashSet<Ipv4Addr> = locals.iter().copied().collect();
    let mut out = Vec::with_capacity(locals.len() * 254);
    for local in locals {
        let o = local.octets();
        for host in 1u8..=254u8 {
            let ip = Ipv4Addr::new(o[0], o[1], o[2], host);
            if !self_set.contains(&ip) {
                out.push(ip);
            }
        }
    }
    out
}

// ---------------------------------------------------------------------------
// Fast parallel TCP port sweep
// ---------------------------------------------------------------------------

async fn sweep_tcp_port(
    ips: &[Ipv4Addr],
    port: u16,
    connect_timeout_ms: u64,
    concurrency: usize,
) -> Vec<Ipv4Addr> {
    let sem = Arc::new(Semaphore::new(concurrency));
    let mut handles = Vec::with_capacity(ips.len());
    for &ip in ips {
        let sem_c = Arc::clone(&sem);
        handles.push(tokio::spawn(async move {
            let _permit = sem_c.acquire().await.ok()?;
            let addr = SocketAddr::new(IpAddr::V4(ip), port);
            match timeout(Duration::from_millis(connect_timeout_ms), TcpStream::connect(addr)).await
            {
                Ok(Ok(_stream)) => Some(ip),
                _ => None,
            }
        }));
    }
    let mut open = Vec::new();
    for h in handles {
        if let Ok(Some(ip)) = h.await {
            open.push(ip);
        }
    }
    open.sort();
    open
}

// ---------------------------------------------------------------------------
// NetBIOS Node Status (UDP 137) hostname lookup for Windows / Samba / macOS
// ---------------------------------------------------------------------------

fn query_netbios_name_sync(ip: Ipv4Addr) -> Option<String> {
    let sock = UdpSocket::bind("0.0.0.0:0").ok()?;
    sock.set_read_timeout(Some(std::time::Duration::from_millis(240)))
        .ok()?;
    // RFC 1002 NBSTAT wildcard query ("*" padded with 15 NULs, encoded as CKAA...).
    const QUERY: [u8; 50] = [
        0x82, 0x28, // Transaction ID
        0x00, 0x00, // Flags: query
        0x00, 0x01, // QDCOUNT = 1
        0x00, 0x00, // ANCOUNT
        0x00, 0x00, // NSCOUNT
        0x00, 0x00, // ARCOUNT
        0x20, // Name length = 32
        b'C', b'K', b'A', b'A', b'A', b'A', b'A', b'A', b'A', b'A', b'A', b'A', b'A', b'A', b'A',
        b'A', b'A', b'A', b'A', b'A', b'A', b'A', b'A', b'A', b'A', b'A', b'A', b'A', b'A', b'A',
        b'A', b'A', 0x00, // Terminator
        0x00, 0x21, // Type NBSTAT
        0x00, 0x01, // Class IN
    ];
    sock.send_to(&QUERY, SocketAddr::new(IpAddr::V4(ip), 137))
        .ok()?;
    let mut buf = [0u8; 512];
    let (n, _) = sock.recv_from(&mut buf).ok()?;
    parse_netbios_response(&buf[..n])
}

fn parse_netbios_response(buf: &[u8]) -> Option<String> {
    if buf.len() < 57 {
        return None;
    }
    let num_names = buf[56] as usize;
    let mut offset = 57;
    for _ in 0..num_names {
        if offset + 18 > buf.len() {
            break;
        }
        let raw_name = &buf[offset..offset + 15];
        let suffix = buf[offset + 15];
        let flags = u16::from_be_bytes([buf[offset + 16], buf[offset + 17]]);
        let is_group = (flags & 0x8000) != 0;
        // 0x00 = Workstation Service, 0x20 = File Server Service (unique host name)
        if !is_group && (suffix == 0x00 || suffix == 0x20) {
            let name = String::from_utf8_lossy(raw_name).trim().to_owned();
            if !name.is_empty() {
                return Some(name);
            }
        }
        offset += 18;
    }
    None
}

async fn resolve_netbios_names(ips: &[Ipv4Addr]) -> HashMap<Ipv4Addr, String> {
    let mut handles = Vec::with_capacity(ips.len());
    for &ip in ips {
        handles.push(tokio::task::spawn_blocking(move || {
            (ip, query_netbios_name_sync(ip))
        }));
    }
    let mut map = HashMap::new();
    for h in handles {
        if let Ok((ip, Some(name))) = h.await {
            map.insert(ip, name);
        }
    }
    map
}

// ---------------------------------------------------------------------------
// RustDesk UDP 21119 broadcast discovery + TCP 21118 fallback
// ---------------------------------------------------------------------------

#[derive(Debug, Clone)]
struct RustDeskBroadcastHit {
    ip: Ipv4Addr,
    id: String,
    hostname: String,
    username: String,
    platform: String,
}

fn rustdesk_udp_broadcast_sync(locals: &[Ipv4Addr]) -> Vec<RustDeskBroadcastHit> {
    let port = (RENDEZVOUS_PORT + 3) as u16;
    let my_id = Config::get_id();
    let mut msg_out = RendezvousMessage::new();
    msg_out.set_peer_discovery(PeerDiscovery {
        cmd: "ping".to_owned(),
        id: my_id.clone(),
        ..Default::default()
    });
    let Ok(payload) = msg_out.write_to_bytes() else {
        return vec![];
    };

    let mut targets: Vec<SocketAddr> = vec![SocketAddr::new(
        IpAddr::V4(Ipv4Addr::BROADCAST),
        port,
    )];
    for local in locals {
        let o = local.octets();
        targets.push(SocketAddr::new(
            IpAddr::V4(Ipv4Addr::new(o[0], o[1], o[2], 255)),
            port,
        ));
    }

    let mut bind_ips: Vec<Ipv4Addr> = locals.to_vec();
    bind_ips.push(Ipv4Addr::UNSPECIFIED);

    let mut sockets = Vec::new();
    for bind_ip in bind_ips {
        if let Ok(sock) = UdpSocket::bind(SocketAddr::new(IpAddr::V4(bind_ip), 0)) {
            if sock.set_broadcast(true).is_ok()
                && sock
                    .set_read_timeout(Some(std::time::Duration::from_millis(80)))
                    .is_ok()
            {
                for target in &targets {
                    let _ = sock.send_to(&payload, target);
                }
                sockets.push(sock);
            }
        }
    }
    if sockets.is_empty() {
        return vec![];
    }

    let deadline = std::time::Instant::now() + std::time::Duration::from_millis(1200);
    let mut by_ip: HashMap<Ipv4Addr, RustDeskBroadcastHit> = HashMap::new();
    let mut buf = [0u8; 2048];
    while std::time::Instant::now() < deadline {
        for sock in &sockets {
            if let Ok((len, SocketAddr::V4(src))) = sock.recv_from(&mut buf) {
                if let Ok(msg_in) = RendezvousMessage::parse_from_bytes(&buf[..len]) {
                    if let Some(rendezvous_message::Union::PeerDiscovery(p)) = msg_in.union {
                        if p.cmd == "pong" && !p.id.is_empty() && p.id != my_id {
                            let ip = *src.ip();
                            by_ip.entry(ip).or_insert(RustDeskBroadcastHit {
                                ip,
                                id: p.id,
                                hostname: p.hostname,
                                username: p.username,
                                platform: p.platform,
                            });
                        }
                    }
                }
            }
        }
    }
    by_ip.into_values().collect()
}

async fn scan_rustdesk(locals: &[Ipv4Addr]) -> Vec<LanDeviceItem> {
    let locals_owned = locals.to_vec();
    let udp_task = tokio::task::spawn_blocking(move || rustdesk_udp_broadcast_sync(&locals_owned));
    let ips = target_ips_for_subnets(locals);
    let tcp_task = sweep_tcp_port(&ips, 21118, 360, 64);

    let (udp_res, tcp_ips) = tokio::join!(udp_task, tcp_task);
    let udp_hits = udp_res.unwrap_or_default();

    let mut by_ip: BTreeMap<Ipv4Addr, LanDeviceItem> = BTreeMap::new();
    for hit in udp_hits {
        let name = if !hit.hostname.is_empty() && hit.hostname != "unknown" {
            hit.hostname.clone()
        } else {
            hit.id.clone()
        };
        let detail = if !hit.username.is_empty() {
            format!("ID: {} · {} · {}", hit.id, hit.ip, hit.username)
        } else {
            format!("ID: {} · {}", hit.id, hit.ip)
        };
        by_ip.insert(
            hit.ip,
            LanDeviceItem {
                ip: hit.ip.to_string(),
                port: 21118,
                protocol: "rustdesk".to_owned(),
                name,
                peer_id: hit.id,
                platform: hit.platform,
                detail,
                services: vec!["rustdesk".to_owned()],
            },
        );
    }

    let missing_ips: Vec<Ipv4Addr> = tcp_ips
        .into_iter()
        .filter(|ip| !by_ip.contains_key(ip))
        .collect();
    let nb_names = resolve_netbios_names(&missing_ips).await;

    for ip in missing_ips {
        let ip_str = ip.to_string();
        let name = nb_names
            .get(&ip)
            .cloned()
            .unwrap_or_else(|| ip_str.clone());
        by_ip.insert(
            ip,
            LanDeviceItem {
                ip: ip_str.clone(),
                port: 21118,
                protocol: "rustdesk".to_owned(),
                name,
                peer_id: ip_str.clone(),
                platform: String::new(),
                detail: format!("局域网直连 {ip_str}:21118"),
                services: vec!["rustdesk".to_owned()],
            },
        );
    }

    by_ip.into_values().collect()
}

// ---------------------------------------------------------------------------
// RDP (TCP 3389 + NetBIOS name)
// ---------------------------------------------------------------------------

async fn scan_rdp(locals: &[Ipv4Addr]) -> Vec<LanDeviceItem> {
    let ips = target_ips_for_subnets(locals);
    let open = sweep_tcp_port(&ips, 3389, 400, 64).await;
    let names = resolve_netbios_names(&open).await;
    open.into_iter()
        .map(|ip| {
            let ip_str = ip.to_string();
            let name = names.get(&ip).cloned().unwrap_or_else(|| ip_str.clone());
            LanDeviceItem {
                ip: ip_str.clone(),
                port: 3389,
                protocol: "rdp".to_owned(),
                name,
                peer_id: String::new(),
                platform: "Windows".to_owned(),
                detail: format!("{ip_str}:3389 · RDP"),
                services: vec!["rdp".to_owned()],
            }
        })
        .collect()
}

// ---------------------------------------------------------------------------
// VNC (TCP 5900 + NetBIOS name) & SSH (TCP 22 + NetBIOS name)
// ---------------------------------------------------------------------------

async fn scan_vnc(locals: &[Ipv4Addr]) -> Vec<LanDeviceItem> {
    let ips = target_ips_for_subnets(locals);
    let open = sweep_tcp_port(&ips, 5900, 380, 64).await;
    let names = resolve_netbios_names(&open).await;
    open.into_iter()
        .map(|ip| {
            let ip_str = ip.to_string();
            let name = names.get(&ip).cloned().unwrap_or_else(|| ip_str.clone());
            LanDeviceItem {
                ip: ip_str.clone(),
                port: 5900,
                protocol: "vnc".to_owned(),
                name,
                peer_id: String::new(),
                platform: "RFB".to_owned(),
                detail: format!("{ip_str}:5900 · VNC"),
                services: vec!["vnc".to_owned()],
            }
        })
        .collect()
}

async fn scan_ssh(locals: &[Ipv4Addr]) -> Vec<LanDeviceItem> {
    let ips = target_ips_for_subnets(locals);
    let open = sweep_tcp_port(&ips, 22, 360, 64).await;
    let names = resolve_netbios_names(&open).await;
    open.into_iter()
        .map(|ip| {
            let ip_str = ip.to_string();
            let name = names.get(&ip).cloned().unwrap_or_else(|| ip_str.clone());
            LanDeviceItem {
                ip: ip_str.clone(),
                port: 22,
                protocol: "ssh".to_owned(),
                name,
                peer_id: String::new(),
                platform: "SSH".to_owned(),
                detail: format!("{ip_str}:22 · SSH"),
                services: vec!["ssh".to_owned()],
            }
        })
        .collect()
}

// ---------------------------------------------------------------------------
// Moonlight / Sunshine (TCP 47989 + /serverinfo XML)
// ---------------------------------------------------------------------------

fn xml_tag(xml: &str, tag: &str) -> Option<String> {
    let open = format!("<{tag}>");
    let close = format!("</{tag}>");
    let start = xml.find(&open)? + open.len();
    let end = xml[start..].find(&close)? + start;
    Some(xml[start..end].trim().to_owned())
}

async fn probe_sunshine_info(client: &reqwest::Client, ip: Ipv4Addr) -> Option<(String, String)> {
    let url = format!("http://{ip}:47989/serverinfo?uniqueid=0123456789abcdef");
    let resp = client.get(&url).send().await.ok()?;
    let xml = resp.text().await.ok()?;
    let hostname = xml_tag(&xml, "hostname").unwrap_or_else(|| ip.to_string());
    let app_ver = xml_tag(&xml, "appversion").unwrap_or_default();
    let paired = xml_tag(&xml, "PairStatus").as_deref() == Some("1");
    let pair_label = if paired { "已配对" } else { "未配对" };
    let detail = if app_ver.is_empty() {
        format!("{ip}:47989 · Sunshine ({pair_label})")
    } else {
        format!("{ip}:47989 · v{app_ver} ({pair_label})")
    };
    Some((hostname, detail))
}

async fn scan_moonlight(locals: &[Ipv4Addr]) -> Vec<LanDeviceItem> {
    let ips = target_ips_for_subnets(locals);
    let open = sweep_tcp_port(&ips, 47989, 400, 64).await;
    if open.is_empty() {
        return vec![];
    }
    let client = reqwest::Client::builder()
        .danger_accept_invalid_certs(true)
        .timeout(Duration::from_millis(1400))
        .build()
        .ok();

    let mut handles = Vec::with_capacity(open.len());
    for ip in open {
        let c = client.clone();
        handles.push(tokio::spawn(async move {
            let info = match c {
                Some(ref cli) => probe_sunshine_info(cli, ip).await,
                None => None,
            };
            (ip, info)
        }));
    }

    let mut out = Vec::new();
    for h in handles {
        if let Ok((ip, info)) = h.await {
            let ip_str = ip.to_string();
            let (name, detail) = info.unwrap_or_else(|| {
                (
                    ip_str.clone(),
                    format!("{ip_str}:47989 · Sunshine / GameStream"),
                )
            });
            out.push(LanDeviceItem {
                ip: ip_str,
                port: 47989,
                protocol: "moonlight".to_owned(),
                name,
                peer_id: String::new(),
                platform: "Sunshine".to_owned(),
                detail,
                services: vec!["moonlight".to_owned()],
            });
        }
    }
    out
}

// ---------------------------------------------------------------------------
// Tailscale tab multi-protocol LAN sweep (RustDesk + RDP + Moonlight + VNC + SSH)
// ---------------------------------------------------------------------------

async fn scan_tailscale_lan(locals: &[Ipv4Addr]) -> Vec<LanDeviceItem> {
    let locals_owned = locals.to_vec();
    let ips = target_ips_for_subnets(locals);

    let (udp_res, rdp_ips, rd_tcp_ips, ml_ips, ssh_ips, vnc_ips) = tokio::join!(
        tokio::task::spawn_blocking(move || rustdesk_udp_broadcast_sync(&locals_owned)),
        sweep_tcp_port(&ips, 3389, 340, 64),
        sweep_tcp_port(&ips, 21118, 340, 64),
        sweep_tcp_port(&ips, 47989, 340, 64),
        sweep_tcp_port(&ips, 22, 340, 64),
        sweep_tcp_port(&ips, 5900, 340, 64),
    );

    let udp_hits = udp_res.unwrap_or_default();
    let mut by_ip: BTreeMap<Ipv4Addr, LanDeviceItem> = BTreeMap::new();

    let add_service = |map: &mut BTreeMap<Ipv4Addr, LanDeviceItem>, ip: Ipv4Addr, svc: &str| {
        let entry = map.entry(ip).or_insert_with(|| LanDeviceItem {
            ip: ip.to_string(),
            port: 0,
            protocol: svc.to_owned(),
            name: ip.to_string(),
            peer_id: String::new(),
            platform: String::new(),
            detail: ip.to_string(),
            services: vec![],
        });
        if !entry.services.iter().any(|s| s == svc) {
            entry.services.push(svc.to_owned());
        }
    };

    for hit in udp_hits {
        add_service(&mut by_ip, hit.ip, "rustdesk");
        if let Some(item) = by_ip.get_mut(&hit.ip) {
            if !hit.hostname.is_empty() && hit.hostname != "unknown" {
                item.name = hit.hostname;
            }
            item.peer_id = hit.id;
            item.platform = hit.platform;
        }
    }
    for ip in rdp_ips {
        add_service(&mut by_ip, ip, "rdp");
    }
    for ip in rd_tcp_ips {
        add_service(&mut by_ip, ip, "rustdesk");
    }
    for ip in ml_ips {
        add_service(&mut by_ip, ip, "moonlight");
    }
    for ip in ssh_ips {
        add_service(&mut by_ip, ip, "ssh");
    }
    for ip in vnc_ips {
        add_service(&mut by_ip, ip, "vnc");
    }

    // Enrich hostnames via NetBIOS for any host that still only has an IP label.
    let unnamed: Vec<Ipv4Addr> = by_ip
        .iter()
        .filter(|(ip, item)| item.name == ip.to_string())
        .map(|(ip, _)| *ip)
        .collect();
    if !unnamed.is_empty() {
        let names = resolve_netbios_names(&unnamed).await;
        for (ip, name) in names {
            if let Some(item) = by_ip.get_mut(&ip) {
                item.name = name;
            }
        }
    }

    for item in by_ip.values_mut() {
        let mut parts: Vec<String> = vec![item.ip.clone()];
        if !item.peer_id.is_empty() {
            parts.push(format!("ID: {}", item.peer_id));
        }
        if !item.platform.is_empty() {
            parts.push(item.platform.clone());
        }
        item.detail = parts.join(" · ");
    }

    by_ip.into_values().collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rfc1918_and_cgnat_classification() {
        assert!(is_rfc1918(Ipv4Addr::new(10, 1, 1, 69)));
        assert!(is_rfc1918(Ipv4Addr::new(192, 168, 31, 5)));
        assert!(is_rfc1918(Ipv4Addr::new(172, 16, 0, 1)));
        assert!(!is_rfc1918(Ipv4Addr::new(100, 64, 0, 1)));
        assert!(is_cgnat(Ipv4Addr::new(100, 100, 100, 100)));
        assert!(!is_cgnat(Ipv4Addr::new(10, 1, 1, 69)));
    }

    #[test]
    fn netbios_response_extracts_workstation_name() {
        let mut pkt = vec![0u8; 57 + 18];
        pkt[56] = 1;
        let name = b"DESKTOP-WIN11  ";
        pkt[57..57 + 15].copy_from_slice(name);
        pkt[57 + 15] = 0x00;
        pkt[57 + 16] = 0x04;
        pkt[57 + 17] = 0x00;
        assert_eq!(
            parse_netbios_response(&pkt).as_deref(),
            Some("DESKTOP-WIN11")
        );
    }
}
