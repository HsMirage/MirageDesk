package com.miragedesk.app.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.util.Base64
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.material.icons.filled.Code
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.ContentPaste
import androidx.compose.material.icons.filled.Palette
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.miragedesk.app.bridge.MirageNative
import com.miragedesk.app.data.MirageStore
import com.miragedesk.app.model.SshSnippet
import kotlinx.coroutines.launch
import org.json.JSONObject
import java.nio.charset.StandardCharsets
import java.util.UUID

private const val MAX_TERM_CHARS = 60000
private const val IME_SENTINEL = "\u200B"

private val TERM_THEMES = listOf("ink", "emerald", "amber", "paper")

private data class TermPalette(val bg: Color, val fg: Color, val sub: Color, val bar: Color)

private fun paletteFor(name: String): TermPalette = when (name) {
    "emerald" -> TermPalette(Color(0xFF0A1410), Color(0xFFA7F3D0), Color(0xFF34D399), Color(0xFF102019))
    "amber" -> TermPalette(Color(0xFF14110A), Color(0xFFFDE68A), Color(0xFFF59E0B), Color(0xFF1F190E))
    "paper" -> TermPalette(Color(0xFFF7F7F4), Color(0xFF1A1A18), Color(0xFF6C6C66), Color(0xFFECECE7))
    else -> TermPalette(Color(0xFF0F0F0F), Color(0xFFF4F4F2), Color(0xFFA1A19A), Color(0xFF171716))
}

private val BUILTIN_SNIPPETS = listOf(
    SshSnippet("b1", "系统信息", "uname -a && uptime && free -h", "常用运维"),
    SshSnippet("b2", "磁盘空间", "df -h", "常用运维"),
    SshSnippet("b3", "进程占用", "ps aux --sort=-%mem | head -n 15", "常用运维"),
    SshSnippet("b4", "监听端口", "ss -tulpn", "网络诊断"),
    SshSnippet("b5", "IP 地址", "ip -br a", "网络诊断"),
    SshSnippet("b6", "Docker 容器", "docker ps --format 'table {{.Names}}\\t{{.Status}}\\t{{.Ports}}'", "容器"),
    SshSnippet("b7", "系统日志", "journalctl -n 50 --no-pager", "日志"),
)

private val QUICK_CATS = listOf("常用", "符号", "Vim", "Tmux", "F键")

private val ANSI_ESC_REGEX = Regex("\u001B\\[[0-9;?]*[ -/]*[@-~]|\u001B\\][^\u0007\u001B]*(\u0007|\u001B\\\\)|\u001B[@-Z\\\\-_]")

