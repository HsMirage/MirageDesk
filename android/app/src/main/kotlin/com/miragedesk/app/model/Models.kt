package com.miragedesk.app.model

import org.json.JSONObject

data class HostProfile(
    val id: String,
    val name: String = "",
    val remark: String = "",
    val protocol: String = "rdp", // rustdesk | rdp | vnc | ssh | moonlight
    val host: String = "",
    val port: Int = defaultPortFor(protocol),
    val username: String = "",
    val password: String = "",
    val passphrase: String = "",
    val domain: String = "",
    val privateKey: String = "",
    val startupCmd: String = "",
    val width: Int = 1280,
    val height: Int = 720,
    val source: String = "", // lan | tailscale | custom | official | public
    val lastUsedAt: Long = 0L,
) {
    fun displayTitle(): String = when {
        remark.isNotBlank() -> remark
        name.isNotBlank() -> name
        host.isNotBlank() -> host
        else -> protocol.uppercase()
    }

    fun subtitle(): String = when (protocol.lowercase()) {
        "rustdesk" -> host
        "ssh", "rdp" -> buildString {
            if (username.isNotBlank()) {
                if (domain.isNotBlank()) append("$domain\\")
                append("$username@")
            }
            append(host)
            if (port > 0 && port != defaultPortFor(protocol)) append(":$port")
        }
        else -> if (port > 0 && port != defaultPortFor(protocol)) "$host:$port" else host
    }

    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("name", name)
        put("remark", remark)
        put("protocol", protocol)
        put("host", host)
        put("port", port)
        put("username", username)
        put("password", password)
        put("passphrase", passphrase)
        put("domain", domain)
        put("privateKey", privateKey)
        put("startupCmd", startupCmd)
        put("width", width)
        put("height", height)
        put("source", source)
        put("lastUsedAt", lastUsedAt)
    }

    companion object {
        fun defaultPortFor(proto: String): Int = when (proto.lowercase()) {
            "rdp" -> 3389
            "vnc" -> 5900
            "ssh" -> 22
            "moonlight" -> 47989
            else -> 0
        }

        fun fromJson(o: JSONObject): HostProfile {
            val proto = o.optString("protocol", "rdp").lowercase()
            return HostProfile(
                id = o.optString("id", ""),
                name = o.optString("name", ""),
                remark = o.optString("remark", ""),
                protocol = proto,
                host = o.optString("host", ""),
                port = o.optInt("port", defaultPortFor(proto)),
                username = o.optString("username", ""),
                password = o.optString("password", ""),
                passphrase = o.optString("passphrase", ""),
                domain = o.optString("domain", ""),
                privateKey = o.optString("privateKey", ""),
                startupCmd = o.optString("startupCmd", ""),
                width = o.optInt("width", 1280),
                height = o.optInt("height", 720),
                source = o.optString("source", ""),
                lastUsedAt = o.optLong("lastUsedAt", 0L),
            )
        }
    }
}

data class TailscalePeer(
    val id: String = "",
    val name: String = "",
    val hostname: String = "",
    val os: String = "",
    val ipv4: String = "",
    val ipv6: String = "",
    val online: Boolean = false,
) {
    fun primaryIp(): String = ipv4.ifBlank { ipv6 }
}

data class TailscaleStatus(
    val ok: Boolean = true,
    val running: Boolean = false,
    val state: String = "Stopped",
    val authUrl: String = "",
    val localIp: String = "",
    val selfName: String = "",
    val account: String = "",
    val tailnet: String = "",
    val socksPort: Int = 0,
    val error: String = "",
    val devices: List<TailscalePeer> = emptyList(),
)

data class LanDiscoveredHost(
    val ip: String = "",
    val port: Int = 0,
    val protocol: String = "",
    val name: String = "",
    val peerId: String = "",
    val platform: String = "",
    val detail: String = "",
    val services: List<String> = emptyList(),
)

data class FileEntry(
    val name: String = "",
    val path: String = "",
    val isDir: Boolean = false,
    val size: Long = 0L,
)

data class TransferJob(
    val id: Int,
    val name: String,
    val total: Long,
    val isUpload: Boolean,
    val fileNum: Int = 0,
    val speed: Double = 0.0,
    val finished: Long = 0L,
    val err: String = "",
    val done: Boolean = false,
)

data class SshSnippet(
    val id: String,
    val title: String,
    val cmd: String,
    val group: String = "自定义",
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("title", title)
        put("cmd", cmd)
        put("group", group)
    }

    companion object {
        fun fromJson(o: JSONObject): SshSnippet = SshSnippet(
            id = o.optString("id", ""),
            title = o.optString("title", ""),
            cmd = o.optString("cmd", ""),
            group = o.optString("group", "自定义"),
        )
    }
}

data class ControlSettings(
    val preset: String = "office", // office | trackpad | watch
    val customFps: Int = 60,
    val rdpScale: Int = 100,
    val rdpColorDepth: Int = 32,
    val rdpPerfMode: String = "lan",
    val vncColorDepth: Int = 32,
    val vncCompress: Boolean = true,
    val vncMaxFps: Int = 30,
    val vncViewOnly: Boolean = false,
    val sshTerm: String = "xterm-256color",
    val sshKeepalive: Int = 20,
    val sshTheme: String = "ink", // ink | emerald | amber | paper
    val sshFontSizeSp: Float = 13f,
)
