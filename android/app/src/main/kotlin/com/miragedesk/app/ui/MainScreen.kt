package com.miragedesk.app.ui

import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Computer
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Devices
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.Hub
import androidx.compose.material.icons.filled.OpenInBrowser
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Terminal
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.miragedesk.app.bridge.MirageNative
import com.miragedesk.app.data.MirageStore
import com.miragedesk.app.data.buildProtoConnectJson
import com.miragedesk.app.model.HostProfile
import com.miragedesk.app.model.TailscalePeer
import com.miragedesk.app.model.TailscaleStatus
import com.miragedesk.app.ui.theme.MirageColors
import com.miragedesk.app.ui.theme.protoLabel
import com.miragedesk.app.ui.theme.sourceBadgeLabel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

private const val OPT_ID_SERVER = "custom-rendezvous-server"
private const val OPT_RELAY_SERVER = "relay-server"
private const val OPT_API_SERVER = "api-server"
private const val OPT_KEY = "key"
private const val OPT_ENABLE_HWCODEC = "enable-hwcodec"
private const val OPT_ENABLE_ABR = "enable-abr"
private const val OPT_DISABLE_UDP = "disable-udp"
private const val OPT_ENABLE_LAN_DISCOVERY = "enable-lan-discovery"
private const val OPT_DIRECT_SERVER = "direct-server"
private const val OPT_ENABLE_AUDIO = "enable-audio"
private const val OPT_ENABLE_CLIPBOARD = "enable-clipboard"
private const val REPO_URL = "https://github.com/HsMirage/MirageDesk"

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MainScreen(
    store: MirageStore,
    onOpenRemote: (uuid: String, profile: HostProfile) -> Unit,
    onOpenTerminal: (uuid: String, profile: HostProfile) -> Unit,
    onOpenFiles: (uuid: String, peerId: String) -> Unit,
) {
    val context = LocalContext.current
    val config = LocalConfiguration.current
    val scope = rememberCoroutineScope()

    var currentTab by remember { mutableIntStateOf(0) } // 0=RD, 1=MultiProto, 2=Tailscale, 3=Settings
    var otherProto by remember { mutableStateOf("rdp") }
    var hosts by remember { mutableStateOf(store.loadHosts()) }
    var peerIdInput by remember { mutableStateOf("") }
    var connectingId by remember { mutableStateOf("") }
    var settings by remember { mutableStateOf(store.loadControlSettings()) }

    var showAddSheet by remember { mutableStateOf(false) }
    var editingHost by remember { mutableStateOf<HostProfile?>(null) }
    var addInitialProto by remember { mutableStateOf("rustdesk") }

    var showRdSettings by remember { mutableStateOf(false) }
    var showTsConfig by remember { mutableStateOf(false) }
    var tsAuthKey by remember { mutableStateOf(store.loadTsAuthKey()) }
    var tsControlUrl by remember { mutableStateOf(store.loadTsControlUrl()) }
    var tsStatus by remember { mutableStateOf(TailscaleStatus()) }
    var tsBusy by remember { mutableStateOf(false) }

    var moonlightDialog by remember { mutableStateOf<String?>(null) }
    var activeMoonlightSid by remember { mutableStateOf("") }

    fun reloadHosts() {
        hosts = store.loadHosts()
    }

    fun parseTsStatus(raw: String): TailscaleStatus = runCatching {
        val o = JSONObject(raw)
        val arr = o.optJSONArray("devices")
        val peers = mutableListOf<TailscalePeer>()
        if (arr != null) {
            for (i in 0 until arr.length()) {
                val d = arr.optJSONObject(i) ?: continue
                peers.add(
                    TailscalePeer(
                        id = d.optString("id", ""),
                        name = d.optString("name", ""),
                        hostname = d.optString("hostname", ""),
                        os = d.optString("os", ""),
                        ipv4 = d.optString("ipv4", ""),
                        ipv6 = d.optString("ipv6", ""),
                        online = d.optBoolean("online", false),
                    ),
                )
            }
        }
        TailscaleStatus(
            ok = o.optBoolean("ok", true),
            running = o.optBoolean("running", false),
            state = o.optString("state", "Stopped"),
            authUrl = o.optString("auth_url", ""),
            localIp = o.optString("local_ip", ""),
            selfName = o.optString("self_name", ""),
            account = o.optString("account", ""),
            tailnet = o.optString("tailnet", ""),
            socksPort = o.optInt("socks_port", 0),
            error = o.optString("error", ""),
            devices = peers,
        )
    }.getOrDefault(TailscaleStatus(ok = false, error = "状态解析失败"))

    fun refreshTsStatus() {
        scope.launch {
            val raw = withContext(Dispatchers.IO) { MirageNative.tailscaleTunnel("status", "{}") }
            tsStatus = parseTsStatus(raw)
        }
    }

    fun runTsAction(action: String) {
        tsBusy = true
        scope.launch {
            val params = JSONObject().apply {
                if (action == "start") {
                    put("hostname", "miragedesk-android")
                    put("auth_key", tsAuthKey)
                    put("control_url", tsControlUrl)
                }
            }.toString()
            val raw = withContext(Dispatchers.IO) { MirageNative.tailscaleTunnel(action, params) }
            tsStatus = parseTsStatus(raw)
            if (tsStatus.error.isNotBlank()) {
                Toast.makeText(context, tsStatus.error, Toast.LENGTH_LONG).show()
            }
            tsBusy = false
        }
    }

    // Listen for Moonlight probe events while on MainScreen.
    LaunchedEffect(Unit) {
        MirageNative.events.collect { ev ->
            if (ev.name == "moonlight_info") {
                val host = ev.str("hostname").ifBlank { ev.str("host") }
                val ver = ev.str("appversion")
                val paired = if (ev.bool("paired")) "已配对" else "未配对"
                val codecs = ev.str("codecs")
                val state = ev.str("state")
                moonlightDialog = buildString {
                    appendLine("主机: $host")
                    appendLine("版本: $ver")
                    appendLine("状态: $state ($paired)")
                    appendLine("编码能力: $codecs")
                    append("\n提示: ENet + RTP/FEC 串流将在后续版本接入。")
                }
                if (activeMoonlightSid.isNotBlank()) {
                    MirageNative.sessionClose(activeMoonlightSid)
                    activeMoonlightSid = ""
                }
                connectingId = ""
            } else if (ev.name == "msgbox" && activeMoonlightSid.isNotBlank() && ev.sid == activeMoonlightSid) {
                moonlightDialog = ev.str("text")
                MirageNative.sessionClose(activeMoonlightSid)
                activeMoonlightSid = ""
                connectingId = ""
            }
        }
    }

    // Poll Tailscale tunnel status while on Tab 2.
    LaunchedEffect(currentTab) {
        if (currentTab == 2) {
            refreshTsStatus()
            while (currentTab == 2) {
                delay(2500)
                val raw = withContext(Dispatchers.IO) { MirageNative.tailscaleTunnel("status", "{}") }
                tsStatus = parseTsStatus(raw)
            }
        }
    }

    DisposableEffect(Unit) {
        onDispose {
            if (activeMoonlightSid.isNotBlank()) {
                MirageNative.sessionClose(activeMoonlightSid)
            }
        }
    }

    fun connectHost(profile: HostProfile, fileTransfer: Boolean = false) {
        if (profile.host.isBlank()) return
        val proto = profile.protocol.lowercase()
        connectingId = profile.id.ifBlank { profile.host }
        store.touchHostUsed(profile.id)
        reloadHosts()

        scope.launch {
            if (proto == "rustdesk") {
                val kind = if (fileTransfer) MirageNative.SESSION_KIND_FILE_TRANSFER else MirageNative.SESSION_KIND_CONTROL
                val uuid = withContext(Dispatchers.IO) {
                    MirageNative.sessionNew(profile.host.trim(), kind, profile.password, false)
                }
                connectingId = ""
                if (uuid.isBlank()) {
                    Toast.makeText(context, "创建 RustDesk 会话失败", Toast.LENGTH_SHORT).show()
                    return@launch
                }
                if (fileTransfer) {
                    onOpenFiles(uuid, profile.host.trim())
                } else {
                    onOpenRemote(uuid, profile)
                }
            } else {
                val dm = context.resources.displayMetrics
                val w = maxOf(config.screenWidthDp * dm.density.toInt(), 720).coerceAtMost(1920)
                val h = maxOf(config.screenHeightDp * dm.density.toInt(), 1280).coerceAtMost(1920)
                val cfgJson = buildProtoConnectJson(profile, settings, w, h)
                val uuid = withContext(Dispatchers.IO) { MirageNative.protoConnect(cfgJson) }
                if (uuid.isBlank()) {
                    connectingId = ""
                    Toast.makeText(context, "发起 ${protoLabel(proto)} 连接失败", Toast.LENGTH_SHORT).show()
                    return@launch
                }
                when (proto) {
                    "ssh" -> {
                        connectingId = ""
                        onOpenTerminal(uuid, profile)
                    }
                    "moonlight" -> {
                        activeMoonlightSid = uuid
                        moonlightDialog = "正在探测 Sunshine 主机 ${profile.host}…"
                    }
                    else -> {
                        connectingId = ""
                        onOpenRemote(uuid, profile)
                    }
                }
            }
        }
    }

    Scaffold(
        containerColor = MirageColors.BgCanvas,
        floatingActionButton = {
            if (currentTab == 0 || currentTab == 1) {
                FloatingActionButton(
                    onClick = {
                        editingHost = null
                        addInitialProto = if (currentTab == 0) "rustdesk" else otherProto
                        showAddSheet = true
                    },
                    containerColor = MirageColors.Brand,
                    contentColor = Color.White,
                    shape = CircleShape,
                ) {
                    Icon(Icons.Filled.Add, contentDescription = "添加设备")
                }
            }
        },
        bottomBar = {
            NavigationBar(containerColor = MirageColors.BgCard) {
                NavigationBarItem(
                    selected = currentTab == 0,
                    onClick = { currentTab = 0 },
                    icon = { Icon(Icons.Filled.Computer, contentDescription = null) },
                    label = { Text("RustDesk", fontSize = 11.sp) },
                )
                NavigationBarItem(
                    selected = currentTab == 1,
                    onClick = { currentTab = 1 },
                    icon = { Icon(Icons.Filled.Devices, contentDescription = null) },
                    label = { Text("多协议", fontSize = 11.sp) },
                )
                NavigationBarItem(
                    selected = currentTab == 2,
                    onClick = { currentTab = 2 },
                    icon = { Icon(Icons.Filled.Hub, contentDescription = null) },
                    label = { Text("组网", fontSize = 11.sp) },
                )
                NavigationBarItem(
                    selected = currentTab == 3,
                    onClick = { currentTab = 3 },
                    icon = { Icon(Icons.Filled.Settings, contentDescription = null) },
                    label = { Text("设置", fontSize = 11.sp) },
                )
            }
        },
    ) { padding ->
        Box(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding),
        ) {
            if (!MirageNative.initialized && MirageNative.initError.isNotBlank()) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(16.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(MirageColors.DangerSoft)
                        .padding(12.dp),
                ) {
                    Text(
                        text = "核心库初始化失败：${MirageNative.initError}",
                        color = MirageColors.Danger,
                        fontSize = 12.sp,
                    )
                }
            }

            when (currentTab) {
                // ---------------- Tab 0: RustDesk ----------------
                0 -> {
                    val rdHosts = hosts.filter { it.protocol == "rustdesk" }
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(16.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        item {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Column {
                                    Text(
                                        "MirageDesk",
                                        fontSize = 24.sp,
                                        fontWeight = FontWeight.Bold,
                                        color = MirageColors.TextPrimary,
                                    )
                                    Text(
                                        "RustDesk 远程桌面",
                                        fontSize = 12.sp,
                                        color = MirageColors.TextMuted,
                                    )
                                }
                                IconButton(onClick = { showRdSettings = true }) {
                                    Icon(Icons.Filled.Tune, contentDescription = "服务器设置", tint = MirageColors.TextPrimary)
                                }
                            }
                        }

                        item {
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(16.dp))
                                    .background(MirageColors.BgCard)
                                    .border(1.dp, MirageColors.Border, RoundedCornerShape(16.dp))
                                    .padding(14.dp),
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                OutlinedTextField(
                                    value = peerIdInput,
                                    onValueChange = { peerIdInput = it },
                                    label = { Text("输入 RustDesk ID 或内网 IP") },
                                    singleLine = true,
                                    modifier = Modifier.fillMaxWidth(),
                                )
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Button(
                                        onClick = {
                                            val target = peerIdInput.trim()
                                            if (target.isEmpty()) return@Button
                                            val saved = store.upsertHost(
                                                HostProfile(
                                                    id = "",
                                                    name = target,
                                                    protocol = "rustdesk",
                                                    host = target,
                                                    lastUsedAt = System.currentTimeMillis(),
                                                ),
                                            )
                                            reloadHosts()
                                            connectHost(saved, fileTransfer = false)
                                        },
                                        enabled = peerIdInput.isNotBlank() && connectingId.isEmpty(),
                                        colors = ButtonDefaults.buttonColors(containerColor = MirageColors.Brand),
                                        modifier = Modifier.weight(1f),
                                    ) {
                                        Icon(Icons.Filled.PlayArrow, contentDescription = null, modifier = Modifier.size(18.dp))
                                        Spacer(Modifier.width(4.dp))
                                        Text("远程控制")
                                    }
                                    OutlinedButton(
                                        onClick = {
                                            val target = peerIdInput.trim()
                                            if (target.isEmpty()) return@OutlinedButton
                                            connectHost(
                                                HostProfile(id = "", protocol = "rustdesk", host = target),
                                                fileTransfer = true,
                                            )
                                        },
                                        enabled = peerIdInput.isNotBlank() && connectingId.isEmpty(),
                                    ) {
                                        Icon(Icons.Filled.Folder, contentDescription = null, modifier = Modifier.size(18.dp))
                                        Spacer(Modifier.width(4.dp))
                                        Text("文件")
                                    }
                                }
                            }
                        }

                        if (rdHosts.isEmpty()) {
                            item {
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(vertical = 40.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Text(
                                        "点击右下角 + 添加或局域网扫描设备",
                                        color = MirageColors.TextMuted,
                                        fontSize = 13.sp,
                                    )
                                }
                            }
                        } else {
                            items(rdHosts, key = { it.id }) { item ->
                                HostCard(
                                    host = item,
                                    busy = connectingId == item.id,
                                    onConnect = { connectHost(item, fileTransfer = false) },
                                    onFiles = { connectHost(item, fileTransfer = true) },
                                    onEdit = {
                                        editingHost = item
                                        showAddSheet = true
                                    },
                                    onDelete = {
                                        store.deleteHost(item.id)
                                        reloadHosts()
                                    },
                                )
                            }
                        }
                    }
                }

                // ---------------- Tab 1: Multi-Protocol ----------------
                1 -> {
                    val filtered = hosts.filter { it.protocol == otherProto }
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(16.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        item {
                            Text(
                                "多协议工作台",
                                fontSize = 22.sp,
                                fontWeight = FontWeight.Bold,
                                color = MirageColors.TextPrimary,
                            )
                        }
                        item {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(MirageColors.BgSubtle)
                                    .padding(4.dp),
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                listOf("rdp", "vnc", "ssh", "moonlight").forEach { p ->
                                    val selected = otherProto == p
                                    Box(
                                        modifier = Modifier
                                            .weight(1f)
                                            .clip(RoundedCornerShape(9.dp))
                                            .background(if (selected) MirageColors.BgCard else Color.Transparent)
                                            .clickable { otherProto = p }
                                            .padding(vertical = 8.dp),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        Text(
                                            text = if (p == "moonlight") "ML" else p.uppercase(),
                                            fontSize = 13.sp,
                                            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                            color = if (selected) MirageColors.TextPrimary else MirageColors.TextSecondary,
                                        )
                                    }
                                }
                            }
                        }
                        if (filtered.isEmpty()) {
                            item {
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(vertical = 48.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Text(
                                        "暂无 ${protoLabel(otherProto)} 设备，点击右下角 + 添加",
                                        color = MirageColors.TextMuted,
                                        fontSize = 13.sp,
                                    )
                                }
                            }
                        } else {
                            items(filtered, key = { it.id }) { item ->
                                HostCard(
                                    host = item,
                                    busy = connectingId == item.id,
                                    onConnect = { connectHost(item) },
                                    onFiles = null,
                                    onEdit = {
                                        editingHost = item
                                        showAddSheet = true
                                    },
                                    onDelete = {
                                        store.deleteHost(item.id)
                                        reloadHosts()
                                    },
                                )
                            }
                        }
                    }
                }

                // ---------------- Tab 2: Tailscale tsnet ----------------
                2 -> {
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(16.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        item {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Column {
                                    Text(
                                        "Tailscale 组网",
                                        fontSize = 22.sp,
                                        fontWeight = FontWeight.Bold,
                                        color = MirageColors.TextPrimary,
                                    )
                                    Text(
                                        "内置用户态 tsnet · 无需系统 VPN",
                                        fontSize = 12.sp,
                                        color = MirageColors.TextMuted,
                                    )
                                }
                                Row {
                                    IconButton(onClick = { refreshTsStatus() }) {
                                        Icon(Icons.Filled.Refresh, contentDescription = "刷新")
                                    }
                                    IconButton(onClick = { showTsConfig = true }) {
                                        Icon(Icons.Filled.Tune, contentDescription = "配置")
                                    }
                                }
                            }
                        }

                        item {
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(16.dp))
                                    .background(MirageColors.BgCard)
                                    .border(1.dp, MirageColors.Border, RoundedCornerShape(16.dp))
                                    .padding(14.dp),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Row(verticalAlignment = Alignment.CenterVertically) {
                                        Box(
                                            modifier = Modifier
                                                .size(10.dp)
                                                .clip(CircleShape)
                                                .background(
                                                    when {
                                                        tsStatus.running && tsStatus.localIp.isNotBlank() -> MirageColors.Success
                                                        tsStatus.state == "NeedsLogin" || tsStatus.state == "Starting" -> MirageColors.Warning
                                                        else -> MirageColors.TextMuted
                                                    },
                                                ),
                                        )
                                        Spacer(Modifier.width(8.dp))
                                        Text(
                                            text = tsStatus.state.ifBlank { "Stopped" },
                                            fontWeight = FontWeight.SemiBold,
                                            fontSize = 15.sp,
                                            color = MirageColors.TextPrimary,
                                        )
                                    }
                                    if (tsStatus.localIp.isNotBlank()) {
                                        Text(
                                            text = tsStatus.localIp,
                                            fontSize = 13.sp,
                                            fontWeight = FontWeight.Medium,
                                            color = Color(0xFF0D9488),
                                        )
                                    }
                                }
                                if (tsStatus.account.isNotBlank() || tsStatus.tailnet.isNotBlank()) {
                                    Text(
                                        text = listOf(tsStatus.account, tsStatus.tailnet).filter { it.isNotBlank() }.joinToString(" · "),
                                        fontSize = 12.sp,
                                        color = MirageColors.TextSecondary,
                                    )
                                }
                                if (tsStatus.error.isNotBlank()) {
                                    Text(tsStatus.error, fontSize = 12.sp, color = MirageColors.Danger)
                                }
                                if (tsStatus.authUrl.isNotBlank()) {
                                    Button(
                                        onClick = {
                                            runCatching {
                                                context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(tsStatus.authUrl)))
                                            }
                                        },
                                        colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0D9488)),
                                        modifier = Modifier.fillMaxWidth(),
                                    ) {
                                        Icon(Icons.Filled.OpenInBrowser, contentDescription = null, modifier = Modifier.size(18.dp))
                                        Spacer(Modifier.width(6.dp))
                                        Text("在浏览器中登录 Tailscale")
                                    }
                                }
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    if (!tsStatus.running && tsStatus.state != "NeedsLogin") {
                                        Button(
                                            onClick = { runTsAction("start") },
                                            enabled = !tsBusy,
                                            colors = ButtonDefaults.buttonColors(containerColor = MirageColors.Brand),
                                            modifier = Modifier.weight(1f),
                                        ) {
                                            if (tsBusy) {
                                                CircularProgressIndicator(modifier = Modifier.size(16.dp), color = Color.White, strokeWidth = 2.dp)
                                            } else {
                                                Text("启动隧道")
                                            }
                                        }
                                    } else {
                                        OutlinedButton(
                                            onClick = { runTsAction("stop") },
                                            enabled = !tsBusy,
                                            modifier = Modifier.weight(1f),
                                        ) { Text("停止") }
                                        OutlinedButton(
                                            onClick = { runTsAction("logout") },
                                            enabled = !tsBusy,
                                        ) { Text("登出", color = MirageColors.Danger) }
                                    }
                                }
                            }
                        }

                        if (tsStatus.devices.isNotEmpty()) {
                            item {
                                Text(
                                    "节点列表 (${tsStatus.devices.size})",
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = MirageColors.TextSecondary,
                                )
                            }
                            items(tsStatus.devices, key = { it.id.ifBlank { it.primaryIp() } }) { peer ->
                                val ip = peer.primaryIp()
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(14.dp))
                                        .background(MirageColors.BgCard)
                                        .border(1.dp, MirageColors.Border, RoundedCornerShape(14.dp))
                                        .padding(12.dp),
                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Row(verticalAlignment = Alignment.CenterVertically) {
                                            Box(
                                                modifier = Modifier
                                                    .size(8.dp)
                                                    .clip(CircleShape)
                                                    .background(if (peer.online) MirageColors.Success else MirageColors.TextMuted),
                                            )
                                            Spacer(Modifier.width(8.dp))
                                            Column {
                                                Text(
                                                    text = peer.hostname.ifBlank { peer.name },
                                                    fontWeight = FontWeight.SemiBold,
                                                    fontSize = 14.sp,
                                                    color = MirageColors.TextPrimary,
                                                )
                                                Text(
                                                    text = "$ip · ${peer.os}",
                                                    fontSize = 12.sp,
                                                    color = MirageColors.TextMuted,
                                                )
                                            }
                                        }
                                    }
                                    // RD quick button placed first, matching HarmonyOS layout.
                                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        listOf("rustdesk" to "RD", "rdp" to "RDP", "vnc" to "VNC", "ssh" to "SSH", "moonlight" to "ML")
                                            .forEach { (proto, label) ->
                                                Box(
                                                    modifier = Modifier
                                                        .weight(1f)
                                                        .clip(RoundedCornerShape(8.dp))
                                                        .background(if (proto == "rustdesk") MirageColors.Brand else MirageColors.BgSubtle)
                                                        .clickable(enabled = ip.isNotBlank()) {
                                                            val p = store.upsertHost(
                                                                HostProfile(
                                                                    id = "",
                                                                    name = peer.hostname.ifBlank { peer.name },
                                                                    protocol = proto,
                                                                    host = ip,
                                                                    source = "tailscale",
                                                                    lastUsedAt = System.currentTimeMillis(),
                                                                ),
                                                            )
                                                            reloadHosts()
                                                            if (proto == "ssh" || proto == "rdp") {
                                                                editingHost = p
                                                                showAddSheet = true
                                                            } else {
                                                                connectHost(p)
                                                            }
                                                        }
                                                        .padding(vertical = 7.dp),
                                                    contentAlignment = Alignment.Center,
                                                ) {
                                                    Text(
                                                        label,
                                                        fontSize = 11.sp,
                                                        fontWeight = FontWeight.SemiBold,
                                                        color = if (proto == "rustdesk") Color.White else MirageColors.TextPrimary,
                                                    )
                                                }
                                            }
                                    }
                                }
                            }
                        }
                    }
                }

                // ---------------- Tab 3: Settings ----------------
                3 -> {
                    Column(
                        modifier = Modifier
                            .fillMaxSize()
                            .verticalScroll(rememberScrollState())
                            .padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Text(
                            "设置",
                            fontSize = 22.sp,
                            fontWeight = FontWeight.Bold,
                            color = MirageColors.TextPrimary,
                        )

                        SettingsCard(title = "RustDesk 服务器") {
                            OutlinedButton(
                                onClick = { showRdSettings = true },
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                Icon(Icons.Filled.Tune, contentDescription = null, modifier = Modifier.size(18.dp))
                                Spacer(Modifier.width(6.dp))
                                Text("配置自建 ID / 中继 / Key / 编解码")
                            }
                        }

                        SettingsCard(title = "默认远控交互模式") {
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                listOf("office" to "触控办公", "trackpad" to "触控板", "watch" to "只读观看").forEach { (id, label) ->
                                    val sel = settings.preset == id
                                    Box(
                                        modifier = Modifier
                                            .weight(1f)
                                            .clip(RoundedCornerShape(10.dp))
                                            .background(if (sel) MirageColors.Brand else MirageColors.BgSubtle)
                                            .clickable {
                                                settings = settings.copy(preset = id)
                                                store.saveControlSettings(settings)
                                            }
                                            .padding(vertical = 10.dp),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        Text(
                                            label,
                                            fontSize = 12.sp,
                                            fontWeight = FontWeight.Medium,
                                            color = if (sel) Color.White else MirageColors.TextPrimary,
                                        )
                                    }
                                }
                            }
                        }

                        SettingsCard(title = "关于 MirageDesk Android") {
                            Text("应用版本：v1.0.11", fontSize = 13.sp, color = MirageColors.TextPrimary)
                            Text(
                                "Rust 核心版本：${MirageNative.version().ifBlank { "未加载" }}",
                                fontSize = 12.sp,
                                color = MirageColors.TextSecondary,
                            )
                            Text(
                                "支持协议：RustDesk / RDP / VNC / SSH / Moonlight 探测 + 内置 Tailscale tsnet",
                                fontSize = 12.sp,
                                color = MirageColors.TextSecondary,
                            )
                            TextButton(
                                onClick = {
                                    runCatching {
                                        context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(REPO_URL)))
                                    }
                                },
                            ) {
                                Text("打开 GitHub 开源仓库")
                            }
                        }
                    }
                }
            }
        }
    }

    if (showAddSheet) {
        AddHostSheet(
            initialProtocol = editingHost?.protocol ?: addInitialProto,
            editing = editingHost,
            onDismiss = {
                showAddSheet = false
                editingHost = null
            },
            onSave = { saved ->
                store.upsertHost(saved)
                reloadHosts()
                showAddSheet = false
                editingHost = null
            },
        )
    }

    if (showRdSettings) {
        RustDeskSettingsSheet(
            onDismiss = { showRdSettings = false },
        )
    }

    if (showTsConfig) {
        AlertDialog(
            onDismissRequest = { showTsConfig = false },
            title = { Text("Tailscale 高级配置") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedTextField(
                        value = tsAuthKey,
                        onValueChange = { tsAuthKey = it },
                        label = { Text("Auth Key（可选）") },
                        singleLine = true,
                        visualTransformation = PasswordVisualTransformation(),
                        modifier = Modifier.fillMaxWidth(),
                    )
                    OutlinedTextField(
                        value = tsControlUrl,
                        onValueChange = { tsControlUrl = it },
                        label = { Text("Headscale Control URL（可选）") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            },
            confirmButton = {
                Button(
                    onClick = {
                        store.saveTsAuthKey(tsAuthKey)
                        store.saveTsControlUrl(tsControlUrl)
                        showTsConfig = false
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = MirageColors.Brand),
                ) { Text("保存") }
            },
            dismissButton = {
                TextButton(onClick = { showTsConfig = false }) { Text("取消") }
            },
        )
    }

    if (moonlightDialog != null) {
        AlertDialog(
            onDismissRequest = { moonlightDialog = null },
            title = { Text("Sunshine / Moonlight 探测") },
            text = { Text(moonlightDialog.orEmpty(), fontSize = 13.sp) },
            confirmButton = {
                TextButton(onClick = { moonlightDialog = null }) { Text("确定") }
            },
        )
    }
}

@Composable
private fun HostCard(
    host: HostProfile,
    busy: Boolean,
    onConnect: () -> Unit,
    onFiles: (() -> Unit)?,
    onEdit: () -> Unit,
    onDelete: () -> Unit,
) {
    val (badgeText, badgeColor) = sourceBadgeLabel(host.source, host.host)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(MirageColors.BgCard)
            .border(1.dp, MirageColors.Border, RoundedCornerShape(14.dp))
            .clickable(enabled = !busy, onClick = onConnect)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            modifier = Modifier
                .size(40.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(MirageColors.BrandSoft),
            contentAlignment = Alignment.Center,
        ) {
            if (busy) {
                CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp, color = MirageColors.Brand)
            } else {
                Icon(
                    imageVector = if (host.protocol == "ssh") Icons.Filled.Terminal else Icons.Filled.Computer,
                    contentDescription = null,
                    tint = MirageColors.Brand,
                    modifier = Modifier.size(20.dp),
                )
            }
        }
        Spacer(Modifier.width(12.dp))
        Column(modifier = Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    text = host.displayTitle(),
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = MirageColors.TextPrimary,
                )
                if (badgeText.isNotEmpty()) {
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(5.dp))
                            .background(badgeColor.copy(alpha = 0.12f))
                            .padding(horizontal = 5.dp, vertical = 1.dp),
                    ) {
                        Text(badgeText, fontSize = 10.sp, color = badgeColor, fontWeight = FontWeight.Medium)
                    }
                }
            }
            Text(
                text = host.subtitle(),
                fontSize = 12.sp,
                color = MirageColors.TextMuted,
            )
        }
        if (onFiles != null) {
            IconButton(onClick = onFiles, modifier = Modifier.size(34.dp)) {
                Icon(Icons.Filled.Folder, contentDescription = "文件传输", modifier = Modifier.size(18.dp), tint = MirageColors.TextSecondary)
            }
        }
        IconButton(onClick = onEdit, modifier = Modifier.size(34.dp)) {
            Icon(Icons.Filled.Edit, contentDescription = "编辑", modifier = Modifier.size(18.dp), tint = MirageColors.TextSecondary)
        }
        IconButton(onClick = onDelete, modifier = Modifier.size(34.dp)) {
            Icon(Icons.Filled.Delete, contentDescription = "删除", modifier = Modifier.size(18.dp), tint = MirageColors.TextMuted)
        }
    }
}

