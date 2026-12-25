package com.miragedesk.app.data

import android.content.Context
import android.content.SharedPreferences
import com.miragedesk.app.model.ControlSettings
import com.miragedesk.app.model.HostProfile
import com.miragedesk.app.model.SshSnippet
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

class MirageStore(context: Context) {
    private val prefs: SharedPreferences =
        context.getSharedPreferences("miragedesk_store", Context.MODE_PRIVATE)

    fun loadHosts(): List<HostProfile> {
        val raw = prefs.getString(KEY_HOSTS, "[]") ?: "[]"
        return runCatching {
            val arr = JSONArray(raw)
            val list = mutableListOf<HostProfile>()
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val h = HostProfile.fromJson(obj)
                if (h.id.isNotBlank() && h.host.isNotBlank()) {
                    list.add(h)
                }
            }
            list.sortedByDescending { it.lastUsedAt }
        }.getOrDefault(emptyList())
    }

    fun saveHosts(hosts: List<HostProfile>) {
        val arr = JSONArray()
        hosts.forEach { arr.put(it.toJson()) }
        prefs.edit().putString(KEY_HOSTS, arr.toString()).apply()
    }

    fun upsertHost(profile: HostProfile): HostProfile {
        val list = loadHosts().toMutableList()
        val normalizedId = profile.id.ifBlank { UUID.randomUUID().toString() }
        val normalized = profile.copy(
            id = normalizedId,
            protocol = profile.protocol.lowercase(),
            port = if (profile.port > 0) profile.port else HostProfile.defaultPortFor(profile.protocol),
        )

        // Match by explicit id first, or deduplicate by (protocol, host, port, username, domain).
        val existingIdx = list.indexOfFirst { it.id == normalized.id }.takeIf { it >= 0 }
            ?: list.indexOfFirst {
                it.protocol == normalized.protocol &&
                    it.host.equals(normalized.host, ignoreCase = true) &&
                    it.port == normalized.port &&
                    it.username == normalized.username &&
                    it.domain == normalized.domain
            }

        val merged = if (existingIdx >= 0) {
            val old = list[existingIdx]
            val kept = normalized.copy(
                id = old.id,
                name = normalized.name.ifBlank { old.name },
                remark = normalized.remark.ifBlank { old.remark },
                password = normalized.password.ifBlank { old.password },
                passphrase = normalized.passphrase.ifBlank { old.passphrase },
                privateKey = normalized.privateKey.ifBlank { old.privateKey },
                source = normalized.source.ifBlank { old.source },
                lastUsedAt = maxOf(normalized.lastUsedAt, old.lastUsedAt),
            )
            list[existingIdx] = kept
            kept
        } else {
            list.add(0, normalized)
            normalized
        }
        saveHosts(list)
        return merged
    }

    fun touchHostUsed(id: String) {
        val list = loadHosts().toMutableList()
        val idx = list.indexOfFirst { it.id == id }
        if (idx >= 0) {
            list[idx] = list[idx].copy(lastUsedAt = System.currentTimeMillis())
            saveHosts(list)
        }
    }

    fun deleteHost(id: String) {
        saveHosts(loadHosts().filterNot { it.id == id })
    }

    fun loadTsAuthKey(): String = prefs.getString(KEY_TS_AUTH_KEY, "") ?: ""
    fun saveTsAuthKey(v: String) = prefs.edit().putString(KEY_TS_AUTH_KEY, v.trim()).apply()

    fun loadTsControlUrl(): String = prefs.getString(KEY_TS_URL, "") ?: ""
    fun saveTsControlUrl(v: String) = prefs.edit().putString(KEY_TS_URL, v.trim()).apply()

    fun loadControlSettings(): ControlSettings = ControlSettings(
        preset = prefs.getString(KEY_CTRL_PRESET, "office") ?: "office",
        customFps = prefs.getInt(KEY_CTRL_FPS, 60).coerceIn(5, 120),
        rdpScale = prefs.getInt(KEY_RDP_SCALE, 100).coerceIn(100, 200),
        rdpColorDepth = prefs.getInt(KEY_RDP_DEPTH, 32),
        rdpPerfMode = prefs.getString(KEY_RDP_PERF, "lan") ?: "lan",
        vncColorDepth = prefs.getInt(KEY_VNC_DEPTH, 32),
        vncCompress = prefs.getBoolean(KEY_VNC_COMPRESS, true),
        vncMaxFps = prefs.getInt(KEY_VNC_FPS, 30),
        vncViewOnly = prefs.getBoolean(KEY_VNC_VIEW_ONLY, false),
        sshTerm = prefs.getString(KEY_SSH_TERM, "xterm-256color") ?: "xterm-256color",
        sshKeepalive = prefs.getInt(KEY_SSH_KEEPALIVE, 20),
        sshTheme = prefs.getString(KEY_SSH_THEME, "ink") ?: "ink",
        sshFontSizeSp = prefs.getFloat(KEY_SSH_FONT, 13f).coerceIn(9f, 24f),
    )

    fun saveControlSettings(s: ControlSettings) {
        prefs.edit()
            .putString(KEY_CTRL_PRESET, s.preset)
            .putInt(KEY_CTRL_FPS, s.customFps.coerceIn(5, 120))
            .putInt(KEY_RDP_SCALE, s.rdpScale.coerceIn(100, 200))
            .putInt(KEY_RDP_DEPTH, s.rdpColorDepth)
            .putString(KEY_RDP_PERF, s.rdpPerfMode)
            .putInt(KEY_VNC_DEPTH, s.vncColorDepth)
            .putBoolean(KEY_VNC_COMPRESS, s.vncCompress)
            .putInt(KEY_VNC_FPS, s.vncMaxFps)
            .putBoolean(KEY_VNC_VIEW_ONLY, s.vncViewOnly)
            .putString(KEY_SSH_TERM, s.sshTerm)
            .putInt(KEY_SSH_KEEPALIVE, s.sshKeepalive)
            .putString(KEY_SSH_THEME, s.sshTheme)
            .putFloat(KEY_SSH_FONT, s.sshFontSizeSp.coerceIn(9f, 24f))
            .apply()
    }

    fun loadCustomSnippets(): List<SshSnippet> {
        val raw = prefs.getString(KEY_SSH_SNIPPETS, "[]") ?: "[]"
        return runCatching {
            val arr = JSONArray(raw)
            buildList {
                for (i in 0 until arr.length()) {
                    val o = arr.optJSONObject(i) ?: continue
                    val s = SshSnippet.fromJson(o)
                    if (s.title.isNotBlank() && s.cmd.isNotBlank()) add(s)
                }
            }
        }.getOrDefault(emptyList())
    }

    fun saveCustomSnippets(snippets: List<SshSnippet>) {
        val arr = JSONArray()
        snippets.forEach { arr.put(it.toJson()) }
        prefs.edit().putString(KEY_SSH_SNIPPETS, arr.toString()).apply()
    }

    fun loadCmdHistory(): List<String> {
        val raw = prefs.getString(KEY_SSH_HISTORY, "[]") ?: "[]"
        return runCatching {
            val arr = JSONArray(raw)
            buildList {
                for (i in 0 until arr.length()) {
                    val s = arr.optString(i, "")
                    if (s.isNotBlank()) add(s)
                }
            }
        }.getOrDefault(emptyList())
    }

    fun pushCmdHistory(cmd: String) {
        val trimmed = cmd.trim()
        if (trimmed.isEmpty()) return
        val next = (listOf(trimmed) + loadCmdHistory().filterNot { it == trimmed }).take(20)
        val arr = JSONArray()
        next.forEach { arr.put(it) }
        prefs.edit().putString(KEY_SSH_HISTORY, arr.toString()).apply()
    }

    companion object {
        private const val KEY_HOSTS = "saved_hosts_v1"
        private const val KEY_TS_AUTH_KEY = "tailscale_auth_key"
        private const val KEY_TS_URL = "tailscale_control_url"
        private const val KEY_CTRL_PRESET = "ctrl_preset"
        private const val KEY_CTRL_FPS = "ctrl_fps"
        private const val KEY_RDP_SCALE = "rdp_scale"
        private const val KEY_RDP_DEPTH = "rdp_depth"
        private const val KEY_RDP_PERF = "rdp_perf"
        private const val KEY_VNC_DEPTH = "vnc_depth"
        private const val KEY_VNC_COMPRESS = "vnc_compress"
        private const val KEY_VNC_FPS = "vnc_fps"
        private const val KEY_VNC_VIEW_ONLY = "vnc_view_only"
        private const val KEY_SSH_TERM = "ssh_term"
        private const val KEY_SSH_KEEPALIVE = "ssh_keepalive"
        private const val KEY_SSH_THEME = "ssh_theme"
        private const val KEY_SSH_FONT = "ssh_font_sp"
        private const val KEY_SSH_SNIPPETS = "ssh_custom_snippets_v1"
        private const val KEY_SSH_HISTORY = "ssh_cmd_history_v1"
    }
}

fun buildProtoConnectJson(profile: HostProfile, settings: ControlSettings, width: Int, height: Int): String =
    JSONObject().apply {
        put("protocol", profile.protocol.lowercase())
        put("host", profile.host.trim())
        put("port", if (profile.port > 0) profile.port else HostProfile.defaultPortFor(profile.protocol))
        put("username", profile.username)
        put("password", profile.password)
        put("passphrase", profile.passphrase)
        put("domain", profile.domain)
        put("private_key", profile.privateKey)
        put("width", if (width > 0) width else profile.width)
        put("height", if (height > 0) height else profile.height)
        put("cols", 80)
        put("rows", 24)
        put("rdp_scale", settings.rdpScale)
        put("color_depth", settings.rdpColorDepth)
        put("rdp_perf_mode", settings.rdpPerfMode)
        put("vnc_color_depth", settings.vncColorDepth)
        put("vnc_compress", settings.vncCompress)
        put("vnc_max_fps", settings.vncMaxFps)
        put("vnc_view_only", settings.vncViewOnly)
        put("ssh_term", settings.sshTerm)
        put("ssh_keepalive", settings.sshKeepalive)
        put("ssh_startup_cmd", profile.startupCmd)
    }.toString()
