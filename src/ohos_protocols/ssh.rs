// Pure-Rust asynchronous SSH2 interactive PTY client (russh) for MirageDesk.
// Supports OpenSSH private-key, password, and PAM keyboard-interactive auth,
// streaming PTY stdout/stderr over the NAPI event bus to TerminalPage.ets.

use super::{
    emit_event, emit_ready,
    tailscale::connect_tcp_maybe_tsnet,
    ProtoCmd, ProtoConnectConfig,
};
use hbb_common::{
    base64::{engine::general_purpose::STANDARD as B64, Engine},
    tokio::{self, sync::mpsc},
    SessionID,
};
use russh::{
    client::{self, AuthResult, Handler, KeyboardInteractiveAuthResponse},
    keys::{decode_secret_key, HashAlg, PrivateKeyWithHashAlg, PublicKey},
    ChannelMsg,
};
use std::{sync::Arc, time::Duration};

struct SshClientHandler {
    sid: SessionID,
}

impl Handler for SshClientHandler {
    type Error = russh::Error;

    async fn check_server_key(
        &mut self,
        server_public_key: &PublicKey,
    ) -> Result<bool, Self::Error> {
        let fp = format!("{}", server_public_key.fingerprint(HashAlg::Sha256));
        emit_event(
            self.sid,
            "ssh_host_key",
            &[("fingerprint", serde_json::json!(fp))],
        );
        Ok(true)
    }
}