@Composable
private fun SettingsCard(title: String, content: @Composable () -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(MirageColors.BgCard)
            .border(1.dp, MirageColors.Border, RoundedCornerShape(16.dp))
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(title, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = MirageColors.TextPrimary)
        content()
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun RustDeskSettingsSheet(onDismiss: () -> Unit) {
    var idServer by remember { mutableStateOf(MirageNative.getOption(OPT_ID_SERVER)) }
    var relayServer by remember { mutableStateOf(MirageNative.getOption(OPT_RELAY_SERVER)) }
    var apiServer by remember { mutableStateOf(MirageNative.getOption(OPT_API_SERVER)) }
    var key by remember { mutableStateOf(MirageNative.getOption(OPT_KEY)) }
    var hwCodec by remember { mutableStateOf(MirageNative.getOption(OPT_ENABLE_HWCODEC) != "N") }
    var abr by remember { mutableStateOf(MirageNative.getOption(OPT_ENABLE_ABR) != "N") }
    var disableUdp by remember { mutableStateOf(MirageNative.getOption(OPT_DISABLE_UDP) == "Y") }
    var lanDisc by remember { mutableStateOf(MirageNative.getOption(OPT_ENABLE_LAN_DISCOVERY) != "N") }
    var directIp by remember { mutableStateOf(MirageNative.getOption(OPT_DIRECT_SERVER) == "Y") }
    var audio by remember { mutableStateOf(MirageNative.getOption(OPT_ENABLE_AUDIO) != "N") }
    var clipboard by remember { mutableStateOf(MirageNative.getOption(OPT_ENABLE_CLIPBOARD) != "N") }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = MirageColors.BgCard) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp)
                .padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text("RustDesk 服务器与网络", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = MirageColors.TextPrimary)
            OutlinedTextField(value = idServer, onValueChange = { idServer = it }, label = { Text("ID 服务器") }, singleLine = true, modifier = Modifier.fillMaxWidth())
            OutlinedTextField(value = relayServer, onValueChange = { relayServer = it }, label = { Text("中继服务器") }, singleLine = true, modifier = Modifier.fillMaxWidth())
            OutlinedTextField(value = apiServer, onValueChange = { apiServer = it }, label = { Text("API 服务器") }, singleLine = true, modifier = Modifier.fillMaxWidth())
            OutlinedTextField(value = key, onValueChange = { key = it }, label = { Text("Key") }, singleLine = true, modifier = Modifier.fillMaxWidth())

            ToggleRow("硬件解码 (H.264 / H.265)", hwCodec) { hwCodec = it }
            ToggleRow("自适应码率 (ABR)", abr) { abr = it }
            ToggleRow("禁用 UDP（强制 TCP）", disableUdp) { disableUdp = it }
            ToggleRow("局域网发现", lanDisc) { lanDisc = it }
            ToggleRow("允许 IP 直连", directIp) { directIp = it }
            ToggleRow("启用音频", audio) { audio = it }
            ToggleRow("同步剪贴板", clipboard) { clipboard = it }

            Spacer(Modifier.height(6.dp))
            Button(
                onClick = {
                    MirageNative.setOption(OPT_ID_SERVER, idServer.trim())
                    MirageNative.setOption(OPT_RELAY_SERVER, relayServer.trim())
                    MirageNative.setOption(OPT_API_SERVER, apiServer.trim())
                    MirageNative.setOption(OPT_KEY, key.trim())
                    MirageNative.setOption(OPT_ENABLE_HWCODEC, if (hwCodec) "Y" else "N")
                    MirageNative.setOption(OPT_ENABLE_ABR, if (abr) "Y" else "N")
                    MirageNative.setOption(OPT_DISABLE_UDP, if (disableUdp) "Y" else "N")
                    MirageNative.setOption(OPT_ENABLE_LAN_DISCOVERY, if (lanDisc) "Y" else "N")
                    MirageNative.setOption(OPT_DIRECT_SERVER, if (directIp) "Y" else "N")
                    MirageNative.setOption(OPT_ENABLE_AUDIO, if (audio) "Y" else "N")
                    MirageNative.setOption(OPT_ENABLE_CLIPBOARD, if (clipboard) "Y" else "N")
                    onDismiss()
                },
                colors = ButtonDefaults.buttonColors(containerColor = MirageColors.Brand),
                modifier = Modifier.fillMaxWidth(),
            ) { Text("保存") }
        }
    }
}

@Composable
private fun ToggleRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, fontSize = 14.sp, color = MirageColors.TextPrimary)
        Switch(checked = checked, onCheckedChange = onChange)
    }
}
