package com.miragedesk.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Radar
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.miragedesk.app.bridge.MirageNative
import com.miragedesk.app.model.HostProfile
import com.miragedesk.app.model.LanDiscoveredHost
import com.miragedesk.app.ui.theme.MirageColors
import com.miragedesk.app.ui.theme.protoLabel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.util.UUID

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AddHostSheet(
    initialProtocol: String = "rdp",
    editing: HostProfile? = null,
    onDismiss: () -> Unit,
    onSave: (HostProfile) -> Unit,
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()

    var modeTab by remember { mutableIntStateOf(0) } // 0 = 手动填写, 1 = 局域网扫描
    var proto by remember { mutableStateOf((editing?.protocol ?: initialProtocol).lowercase()) }
    var name by remember { mutableStateOf(editing?.name ?: "") }
    var remark by remember { mutableStateOf(editing?.remark ?: "") }
    var host by remember { mutableStateOf(editing?.host ?: "") }
    var port by remember {
        mutableStateOf(
            (editing?.port?.takeIf { it > 0 } ?: HostProfile.defaultPortFor(proto)).let {
                if (it > 0) it.toString() else ""
            },
        )
    }
    var username by remember { mutableStateOf(editing?.username ?: "") }
    var password by remember { mutableStateOf(editing?.password ?: "") }
    var passphrase by remember { mutableStateOf(editing?.passphrase ?: "") }
    var domain by remember { mutableStateOf(editing?.domain ?: "") }
    var privateKey by remember { mutableStateOf(editing?.privateKey ?: "") }
    var startupCmd by remember { mutableStateOf(editing?.startupCmd ?: "") }

    var scanning by remember { mutableStateOf(false) }
    var scanError by remember { mutableStateOf("") }
    var scanResults by remember { mutableStateOf<List<LanDiscoveredHost>>(emptyList()) }

    fun startLanScan(scopeName: String) {
        scanning = true
        scanError = ""
        scope.launch {
            val raw = withContext(Dispatchers.IO) { MirageNative.lanScan(scopeName) }
            runCatching {
                val obj = JSONObject(raw)
                val ok = obj.optBoolean("ok", false)
                val err = obj.optString("error", "")
                val arr = obj.optJSONArray("devices")
                val list = mutableListOf<LanDiscoveredHost>()
                if (arr != null) {
                    for (i in 0 until arr.length()) {
                        val d = arr.optJSONObject(i) ?: continue
                        val svcs = mutableListOf<String>()
                        val sa = d.optJSONArray("services")
                        if (sa != null) {
                            for (j in 0 until sa.length()) {
                                svcs.add(sa.optString(j))
                            }
                        }
                        list.add(
                            LanDiscoveredHost(
                                ip = d.optString("ip", ""),
                                port = d.optInt("port", 0),
                                protocol = d.optString("protocol", scopeName),
                                name = d.optString("name", ""),
                                peerId = d.optString("peer_id", ""),
                                platform = d.optString("platform", ""),
                                detail = d.optString("detail", ""),
                                services = svcs,
                            ),
                        )
                    }
                }
                scanResults = list
                if (!ok && err.isNotBlank()) scanError = err
            }.onFailure {
                scanError = "扫描失败: ${it.message}"
            }
            scanning = false
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = MirageColors.BgCard,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp)
                .padding(bottom = 24.dp),
        ) {
            Text(
                text = if (editing != null) "编辑设备" else "添加设备",
                fontSize = 18.sp,
                fontWeight = FontWeight.Bold,
                color = MirageColors.TextPrimary,
            )
            Spacer(Modifier.height(10.dp))

            if (editing == null) {
                TabRow(selectedTabIndex = modeTab, containerColor = Color.Transparent) {
                    Tab(
                        selected = modeTab == 0,
                        onClick = { modeTab = 0 },
                        text = { Text("手动填写") },
                    )
                    Tab(
                        selected = modeTab == 1,
                        onClick = {
                            modeTab = 1
                            if (scanResults.isEmpty() && !scanning) {
                                startLanScan(if (proto == "rustdesk") "rustdesk" else "tailscale")
                            }
                        },
                        text = { Text("局域网扫描") },
                    )
                }
                Spacer(Modifier.height(12.dp))
            }

            if (modeTab == 0) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(max = 460.dp)
                        .verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    // Protocol selector chips
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        listOf("rustdesk", "rdp", "vnc", "ssh", "moonlight").forEach { p ->
                            val selected = proto == p
                            Box(
                                modifier = Modifier
                                    .weight(1f)
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(if (selected) MirageColors.Brand else MirageColors.BgSubtle)
                                    .clickable {
                                        proto = p
                                        val def = HostProfile.defaultPortFor(p)
                                        port = if (def > 0) def.toString() else ""
                                    }
                                    .padding(vertical = 8.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                Text(
                                    text = if (p == "rustdesk") "RD" else if (p == "moonlight") "ML" else p.uppercase(),
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = if (selected) Color.White else MirageColors.TextSecondary,
                                )
                            }
                        }
                    }

                    OutlinedTextField(
                        value = host,
                        onValueChange = { host = it },
                        label = {
                            Text(if (proto == "rustdesk") "RustDesk ID 或内网 IP" else "主机 IP / 域名")
                        },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )

                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        OutlinedTextField(
                            value = remark,
                            onValueChange = { remark = it },
                            label = { Text("备注名（可选）") },
                            singleLine = true,
                            modifier = Modifier.weight(1f),
                        )
                        if (proto != "rustdesk") {
                            OutlinedTextField(
                                value = port,
                                onValueChange = { port = it.filter { ch -> ch.isDigit() } },
                                label = { Text("端口") },
                                singleLine = true,
                                modifier = Modifier.width(100.dp),
                            )
                        }
                    }

                    if (proto == "rdp" || proto == "ssh") {
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            OutlinedTextField(
                                value = username,
                                onValueChange = { username = it },
                                label = { Text("用户名") },
                                singleLine = true,
                                modifier = Modifier.weight(1f),
                            )
                            if (proto == "rdp") {
                                OutlinedTextField(
                                    value = domain,
                                    onValueChange = { domain = it },
                                    label = { Text("域（可选）") },
                                    singleLine = true,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        }
                    }

                    if (proto != "moonlight") {
                        OutlinedTextField(
                            value = password,
                            onValueChange = { password = it },
                            label = { Text("密码（可选）") },
                            visualTransformation = PasswordVisualTransformation(),
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }

                    if (proto == "ssh") {
                        OutlinedTextField(
                            value = privateKey,
                            onValueChange = { privateKey = it },
                            label = { Text("OpenSSH 私钥（可选）") },
                            maxLines = 4,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        OutlinedTextField(
                            value = passphrase,
                            onValueChange = { passphrase = it },
                            label = { Text("私钥口令（可选）") },
                            visualTransformation = PasswordVisualTransformation(),
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        OutlinedTextField(
                            value = startupCmd,
                            onValueChange = { startupCmd = it },
                            label = { Text("登录后自动执行命令（可选）") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }

                Spacer(Modifier.height(14.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    OutlinedButton(
                        onClick = onDismiss,
                        modifier = Modifier.weight(1f),
                    ) { Text("取消") }
                    Button(
                        onClick = {
                            val h = host.trim()
                            if (h.isEmpty()) return@Button
                            onSave(
                                HostProfile(
                                    id = editing?.id ?: UUID.randomUUID().toString(),
                                    name = name.ifBlank { h },
                                    remark = remark.trim(),
                                    protocol = proto,
                                    host = h,
                                    port = port.toIntOrNull() ?: HostProfile.defaultPortFor(proto),
                                    username = username.trim(),
                                    password = password,
                                    passphrase = passphrase,
                                    domain = domain.trim(),
                                    privateKey = privateKey.trim(),
                                    startupCmd = startupCmd.trim(),
                                    source = editing?.source ?: "",
                                    lastUsedAt = editing?.lastUsedAt ?: System.currentTimeMillis(),
                                ),
                            )
                        },
                        enabled = host.isNotBlank(),
                        colors = ButtonDefaults.buttonColors(containerColor = MirageColors.Brand),
                        modifier = Modifier.weight(1f),
                    ) { Text("保存") }
                }
            } else {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    OutlinedButton(
                        onClick = { startLanScan("rustdesk") },
                        enabled = !scanning,
                        modifier = Modifier.weight(1f),
                    ) {
                        Icon(Icons.Filled.Radar, contentDescription = null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("扫 RustDesk", fontSize = 12.sp)
                    }
                    OutlinedButton(
                        onClick = { startLanScan("tailscale") },
                        enabled = !scanning,
                        modifier = Modifier.weight(1f),
                    ) {
                        Icon(Icons.Filled.Radar, contentDescription = null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("扫全协议", fontSize = 12.sp)
                    }
                }
                Spacer(Modifier.height(10.dp))
                when {
                    scanning -> {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(180.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                CircularProgressIndicator(color = MirageColors.Brand)
                                Spacer(Modifier.height(8.dp))
                                Text("正在扫描局域网…", fontSize = 13.sp, color = MirageColors.TextSecondary)
                            }
                        }
                    }
                    scanError.isNotBlank() -> {
                        Text(scanError, color = MirageColors.Danger, fontSize = 13.sp)
                    }
                    scanResults.isEmpty() -> {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(160.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text("暂未发现局域网主机", color = MirageColors.TextMuted, fontSize = 13.sp)
                        }
                    }
                    else -> {
                        LazyColumn(
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(max = 360.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            items(scanResults) { item ->
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(12.dp))
                                        .background(MirageColors.BgSubtle)
                                        .border(1.dp, MirageColors.Border, RoundedCornerShape(12.dp))
                                        .clickable {
                                            val chosenProto = item.protocol.lowercase().ifBlank { proto }
                                            proto = if (chosenProto in listOf("rustdesk", "rdp", "vnc", "ssh", "moonlight")) {
                                                chosenProto
                                            } else {
                                                "rustdesk"
                                            }
                                            host = item.ip.ifBlank { item.peerId }
                                            name = item.name.ifBlank { host }
                                            remark = item.name
                                            val def = HostProfile.defaultPortFor(proto)
                                            port = if (item.port > 0) item.port.toString() else if (def > 0) def.toString() else ""
                                            modeTab = 0
                                        }
                                        .padding(12.dp),
                                ) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Text(
                                            text = item.name.ifBlank { item.ip },
                                            fontWeight = FontWeight.SemiBold,
                                            fontSize = 14.sp,
                                            color = MirageColors.TextPrimary,
                                        )
                                        Text(
                                            text = if (item.services.isNotEmpty()) {
                                                item.services.joinToString(" · ") { it.uppercase() }
                                            } else {
                                                protoLabel(item.protocol)
                                            },
                                            fontSize = 11.sp,
                                            color = MirageColors.TextSecondary,
                                        )
                                    }
                                    Spacer(Modifier.height(2.dp))
                                    Text(
                                        text = buildString {
                                            append(item.ip)
                                            if (item.peerId.isNotBlank()) append(" · ID ${item.peerId}")
                                            if (item.platform.isNotBlank()) append(" · ${item.platform}")
                                        },
                                        fontSize = 12.sp,
                                        color = MirageColors.TextMuted,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