private fun applyAnsiOutput(existing: String, chunk: String): String {
    val sb = StringBuilder(existing)
    val clearScreen = chunk.contains("\u001B[2J") || chunk.contains("\u001B[3J")
    val cleaned = ANSI_ESC_REGEX.replace(chunk, "")
    if (clearScreen) sb.clear()
    for (ch in cleaned) {
        when (ch) {
            '\r' -> Unit
            '\b' -> if (sb.isNotEmpty() && sb[sb.length - 1] != '\n') sb.deleteCharAt(sb.length - 1)
            '\u0007' -> Unit
            else -> sb.append(ch)
        }
    }
    return if (sb.length > MAX_TERM_CHARS) sb.substring(sb.length - MAX_TERM_CHARS) else sb.toString()
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TerminalScreen(
    uuid: String,
    title: String,
    store: MirageStore,
    onExit: () -> Unit,
) {
    val context = LocalContext.current
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()
    val initSettings = remember { store.loadControlSettings() }
    val scrollState = rememberScrollState()

    var buffer by remember { mutableStateOf("正在连接 SSH: $title …\n") }
    var fingerprint by remember { mutableStateOf("") }
    var cols by remember { mutableIntStateOf(80) }
    var rows by remember { mutableIntStateOf(24) }
    var termSize by remember { mutableStateOf(IntSize.Zero) }
    var fontSizeSp by remember { mutableFloatStateOf(initSettings.sshFontSizeSp) }
    var themeName by remember { mutableStateOf(initSettings.sshTheme) }

    var liveMode by remember { mutableStateOf(true) }
    var liveInput by remember { mutableStateOf(IME_SENTINEL) }
    var lineDraft by remember { mutableStateOf("") }
    var cmdHistory by remember { mutableStateOf(store.loadCmdHistory()) }

    var keyCat by remember { mutableIntStateOf(0) }
    var ctrlMode by remember { mutableIntStateOf(0) } // 0=off, 1=once, 2=locked
    var altMode by remember { mutableIntStateOf(0) }

    var showSnippets by remember { mutableStateOf(false) }
    var customSnippets by remember { mutableStateOf(store.loadCustomSnippets()) }
    var showAddSnippet by remember { mutableStateOf(false) }
    var newSnippetTitle by remember { mutableStateOf("") }
    var newSnippetCmd by remember { mutableStateOf("") }

    val pal = paletteFor(themeName)

    BackHandler { onExit() }

    fun sendRaw(seq: String) {
        val act = JSONObject().put("type", "ssh_input").put("data", seq).toString()
        MirageNative.protoAction(uuid, act)
    }

    fun sendWithMods(seq: String) {
        var out = seq
        if (ctrlMode > 0 && seq.length == 1) {
            val ch = seq[0].lowercaseChar()
            if (ch in 'a'..'z') {
                out = (ch.code - 'a'.code + 1).toChar().toString()
            }
        }
        if (altMode > 0 && !out.startsWith("\u001B")) {
            out = "\u001B$out"
        }
        sendRaw(out)
        if (ctrlMode == 1) ctrlMode = 0
        if (altMode == 1) altMode = 0
    }

    fun sendResize(newCols: Int, newRows: Int) {
        val c = newCols.coerceIn(20, 300)
        val r = newRows.coerceIn(8, 120)
        if (c == cols && r == rows) return
        cols = c
        rows = r
        val act = JSONObject().put("type", "ssh_resize").put("cols", c).put("rows", r).toString()
        MirageNative.protoAction(uuid, act)
    }

    LaunchedEffect(termSize, fontSizeSp) {
        if (termSize.width <= 0 || termSize.height <= 0) return@LaunchedEffect
        val charW = with(density) { (fontSizeSp * 0.62f).sp.toPx() }.coerceAtLeast(1f)
        val lineH = with(density) { (fontSizeSp * 1.28f).sp.toPx() }.coerceAtLeast(1f)
        sendResize((termSize.width / charW).toInt(), (termSize.height / lineH).toInt())
    }

    LaunchedEffect(uuid) {
        MirageNative.events.collect { ev ->
            if (ev.sid.isNotEmpty() && ev.sid != uuid) return@collect
            when (ev.name) {
                "ssh_host_key" -> fingerprint = ev.str("fingerprint")
                "ssh_ready" -> {
                    buffer = ""
                    sendResize(cols, rows)
                }
                "ssh_output" -> {
                    val b64 = ev.str("data")
                    if (b64.isNotEmpty()) {
                        val bytes = runCatching { Base64.decode(b64, Base64.DEFAULT) }.getOrNull()
                        if (bytes != null) {
                            val text = String(bytes, StandardCharsets.UTF_8)
                            buffer = applyAnsiOutput(buffer, text)
                        }
                    }
                }
                "ssh_exit" -> {
                    buffer += "\n[会话结束，退出码: ${ev.int("code")}]\n"
                }
                "msgbox" -> {
                    val txt = ev.str("text")
                    if (txt.isNotBlank()) buffer += "\n[错误] $txt\n"
                }
            }
        }
    }

    LaunchedEffect(buffer) {
        if (scrollState.maxValue - scrollState.value < 220) {
            scrollState.scrollTo(scrollState.maxValue)
        }
    }

    val quickKeys: List<Pair<String, String>> = when (keyCat) {
        1 -> listOf("/", "-", "_", "|", "~", ".", ":", ";", "$", "&", "*", "\\", "=", "+", "\"", "'", "`", "(", ")", "[", "]", "{", "}").map { it to it }
        2 -> listOf("Esc" to "\u001B", ":w↵" to ":w\r", ":q↵" to ":q\r", ":wq↵" to ":wq\r", ":q!↵" to ":q!\r", "i" to "i", "u" to "u", "dd" to "dd", "yy" to "yy", "p" to "p", "gg" to "gg", "G" to "G")
        3 -> listOf("^B" to "\u0002", "^B c" to "\u0002c", "^B n" to "\u0002n", "^B p" to "\u0002p", "^B %" to "\u0002%", "^B \"" to "\u0002\"", "^B d" to "\u0002d", "^B [" to "\u0002[")
        4 -> listOf("F1" to "\u001BOP", "F2" to "\u001BOQ", "F3" to "\u001BOR", "F4" to "\u001BOS", "F5" to "\u001B[15~", "F6" to "\u001B[17~", "F7" to "\u001B[18~", "F8" to "\u001B[19~", "F9" to "\u001B[20~", "F10" to "\u001B[21~", "F11" to "\u001B[23~", "F12" to "\u001B[24~")
        else -> listOf("Esc" to "\u001B", "Tab" to "\t", "^C" to "\u0003", "^D" to "\u0004", "^Z" to "\u001A", "^L" to "\u000C", "↑" to "\u001B[A", "↓" to "\u001B[B", "←" to "\u001B[D", "→" to "\u001B[C", "Home" to "\u001B[H", "End" to "\u001B[F")
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(pal.bg),
    ) {
        // Header bar
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(pal.bar)
                .padding(horizontal = 6.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onExit, modifier = Modifier.size(36.dp)) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "退出", tint = pal.fg, modifier = Modifier.size(18.dp))
            }
            Column(modifier = Modifier.weight(1f)) {
                Text(title, color = pal.fg, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                Text(
                    buildString {
                        append("${cols}×${rows}")
                        if (fingerprint.isNotBlank()) append(" · ${fingerprint.take(18)}…")
                    },
                    color = pal.sub,
                    fontSize = 10.sp,
                    maxLines = 1,
                )
            }
            IconButton(onClick = { showSnippets = true }, modifier = Modifier.size(34.dp)) {
                Icon(Icons.Filled.Code, contentDescription = "命令片段", tint = pal.fg, modifier = Modifier.size(18.dp))
            }
            IconButton(onClick = {
                val next = TERM_THEMES[(TERM_THEMES.indexOf(themeName) + 1) % TERM_THEMES.size]
                themeName = next
                store.saveControlSettings(store.loadControlSettings().copy(sshTheme = next))
            }, modifier = Modifier.size(34.dp)) {
                Icon(Icons.Filled.Palette, contentDescription = "切换主题", tint = pal.fg, modifier = Modifier.size(18.dp))
            }
            IconButton(onClick = {
                val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                cm.setPrimaryClip(ClipData.newPlainText("SSH", buffer))
                Toast.makeText(context, "已复制终端文本", Toast.LENGTH_SHORT).show()
            }, modifier = Modifier.size(34.dp)) {
                Icon(Icons.Filled.ContentCopy, contentDescription = "复制", tint = pal.fg, modifier = Modifier.size(17.dp))
            }
            IconButton(onClick = {
                val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                val txt = cm.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString().orEmpty()
                if (txt.isNotEmpty()) sendRaw(txt)
            }, modifier = Modifier.size(34.dp)) {
                Icon(Icons.Filled.ContentPaste, contentDescription = "粘贴", tint = pal.fg, modifier = Modifier.size(17.dp))
            }
        }

        // Terminal output canvas with pinch font zoom
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .onSizeChanged { termSize = it }
                .pointerInput(Unit) {
                    detectTransformGestures { _, _, zoomChange, _ ->
                        if (zoomChange != 1f) {
                            val next = (fontSizeSp * zoomChange).coerceIn(9f, 24f)
                            fontSizeSp = next
                            store.saveControlSettings(store.loadControlSettings().copy(sshFontSizeSp = next))
                        }
                    }
                },
        ) {
            Text(
                text = buffer,
                color = pal.fg,
                fontFamily = FontFamily.Monospace,
                fontSize = fontSizeSp.sp,
                lineHeight = (fontSizeSp * 1.28f).sp,
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(scrollState)
                    .padding(8.dp),
            )
            if (scrollState.maxValue - scrollState.value > 260) {
                FloatingActionButton(
                    onClick = { scope.launch { scrollState.animateScrollTo(scrollState.maxValue) } },
                    containerColor = pal.bar,
                    contentColor = pal.fg,
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(12.dp)
                        .size(36.dp),
                ) {
                    Icon(Icons.Filled.ArrowDownward, contentDescription = "回到底部", modifier = Modifier.size(18.dp))
                }
            }
        }

        // Quick key categories + keys
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(pal.bar)
                .padding(horizontal = 6.dp, vertical = 4.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                QUICK_CATS.forEachIndexed { idx, label ->
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .background(if (keyCat == idx) pal.fg.copy(alpha = 0.18f) else Color.Transparent)
                            .clickable { keyCat = idx }
                            .padding(horizontal = 8.dp, vertical = 4.dp),
                    ) {
                        Text(label, fontSize = 11.sp, color = if (keyCat == idx) pal.fg else pal.sub, fontWeight = FontWeight.Medium)
                    }
                }
                Spacer(Modifier.weight(1f))
                Text(
                    if (liveMode) "直通" else "行模式",
                    fontSize = 11.sp,
                    color = pal.sub,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .background(pal.fg.copy(alpha = 0.1f))
                        .clickable { liveMode = !liveMode }
                        .padding(horizontal = 8.dp, vertical = 4.dp),
                )
            }

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                TermKeyButton(
                    label = if (ctrlMode == 2) "Ctrl•" else if (ctrlMode == 1) "Ctrl*" else "Ctrl",
                    active = ctrlMode > 0,
                    fg = pal.fg,
                    onClick = { ctrlMode = (ctrlMode + 1) % 3 },
                )
                TermKeyButton(
                    label = if (altMode == 2) "Alt•" else if (altMode == 1) "Alt*" else "Alt",
                    active = altMode > 0,
                    fg = pal.fg,
                    onClick = { altMode = (altMode + 1) % 3 },
                )
                quickKeys.forEach { (label, seq) ->
                    TermKeyButton(label = label, active = false, fg = pal.fg, onClick = { sendWithMods(seq) })
                }
            }

            // Dual live / line input bar
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(8.dp))
                    .background(pal.bg)
                    .border(1.dp, pal.fg.copy(alpha = 0.14f), RoundedCornerShape(8.dp))
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (liveMode) {
                    BasicTextField(
                        value = liveInput,
                        onValueChange = { next ->
                            if (next.length < liveInput.length) {
                                sendRaw("\u007F")
                            } else if (next.length > liveInput.length) {
                                val added = next.removePrefix(IME_SENTINEL).replace(IME_SENTINEL, "")
                                if (added.isNotEmpty()) {
                                    sendWithMods(added.replace("\n", "\r"))
                                }
                            }
                            liveInput = IME_SENTINEL
                        },
                        singleLine = true,
                        textStyle = TextStyle(color = pal.fg, fontFamily = FontFamily.Monospace, fontSize = 13.sp),
                        cursorBrush = SolidColor(pal.fg),
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        "↵",
                        color = pal.fg,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .background(pal.fg.copy(alpha = 0.15f))
                            .clickable { sendRaw("\r") }
                            .padding(horizontal = 12.dp, vertical = 2.dp),
                    )
                } else {
                    BasicTextField(
                        value = lineDraft,
                        onValueChange = { lineDraft = it },
                        singleLine = true,
                        textStyle = TextStyle(color = pal.fg, fontFamily = FontFamily.Monospace, fontSize = 13.sp),
                        cursorBrush = SolidColor(pal.fg),
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        "发送",
                        color = pal.fg,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium,
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .background(pal.fg.copy(alpha = 0.15f))
                            .clickable {
                                val cmd = lineDraft
                                if (cmd.isNotBlank()) {
                                    store.pushCmdHistory(cmd)
                                    cmdHistory = store.loadCmdHistory()
                                }
                                sendRaw("$cmd\r")
                                lineDraft = ""
                            }
                            .padding(horizontal = 10.dp, vertical = 3.dp),
                    )
                }
            }
        }
    }

    if (showSnippets) {
        ModalBottomSheet(onDismissRequest = { showSnippets = false }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp)
                    .padding(bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("运维命令片段", fontSize = 17.sp, fontWeight = FontWeight.Bold)
                    TextButton(onClick = { showAddSnippet = true }) { Text("+ 新增") }
                }
                LazyColumn(
                    modifier = Modifier.heightIn(max = 380.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    items(customSnippets + BUILTIN_SNIPPETS, key = { it.id }) { sn ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .background(Color(0xFFF2F2EF))
                                .padding(10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(sn.title, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                                Text(sn.cmd, fontSize = 11.sp, fontFamily = FontFamily.Monospace, color = Color(0xFF5C5C57), maxLines = 1)
                            }
                            TextButton(onClick = {
                                if (!liveMode) lineDraft = sn.cmd else sendRaw(sn.cmd)
                                showSnippets = false
                            }) { Text("填入", fontSize = 12.sp) }
                            TextButton(onClick = {
                                sendRaw("${sn.cmd}\r")
                                showSnippets = false
                            }) { Text("执行", fontSize = 12.sp) }
                        }
                    }
                    if (cmdHistory.isNotEmpty()) {
                        item {
                            Spacer(Modifier.height(6.dp))
                            Text("最近命令历史", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = Color(0xFF8E8E87))
                        }
                        items(cmdHistory.take(10)) { cmd ->
                            Text(
                                cmd,
                                fontSize = 12.sp,
                                fontFamily = FontFamily.Monospace,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable {
                                        sendRaw("$cmd\r")
                                        showSnippets = false
                                    }
                                    .padding(vertical = 6.dp),
                            )
                        }
                    }
                }
            }
        }
    }

    if (showAddSnippet) {
        AlertDialog(
            onDismissRequest = { showAddSnippet = false },
            title = { Text("新增命令片段") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(value = newSnippetTitle, onValueChange = { newSnippetTitle = it }, label = { Text("名称") }, singleLine = true)
                    OutlinedTextField(value = newSnippetCmd, onValueChange = { newSnippetCmd = it }, label = { Text("命令内容") })
                }
            },
            confirmButton = {
                Button(onClick = {
                    if (newSnippetTitle.isNotBlank() && newSnippetCmd.isNotBlank()) {
                        val next = listOf(SshSnippet(UUID.randomUUID().toString(), newSnippetTitle.trim(), newSnippetCmd.trim())) + customSnippets
                        customSnippets = next
                        store.saveCustomSnippets(next)
                        newSnippetTitle = ""
                        newSnippetCmd = ""
                        showAddSnippet = false
                    }
                }) { Text("保存") }
            },
            dismissButton = {
                TextButton(onClick = { showAddSnippet = false }) { Text("取消") }
            },
        )
    }
}

@Composable
private fun TermKeyButton(
    label: String,
    active: Boolean,
    fg: Color,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(6.dp))
            .background(if (active) fg.copy(alpha = 0.28f) else fg.copy(alpha = 0.10f))
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 7.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(label, fontSize = 12.sp, color = fg, fontWeight = if (active) FontWeight.Bold else FontWeight.Normal)
    }
}
