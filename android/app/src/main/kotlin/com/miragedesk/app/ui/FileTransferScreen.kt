package com.miragedesk.app.ui

import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Upload
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.miragedesk.app.bridge.MirageNative
import com.miragedesk.app.model.FileEntry
import com.miragedesk.app.model.TransferJob
import com.miragedesk.app.ui.theme.MirageColors
import org.json.JSONObject
import java.io.File

private fun formatSize(bytes: Long): String = when {
    bytes >= 1024L * 1024 * 1024 -> String.format("%.1f GB", bytes / (1024.0 * 1024 * 1024))
    bytes >= 1024L * 1024 -> String.format("%.1f MB", bytes / (1024.0 * 1024))
    bytes >= 1024L -> String.format("%.1f KB", bytes / 1024.0)
    else -> "$bytes B"
}

private fun joinFsPath(dir: String, name: String): String {
    val sep = if (dir.contains('\\')) '\\' else '/'
    return if (dir.endsWith(sep)) "$dir$name" else "$dir$sep$name"
}

private fun parentFsPath(path: String): String {
    val idx = maxOf(path.lastIndexOf('/'), path.lastIndexOf('\\'))
    return if (idx <= 0) "/" else path.substring(0, idx)
}

@Composable
fun FileTransferScreen(
    uuid: String,
    peerId: String,
    onExit: () -> Unit,
) {
    val context = LocalContext.current
    val localRoot = remember {
        context.getExternalFilesDir(null)?.absolutePath ?: context.filesDir.absolutePath
    }

    var paneTab by remember { mutableIntStateOf(0) } // 0 = 远端, 1 = 本地
    var remoteDir by remember { mutableStateOf("") }
    var remoteEntries by remember { mutableStateOf<List<FileEntry>>(emptyList()) }
    var localDir by remember { mutableStateOf(localRoot) }
    var localEntries by remember { mutableStateOf<List<FileEntry>>(emptyList()) }
    var jobs by remember { mutableStateOf<List<TransferJob>>(emptyList()) }
    var nextActId by remember { mutableIntStateOf(1) }

    var showPwd by remember { mutableStateOf(false) }
    var pwdInput by remember { mutableStateOf("") }
    var rememberPwd by remember { mutableStateOf(false) }
    var show2fa by remember { mutableStateOf(false) }
    var twofaInput by remember { mutableStateOf("") }
    var trustDev by remember { mutableStateOf(false) }

    var overrideInfo by remember { mutableStateOf<Triple<Int, Int, Boolean>?>(null) }
    var overrideText by remember { mutableStateOf("") }

    BackHandler { onExit() }

    fun refreshLocal(dir: String) {
        val f = File(dir)
        val children = f.listFiles()?.map {
            FileEntry(name = it.name, path = it.absolutePath, isDir = it.isDirectory, size = if (it.isFile) it.length() else 0L)
        }?.sortedWith(compareByDescending<FileEntry> { it.isDir }.thenBy { it.name.lowercase() }) ?: emptyList()
        localDir = f.absolutePath
        localEntries = children
    }

    fun refreshRemote(dir: String) {
        MirageNative.readDir(uuid, dir, includeHidden = false, isRemote = true)
    }

    LaunchedEffect(uuid) {
        refreshLocal(localRoot)
        MirageNative.sessionStart(uuid)
    }

    LaunchedEffect(uuid) {
        MirageNative.events.collect { ev ->
            if (ev.sid.isNotEmpty() && ev.sid != uuid) return@collect
            when (ev.name) {
                "connection_ready" -> refreshRemote(remoteDir)
                "file_dir" -> {
                    val isLocal = ev.bool("is_local")
                    val rawJson = ev.str("value")
                    if (!isLocal && rawJson.isNotBlank()) {
                        runCatching {
                            val obj = JSONObject(rawJson)
                            val path = obj.optString("path", "")
                            val arr = obj.optJSONArray("entries")
                            val list = mutableListOf<FileEntry>()
                            if (arr != null) {
                                for (i in 0 until arr.length()) {
                                    val e = arr.optJSONObject(i) ?: continue
                                    val name = e.optString("name", "")
                                    val isDir = e.optInt("type", 1) == 2 || e.optInt("type", 1) == 3
                                    list.add(
                                        FileEntry(
                                            name = name,
                                            path = joinFsPath(path.ifBlank { "/" }, name),
                                            isDir = isDir,
                                            size = e.optLong("size", 0L),
                                        ),
                                    )
                                }
                            }
                            if (path.isNotBlank()) remoteDir = path
                            remoteEntries = list.sortedWith(compareByDescending<FileEntry> { it.isDir }.thenBy { it.name.lowercase() })
                        }
                    }
                }
                "job_progress" -> {
                    val id = ev.int("id")
                    val finished = ev.double("finished_size").toLong()
                    val speed = ev.double("speed")
                    val fileNum = ev.int("file_num")
                    jobs = jobs.map { if (it.id == id) it.copy(finished = finished, speed = speed, fileNum = fileNum) else it }
                }
                "job_done" -> {
                    val id = ev.int("id")
                    jobs = jobs.map { if (it.id == id) it.copy(done = true) else it }
                    refreshLocal(localDir)
                    refreshRemote(remoteDir)
                }
                "job_error" -> {
                    val id = ev.int("id")
                    val err = ev.str("err")
                    jobs = jobs.map { if (it.id == id) it.copy(err = err, done = true) else it }
                }
                "override_file_confirm" -> {
                    overrideInfo = Triple(ev.int("id"), ev.int("file_num"), ev.bool("is_upload"))
                    overrideText = ev.str("read_path", ev.str("to"))
                }
                "msgbox" -> {
                    val t = ev.str("type")
                    when {
                        t.contains("password") -> showPwd = true
                        t.contains("2fa") -> show2fa = true
                        ev.str("text").isNotBlank() -> Toast.makeText(context, ev.str("text"), Toast.LENGTH_SHORT).show()
                    }
                }
                "cancel_msgbox" -> {
                    showPwd = false
                    show2fa = false
                }
            }
        }
    }

    Scaffold(
        containerColor = MirageColors.BgCanvas,
        topBar = {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(MirageColors.BgCard)
                    .padding(horizontal = 6.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = onExit) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回")
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text("文件传输 · $peerId", fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                    Text(
                        if (paneTab == 0) remoteDir.ifBlank { "/" } else localDir,
                        fontSize = 11.sp,
                        color = MirageColors.TextMuted,
                        maxLines = 1,
                    )
                }
                IconButton(onClick = {
                    if (paneTab == 0) refreshRemote(parentFsPath(remoteDir)) else refreshLocal(parentFsPath(localDir))
                }) {
                    Icon(Icons.Filled.ArrowUpward, contentDescription = "上级目录")
                }
                IconButton(onClick = {
                    if (paneTab == 0) refreshRemote(remoteDir) else refreshLocal(localDir)
                }) {
                    Icon(Icons.Filled.Refresh, contentDescription = "刷新")
                }
            }
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding),
        ) {
            TabRow(selectedTabIndex = paneTab, containerColor = MirageColors.BgCard) {
                Tab(selected = paneTab == 0, onClick = { paneTab = 0 }, text = { Text("远端文件") })
                Tab(selected = paneTab == 1, onClick = { paneTab = 1 }, text = { Text("本地文件") })
            }

            val entries = if (paneTab == 0) remoteEntries else localEntries
            LazyColumn(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                items(entries, key = { it.path }) { entry ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(10.dp))
                            .background(MirageColors.BgCard)
                            .border(1.dp, MirageColors.Border, RoundedCornerShape(10.dp))
                            .clickable {
                                if (entry.isDir) {
                                    if (paneTab == 0) refreshRemote(entry.path) else refreshLocal(entry.path)
                                }
                            }
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(
                            imageVector = if (entry.isDir) Icons.Filled.Folder else Icons.Filled.Description,
                            contentDescription = null,
                            tint = if (entry.isDir) MirageColors.Warning else MirageColors.TextSecondary,
                            modifier = Modifier.size(20.dp),
                        )
                        Spacer(Modifier.width(10.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text(entry.name, fontSize = 13.sp, fontWeight = FontWeight.Medium, maxLines = 1)
                            if (!entry.isDir) {
                                Text(formatSize(entry.size), fontSize = 11.sp, color = MirageColors.TextMuted)
                            }
                        }
                        if (paneTab == 0) {
                            IconButton(
                                onClick = {
                                    val id = nextActId++
                                    val to = joinFsPath(localDir, entry.name)
                                    MirageNative.sendFiles(uuid, id, entry.path, to, 0, false, true)
                                    jobs = listOf(TransferJob(id, entry.name, entry.size, isUpload = false)) + jobs
                                },
                                modifier = Modifier.size(34.dp),
                            ) {
                                Icon(Icons.Filled.Download, contentDescription = "下载", modifier = Modifier.size(18.dp))
                            }
                            IconButton(
                                onClick = {
                                    MirageNative.removeFile(uuid, nextActId++, entry.path, 0, true)
                                    refreshRemote(remoteDir)
                                },
                                modifier = Modifier.size(34.dp),
                            ) {
                                Icon(Icons.Filled.Delete, contentDescription = "删除", modifier = Modifier.size(18.dp), tint = MirageColors.TextMuted)
                            }
                        } else {
                            IconButton(
                                onClick = {
                                    val id = nextActId++
                                    val to = joinFsPath(remoteDir.ifBlank { "/" }, entry.name)
                                    MirageNative.sendFiles(uuid, id, entry.path, to, 0, false, false)
                                    jobs = listOf(TransferJob(id, entry.name, entry.size, isUpload = true)) + jobs
                                },
                                modifier = Modifier.size(34.dp),
                            ) {
                                Icon(Icons.Filled.Upload, contentDescription = "上传", modifier = Modifier.size(18.dp))
                            }
                        }
                    }
                }
            }

            if (jobs.isNotEmpty()) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(max = 180.dp)
                        .background(MirageColors.BgCard)
                        .border(1.dp, MirageColors.Border)
                        .padding(10.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text("传输队列", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = MirageColors.TextSecondary)
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        items(jobs, key = { it.id }) { j ->
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(MirageColors.BgSubtle)
                                    .padding(8.dp),
                            ) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Text(
                                        "${if (j.isUpload) "↑" else "↓"} ${j.name}",
                                        fontSize = 12.sp,
                                        modifier = Modifier.weight(1f),
                                        maxLines = 1,
                                    )
                                    if (!j.done) {
                                        Icon(
                                            Icons.Filled.Close,
                                            contentDescription = "取消",
                                            modifier = Modifier
                                                .size(16.dp)
                                                .clickable { MirageNative.cancelJob(uuid, j.id) },
                                        )
                                    }
                                }
                                when {
                                    j.err.isNotBlank() -> Text(j.err, fontSize = 10.sp, color = MirageColors.Danger)
                                    j.done -> Text("已完成", fontSize = 10.sp, color = MirageColors.Success)
                                    j.total > 0 -> {
                                        Spacer(Modifier.height(4.dp))
                                        LinearProgressIndicator(
                                            progress = { (j.finished.toFloat() / j.total.toFloat()).coerceIn(0f, 1f) },
                                            modifier = Modifier.fillMaxWidth(),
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

    overrideInfo?.let { (actId, fileNum, isUpload) ->
        AlertDialog(
            onDismissRequest = { overrideInfo = null },
            title = { Text("文件已存在") },
            text = { Text("是否覆盖：$overrideText？") },
            confirmButton = {
                Button(onClick = {
                    MirageNative.setConfirmOverrideFile(uuid, actId, fileNum, needOverride = true, remember = false, isUpload = isUpload)
                    overrideInfo = null
                }) { Text("覆盖") }
            },
            dismissButton = {
                TextButton(onClick = {
                    MirageNative.setConfirmOverrideFile(uuid, actId, fileNum, needOverride = false, remember = false, isUpload = isUpload)
                    overrideInfo = null
                }) { Text("跳过") }
            },
        )
    }

    if (showPwd) {
        AlertDialog(
            onDismissRequest = { showPwd = false },
            title = { Text("需要访问密码") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(value = pwdInput, onValueChange = { pwdInput = it }, label = { Text("密码") }, visualTransformation = PasswordVisualTransformation(), singleLine = true)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(checked = rememberPwd, onCheckedChange = { rememberPwd = it })
                        Text("记住密码", fontSize = 13.sp)
                    }
                }
            },
            confirmButton = {
                Button(onClick = {
                    MirageNative.sessionLogin(uuid, pwdInput, rememberPwd)
                    showPwd = false
                }) { Text("登录") }
            },
            dismissButton = { TextButton(onClick = { onExit() }) { Text("取消") } },
        )
    }

    if (show2fa) {
        AlertDialog(
            onDismissRequest = { show2fa = false },
            title = { Text("双重验证 (2FA)") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(value = twofaInput, onValueChange = { twofaInput = it }, label = { Text("验证码") }, singleLine = true)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(checked = trustDev, onCheckedChange = { trustDev = it })
                        Text("信任此设备", fontSize = 13.sp)
                    }
                }
            },
            confirmButton = {
                Button(onClick = {
                    MirageNative.sessionSend2fa(uuid, twofaInput.trim(), trustDev)
                    show2fa = false
                }) { Text("验证") }
            },
            dismissButton = { TextButton(onClick = { onExit() }) { Text("取消") } },
        )
    }
}