pub async fn run_session(
    sid: SessionID,
    cfg: ProtoConnectConfig,
    mut rx: mpsc::UnboundedReceiver<ProtoCmd>,
) -> Result<(), String> {
    let port = if cfg.port == 0 { 22 } else { cfg.port };
    let host = cfg.host.trim();
    let user = if cfg.username.trim().is_empty() {
        "root"
    } else {
        cfg.username.trim()
    };
    let cols = if cfg.cols == 0 { 80 } else { cfg.cols };
    let rows = if cfg.rows == 0 { 24 } else { cfg.rows };
    let term_name = match cfg.ssh_term.trim() {
        "xterm" | "vt100" | "linux" | "xterm-256color" => cfg.ssh_term.trim(),
        _ => "xterm-256color",
    };

    let keepalive = if cfg.ssh_keepalive == 0 {
        None
    } else {
        Some(Duration::from_secs(cfg.ssh_keepalive.clamp(5, 300)))
    };
    let inactivity = if cfg.ssh_timeout_sec == 0 {
        None
    } else {
        Some(Duration::from_secs(cfg.ssh_timeout_sec.clamp(30, 7200)))
    };
    let connect_timeout = Duration::from_secs(cfg.connect_timeout_sec.clamp(5, 60));

    let config = Arc::new(client::Config {
        inactivity_timeout: inactivity,
        keepalive_interval: keepalive,
        ..Default::default()
    });

    let tcp = connect_tcp_maybe_tsnet(host, port, connect_timeout)
        .await
        .map_err(|e| format!("SSH {e}"))?;
    let _ = tcp.set_nodelay(true);
    let mut session = tokio::time::timeout(
        connect_timeout,
        client::connect_stream(config, tcp, SshClientHandler { sid }),
    )
    .await
    .map_err(|_| format!("SSH handshake timeout ({host}:{port})"))?
    .map_err(|e| format!("SSH connect failed ({host}:{port}): {e}"))?;

    let auth_mode = cfg.ssh_auth_mode.to_lowercase();
    let mut authed = false;
    let mut last_auth_err: Option<String> = None;

    if auth_mode != "password" && !cfg.private_key.trim().is_empty() {
        let pass = if !cfg.passphrase.is_empty() {
            Some(cfg.passphrase.as_str())
        } else if !cfg.password.is_empty() {
            Some(cfg.password.as_str())
        } else {
            None
        };
        let key = decode_secret_key(&cfg.private_key, pass)
            .map_err(|e| format!("SSH private key parse failed: {e}"))?;
        let hash_alg = session.best_supported_rsa_hash().await.ok().flatten().flatten();
        match session
            .authenticate_publickey(
                user,
                PrivateKeyWithHashAlg::new(Arc::new(key), hash_alg),
            )
            .await
        {
            Ok(AuthResult::Success) => authed = true,
            Ok(_) => {}
            Err(e) => last_auth_err = Some(format!("SSH publickey auth error: {e}")),
        }
    }

    if !authed && auth_mode != "key" && !cfg.password.is_empty() {
        match session.authenticate_password(user, &cfg.password).await {
            Ok(AuthResult::Success) => authed = true,
            Ok(_) => {}
            Err(e) => last_auth_err = Some(format!("SSH password auth error: {e}")),
        }

        // Fallback to PAM keyboard-interactive (required by macOS / many Linux SSHDs)
        if !authed {
            if let Ok(mut ki) = session
                .authenticate_keyboard_interactive_start(user, None)
                .await
            {
                for _ in 0..4 {
                    match ki {
                        KeyboardInteractiveAuthResponse::Success => {
                            authed = true;
                            break;
                        }
                        KeyboardInteractiveAuthResponse::InfoRequest { prompts, .. } => {
                            let answers: Vec<String> = prompts
                                .iter()
                                .map(|_| cfg.password.clone())
                                .collect();
                            match session
                                .authenticate_keyboard_interactive_respond(answers)
                                .await
                            {
                                Ok(next) => ki = next,
                                Err(_) => break,
                            }
                        }
                        KeyboardInteractiveAuthResponse::Failure { .. } => break,
                    }
                }
            }
        }
    }

    // Tailscale SSH and passwordless hosts authenticate via SSH "none" or
    // empty keyboard-interactive challenges.
    if !authed && auth_mode != "key" {
        if let Ok(AuthResult::Success) = session.authenticate_none(user).await {
            authed = true;
        }
    }
    if !authed && auth_mode != "key" && cfg.password.is_empty() {
        if let Ok(mut ki) = session
            .authenticate_keyboard_interactive_start(user, None)
            .await
        {
            for _ in 0..4 {
                match ki {
                    KeyboardInteractiveAuthResponse::Success => {
                        authed = true;
                        break;
                    }
                    KeyboardInteractiveAuthResponse::InfoRequest { prompts, .. } => {
                        let answers: Vec<String> = prompts.iter().map(|_| String::new()).collect();
                        match session
                            .authenticate_keyboard_interactive_respond(answers)
                            .await
                        {
                            Ok(next) => ki = next,
                            Err(_) => break,
                        }
                    }
                    KeyboardInteractiveAuthResponse::Failure { .. } => break,
                }
            }
        }
    }

    if !authed {
        if let Some(err) = last_auth_err {
            return Err(format!("{err} ({user}@{host}:{port})"));
        }
        return Err(format!("SSH authentication failed for {user}@{host}:{port}"));
    }

    let mut channel = session
        .channel_open_session()
        .await
        .map_err(|e| format!("SSH channel open failed: {e}"))?;

    channel
        .request_pty(true, term_name, cols, rows, 0, 0, &[])
        .await
        .map_err(|e| format!("SSH PTY request failed: {e}"))?;

    channel
        .request_shell(true)
        .await
        .map_err(|e| format!("SSH shell request failed: {e}"))?;

    emit_ready(sid, true, true);
    emit_event(
        sid,
        "ssh_ready",
        &[
            ("user", serde_json::json!(user)),
            ("host", serde_json::json!(host)),
            ("port", serde_json::json!(port)),
            ("term", serde_json::json!(term_name)),
        ],
    );

    if !cfg.ssh_startup_cmd.trim().is_empty() {
        let cmd_line = format!("{}\n", cfg.ssh_startup_cmd.trim());
        let _ = channel.data(cmd_line.as_bytes()).await;
    }

    // Coalesce bursty PTY output over an 8ms window (up to 32KB) so heavy logs
    // don't flood NAPI + ArkTS layout, while single keystroke echoes stay snappy.
    let mut out_buf: Vec<u8> = Vec::with_capacity(8192);
    let flush_delay = Duration::from_millis(8);
    let flush_sleep = tokio::time::sleep(Duration::from_secs(3600));
    tokio::pin!(flush_sleep);

    loop {
        tokio::select! {
            biased;
            cmd = rx.recv() => {
                let Some(cmd) = cmd else { break; };
                match cmd {
                    ProtoCmd::Close => {
                        let _ = channel.eof().await;
                        let _ = channel.close().await;
                        break;
                    }
                    ProtoCmd::SshInput(data) | ProtoCmd::Text(data) => {
                        if !data.is_empty() {
                            if let Err(e) = channel.data(data.as_bytes()).await {
                                return Err(format!("SSH write error: {e}"));
                            }
                        }
                    }
                    ProtoCmd::SshResize { cols, rows } => {
                        let _ = channel.window_change(cols, rows, 0, 0).await;
                    }
                    _ => {}
                }
            }
            _ = &mut flush_sleep, if !out_buf.is_empty() => {
                let b64 = B64.encode(&out_buf);
                out_buf.clear();
                emit_event(sid, "ssh_output", &[("data", serde_json::json!(b64))]);
            }
            msg = channel.wait() => {
                let Some(msg) = msg else { break; };
                match msg {
                    ChannelMsg::Data { data } | ChannelMsg::ExtendedData { data, .. } => {
                        let was_empty = out_buf.is_empty();
                        out_buf.extend_from_slice(&data[..]);
                        if out_buf.len() >= 32 * 1024 {
                            let b64 = B64.encode(&out_buf);
                            out_buf.clear();
                            emit_event(sid, "ssh_output", &[("data", serde_json::json!(b64))]);
                        } else if was_empty {
                            flush_sleep.as_mut().reset(tokio::time::Instant::now() + flush_delay);
                        }
                    }
                    ChannelMsg::Eof | ChannelMsg::Close => {
                        if !out_buf.is_empty() {
                            let b64 = B64.encode(&out_buf);
                            out_buf.clear();
                            emit_event(sid, "ssh_output", &[("data", serde_json::json!(b64))]);
                        }
                        break;
                    }
                    ChannelMsg::ExitStatus { exit_status } => {
                        emit_event(sid, "ssh_exit", &[("code", serde_json::json!(exit_status))]);
                    }
                    _ => {}
                }
            }
        }
    }

    let _ = session
        .disconnect(russh::Disconnect::ByApplication, "closed", "en")
        .await;
    Ok(())
}
