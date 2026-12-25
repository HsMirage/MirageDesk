package com.miragedesk.app.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Color as AndroidColor
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ContentPaste
import androidx.compose.material.icons.filled.Keyboard
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.LockOpen
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import com.miragedesk.app.bridge.MirageNative
import com.miragedesk.app.data.MirageStore
import com.miragedesk.app.ui.theme.MirageColors
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.roundToInt

private const val IME_SENTINEL = "\u200B"
private const val MIN_ZOOM = 0.75f
private const val MAX_ZOOM = 10f
private const val TAP_SLOP = 16f
private const val DOUBLE_TAP_MS = 360L
private const val POINTER_SPEED = 1.4f

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RemoteScreen(
    uuid: String,
    title: String,
    protocol: String,
    peerId: String,
    store: MirageStore,
    onExit: () -> Unit,
) {
    val context = LocalContext.current
    val initialSettings = remember { store.loadControlSettings() }
    val videoSize by MirageNative.videoSize.collectAsState()

    var connected by remember { mutableStateOf(false) }
    var statusText by remember { mutableStateOf("正在连接 $title…") }
    var errorText by remember { mutableStateOf("") }
    var preset by remember { mutableStateOf(initialSettings.preset) } // office | trackpad | watch
    var lockView by remember { mutableStateOf(false) }

    var containerSize by remember { mutableStateOf(IntSize.Zero) }
    var zoom by remember { mutableFloatStateOf(1f) }
    var panX by remember { mutableFloatStateOf(0f) }
    var panY by remember { mutableFloatStateOf(0f) }
    var fillMode by remember { mutableStateOf(false) }

    var remoteCursorX by remember { mutableFloatStateOf(0.5f) }
    var remoteCursorY by remember { mutableFloatStateOf(0.5f) }
    var lastTapTime by remember { mutableStateOf(0L) }
    var lastTapRemoteX by remember { mutableIntStateOf(0) }
    var lastTapRemoteY by remember { mutableIntStateOf(0) }

    var showImeBar by remember { mutableStateOf(false) }
    var imeText by remember { mutableStateOf(IME_SENTINEL) }
    var showShortcutBar by remember { mutableStateOf(false) }
    var showSettingsSheet by remember { mutableStateOf(false) }
    var showControls by remember { mutableStateOf(true) }

    // Sticky modifiers
    var ctrlSticky by remember { mutableStateOf(false) }
    var altSticky by remember { mutableStateOf(false) }
    var shiftSticky by remember { mutableStateOf(false) }
    var cmdSticky by remember { mutableStateOf(false) }

    // Display/quality options
    var qualityMode by remember { mutableStateOf("balanced") }
    var codecPref by remember {
        mutableStateOf(
            if (protocol == "rustdesk") MirageNative.sessionGetOption(uuid, "codec-preference").ifBlank { "auto" } else "auto",
        )
    }
    var customFps by remember { mutableIntStateOf(initialSettings.customFps) }
    var vncDepth by remember { mutableIntStateOf(initialSettings.vncColorDepth) }
    var vncCompress by remember { mutableStateOf(initialSettings.vncCompress) }
    var vncMaxFps by remember { mutableIntStateOf(initialSettings.vncMaxFps) }
    var vncViewOnly by remember { mutableStateOf(initialSettings.vncViewOnly) }
    var displaysCount by remember { mutableIntStateOf(1) }

    // Password / 2FA dialogs
    var showPasswordDialog by remember { mutableStateOf(false) }
    var show2faDialog by remember { mutableStateOf(false) }
    var dialogText by remember { mutableStateOf("") }
    var pwdInput by remember { mutableStateOf("") }
    var rememberPwd by remember { mutableStateOf(false) }
    var twofaInput by remember { mutableStateOf("") }
    var trustDevice by remember { mutableStateOf(false) }

    BackHandler { onExit() }

    val vidW = videoSize.first.coerceAtLeast(1)
    val vidH = videoSize.second.coerceAtLeast(1)

    fun screenToRemote(sx: Float, sy: Float): Pair<Int, Int> {
        val cw = containerSize.width.toFloat().coerceAtLeast(1f)
        val ch = containerSize.height.toFloat().coerceAtLeast(1f)
        // Undo centered scale+pan graphicsLayer transform
        val lx = (sx - cw / 2f - panX) / zoom + cw / 2f
        val ly = (sy - ch / 2f - panY) / zoom + ch / 2f

        val scaleFit = if (fillMode) {
            maxOf(cw / vidW, ch / vidH)
        } else {
            minOf(cw / vidW, ch / vidH)
        }
        val drawW = vidW * scaleFit
        val drawH = vidH * scaleFit
        val offX = (cw - drawW) / 2f
        val offY = (ch - drawH) / 2f
        val rx = (((lx - offX) / drawW) * vidW).roundToInt().coerceIn(0, vidW - 1)
        val ry = (((ly - offY) / drawH) * vidH).roundToInt().coerceIn(0, vidH - 1)
        return rx to ry
    }

    fun sendMouseEvent(mask: Int, rx: Int, ry: Int) {
        if (preset == "watch") return
        MirageNative.sendMouse(uuid, mask, rx, ry, altSticky, ctrlSticky, shiftSticky, cmdSticky)
    }

    fun sendKeyTap(name: String) {
        MirageNative.inputKey(uuid, name, down = true, press = true, alt = altSticky, ctrl = ctrlSticky, shift = shiftSticky, command = cmdSticky)
        ctrlSticky = false
        altSticky = false
        shiftSticky = false
        cmdSticky = false
    }

    LaunchedEffect(uuid) {
        if (protocol == "rustdesk") {
            MirageNative.sessionStart(uuid)
        }
    }

    LaunchedEffect(uuid) {
        MirageNative.events.collect { ev ->
            if (ev.sid.isNotEmpty() && ev.sid != uuid) return@collect
            when (ev.name) {
                "connection_ready", "peer_info" -> {
                    connected = true
                    statusText = ""
                    if (ev.name == "peer_info") {
                        runCatching {
                            val arr = JSONArray(ev.str("displays", "[]"))
                            if (arr.length() > 0) {
                                displaysCount = arr.length()
                                if (MirageNative.videoSize.value.first == 0 || MirageNative.videoSize.value.second == 0) {
                                    val d0 = arr.optJSONObject(0)
                                    val dw = d0?.optInt("width", 0) ?: 0
                                    val dh = d0?.optInt("height", 0) ?: 0
                                    if (dw > 0 && dh > 0) {
                                        MirageNative.onVideoSizeChanged(dw, dh)
                                    }
                                }
                            }
                        }
                    }
                }
                "video_size" -> {
                    val w = ev.int("width")
                    val h = ev.int("height")
                    if (w > 0 && h > 0) {
                        MirageNative.onVideoSizeChanged(w, h)
                    }
                }
                "connection_closed" -> {
                    if (errorText.isEmpty()) {
                        statusText = "连接已断开"
                    }
                }
                "msgbox" -> {
                    val type = ev.str("type")
                    val text = ev.str("text")
                    when {
                        type.contains("password") || type == "input-password" -> {
                            dialogText = text
                            showPasswordDialog = true
                        }
                        type.contains("2fa") -> {
                            dialogText = text
                            show2faDialog = true
                        }
                        type == "error" || type == "custom-nocancel-hasclose" -> {
                            errorText = text.ifBlank { "连接失败" }
                            statusText = errorText
                        }
                        text.isNotBlank() -> {
                            Toast.makeText(context, text, Toast.LENGTH_SHORT).show()
                        }
                    }
                }
                "cancel_msgbox" -> {
                    showPasswordDialog = false
                    show2faDialog = false
                }
            }
        }
    }

    LaunchedEffect(Unit) {
        MirageNative.clipboard.collect { text ->
            if (text.isNotBlank()) {
                val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                cm.setPrimaryClip(ClipData.newPlainText("MirageDesk", text))
            }
        }
    }

    DisposableEffect(uuid) {
        onDispose {
            MirageNative.deinitVideo(uuid)
            MirageNative.clearSurface()
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(MirageColors.DarkBg)
            .onSizeChanged { containerSize = it },
    ) {
        // Video surface with pinch zoom & focal-point locked pan
        Box(
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer {
                    scaleX = zoom
                    scaleY = zoom
                    translationX = panX
                    translationY = panY
                },
        ) {
            AndroidView(
                modifier = Modifier.fillMaxSize(),
                factory = { ctx ->
                    SurfaceView(ctx).apply {
                        setBackgroundColor(AndroidColor.BLACK)
                        holder.addCallback(object : SurfaceHolder.Callback {
                            override fun surfaceCreated(holder: SurfaceHolder) {
                                // Wait for surfaceChanged so the decoder receives the real size once.
                            }

                            override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
                                MirageNative.setSurface(holder.surface)
                                MirageNative.initVideo(uuid, 0, width.coerceAtLeast(1), height.coerceAtLeast(1))
                            }

                            override fun surfaceDestroyed(holder: SurfaceHolder) {
                                MirageNative.deinitVideo(uuid)
                                MirageNative.clearSurface()
                            }
                        })
                    }
                },
            )
        }

        // Unified multi-touch gesture layer
        Box(
            modifier = Modifier
                .fillMaxSize()
                .pointerInput(preset, lockView, fillMode, vidW, vidH, containerSize) {
                    awaitEachGesture {
                        val firstDown = awaitFirstDown(requireUnconsumed = false)
                        val downPos = firstDown.position
                        val downTime = System.currentTimeMillis()
                        var maxMove = 0f
                        var hadMultiTouch = false
                        var prevCentroidX = downPos.x
                        var prevCentroidY = downPos.y
                        var prevSpan = 0f
                        var prevSinglePos = downPos
                        var wheelAccum = 0f

                        while (true) {
                            val event = awaitPointerEvent()
                            val pressed = event.changes.filter { it.pressed }
                            if (pressed.isEmpty()) break

                            if (pressed.size >= 2) {
                                hadMultiTouch = true
                                val p0 = pressed[0].position
                                val p1 = pressed[1].position
                                val cx = (p0.x + p1.x) / 2f
                                val cy = (p0.y + p1.y) / 2f
                                val span = hypot(p1.x - p0.x, p1.y - p0.y)

                                if (prevSpan > 0f && !lockView) {
                                    val dx = cx - prevCentroidX
                                    val dy = cy - prevCentroidY
                                    val spanRatio = span / prevSpan
                                    // Vertical two-finger pan without big pinch sends wheel scroll when not zoomed
                                    if (abs(spanRatio - 1f) < 0.04f && zoom <= 1.05f && abs(dy) > 2f) {
                                        wheelAccum += dy
                                        if (abs(wheelAccum) >= 24f) {
                                            val steps = (wheelAccum / 24f).toInt()
                                            wheelAccum -= steps * 24f
                                            sendMouseEvent(MirageNative.MOUSE_TYPE_WHEEL, 0, steps)
                                        }
                                    } else {
                                        val nextZoom = (zoom * spanRatio).coerceIn(MIN_ZOOM, MAX_ZOOM)
                                        val actualRatio = nextZoom / zoom
                                        val cw = containerSize.width.toFloat().coerceAtLeast(1f)
                                        val ch = containerSize.height.toFloat().coerceAtLeast(1f)
                                        val fx = cx - cw / 2f
                                        val fy = cy - ch / 2f
                                        panX = (panX - fx) * actualRatio + fx + dx
                                        panY = (panY - fy) * actualRatio + fy + dy
                                        zoom = nextZoom
                                    }
                                }
                                prevCentroidX = cx
                                prevCentroidY = cy
                                prevSpan = span
                                pressed.forEach { it.consume() }
                            } else {
                                val cur = pressed[0].position
                                val dTotal = hypot(cur.x - downPos.x, cur.y - downPos.y)
                                if (dTotal > maxMove) maxMove = dTotal

                                val dx = cur.x - prevSinglePos.x
                                val dy = cur.y - prevSinglePos.y
                                prevSinglePos = cur

                                if (!hadMultiTouch && maxMove > TAP_SLOP) {
                                    if (preset == "trackpad") {
                                        val cw = containerSize.width.toFloat().coerceAtLeast(1f)
                                        val ch = containerSize.height.toFloat().coerceAtLeast(1f)
                                        remoteCursorX = (remoteCursorX + (dx * POINTER_SPEED) / cw).coerceIn(0f, 1f)
                                        remoteCursorY = (remoteCursorY + (dy * POINTER_SPEED) / ch).coerceIn(0f, 1f)
                                        val rx = (remoteCursorX * vidW).roundToInt().coerceIn(0, vidW - 1)
                                        val ry = (remoteCursorY * vidH).roundToInt().coerceIn(0, vidH - 1)
                                        sendMouseEvent(MirageNative.MOUSE_TYPE_MOVE, rx, ry)
                                    } else if (!lockView && (zoom > 1.02f || abs(panX) > 2f || abs(panY) > 2f)) {
                                        panX += dx
                                        panY += dy
                                    } else if (preset == "office") {
                                        val (rx, ry) = screenToRemote(cur.x, cur.y)
                                        sendMouseEvent(MirageNative.MOUSE_TYPE_MOVE, rx, ry)
                                    }
                                }
                                pressed.forEach { it.consume() }
                            }
                        }

                        // Elastic snap back when pinched below 1.0x
                        if (zoom < 1f) {
                            zoom = 1f
                            panX = 0f
                            panY = 0f
                        }

                        val elapsed = System.currentTimeMillis() - downTime
                        if (!hadMultiTouch && maxMove <= TAP_SLOP) {
                            val (rxRaw, ryRaw) = if (preset == "trackpad") {
                                (remoteCursorX * vidW).roundToInt().coerceIn(0, vidW - 1) to
                                    (remoteCursorY * vidH).roundToInt().coerceIn(0, vidH - 1)
                            } else {
                                screenToRemote(downPos.x, downPos.y)
                            }
                            if (elapsed >= 450L) {
                                // Long press -> right click
                                val maskDown = (MirageNative.MOUSE_BUTTON_RIGHT shl 3) or MirageNative.MOUSE_TYPE_DOWN
                                val maskUp = (MirageNative.MOUSE_BUTTON_RIGHT shl 3) or MirageNative.MOUSE_TYPE_UP
                                sendMouseEvent(maskDown, rxRaw, ryRaw)
                                sendMouseEvent(maskUp, rxRaw, ryRaw)
                            } else {
                                val now = System.currentTimeMillis()
                                val snap = now - lastTapTime <= DOUBLE_TAP_MS &&
                                    hypot((rxRaw - lastTapRemoteX).toFloat(), (ryRaw - lastTapRemoteY).toFloat()) <= 30f
                                val rx = if (snap) lastTapRemoteX else rxRaw
                                val ry = if (snap) lastTapRemoteY else ryRaw
                                lastTapTime = now
                                lastTapRemoteX = rx
                                lastTapRemoteY = ry

                                sendMouseEvent(MirageNative.MOUSE_TYPE_MOVE, rx, ry)
                                val maskDown = (MirageNative.MOUSE_BUTTON_LEFT shl 3) or MirageNative.MOUSE_TYPE_DOWN
                                val maskUp = (MirageNative.MOUSE_BUTTON_LEFT shl 3) or MirageNative.MOUSE_TYPE_UP
                                sendMouseEvent(maskDown, rx, ry)
                                sendMouseEvent(maskUp, rx, ry)
                            }
                        } else if (hadMultiTouch && maxMove <= TAP_SLOP && elapsed < 350L) {
                            // Two-finger tap -> right click at centroid
                            val (rx, ry) = screenToRemote(prevCentroidX, prevCentroidY)
                            val maskDown = (MirageNative.MOUSE_BUTTON_RIGHT shl 3) or MirageNative.MOUSE_TYPE_DOWN
                            val maskUp = (MirageNative.MOUSE_BUTTON_RIGHT shl 3) or MirageNative.MOUSE_TYPE_UP
                            sendMouseEvent(maskDown, rx, ry)
                            sendMouseEvent(maskUp, rx, ry)
                        }
                    }
                },
        )

        // Connecting overlay
        if (!connected && statusText.isNotBlank()) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color(0xB30F0F0F)),
                contentAlignment = Alignment.Center,
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (errorText.isEmpty()) {
                        CircularProgressIndicator(color = MirageColors.DarkText)
                    }
                    Text(statusText, color = MirageColors.DarkText, fontSize = 14.sp)
                    if (errorText.isNotEmpty()) {
                        OutlinedButton(onClick = onExit) {
                            Text("返回", color = MirageColors.DarkText)
                        }
                    }
                }
            }
        }

        // Floating zoom capsule
        if (zoom != 1f || abs(panX) > 4f || abs(panY) > 4f) {
            Row(
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = 12.dp)
                    .clip(RoundedCornerShape(20.dp))
                    .background(MirageColors.DarkPill)
                    .border(1.dp, MirageColors.DarkBorder, RoundedCornerShape(20.dp))
                    .padding(horizontal = 10.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text("${(zoom * 100).roundToInt()}%", color = MirageColors.DarkText, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                Text(
                    if (fillMode) "适应" else "铺满",
                    color = MirageColors.DarkSubtext,
                    fontSize = 12.sp,
                    modifier = Modifier.clickable { fillMode = !fillMode },
                )
                Text(
                    "复位",
                    color = MirageColors.DarkSubtext,
                    fontSize = 12.sp,
                    modifier = Modifier.clickable {
                        zoom = 1f
                        panX = 0f
                        panY = 0f
                    },
                )
                Icon(
                    imageVector = if (lockView) Icons.Filled.Lock else Icons.Filled.LockOpen,
                    contentDescription = "锁定视角",
                    tint = if (lockView) MirageColors.Warning else MirageColors.DarkSubtext,
                    modifier = Modifier
                        .size(16.dp)
                        .clickable { lockView = !lockView },
                )
            }
        }

        // Floating top-right toolbar
        if (showControls) {
            Row(
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(10.dp)
                    .clip(RoundedCornerShape(20.dp))
                    .background(MirageColors.DarkPill)
                    .border(1.dp, MirageColors.DarkBorder, RoundedCornerShape(20.dp)),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = onExit, modifier = Modifier.size(38.dp)) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回", tint = MirageColors.DarkText, modifier = Modifier.size(18.dp))
                }
                IconButton(onClick = {
                    showImeBar = !showImeBar
                    showShortcutBar = false
                }, modifier = Modifier.size(38.dp)) {
                    Icon(Icons.Filled.Keyboard, contentDescription = "键盘", tint = if (showImeBar) MirageColors.Warning else MirageColors.DarkText, modifier = Modifier.size(18.dp))
                }
                IconButton(onClick = {
                    val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    val text = cm.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString().orEmpty()
                    if (text.isNotEmpty()) {
                        MirageNative.sendClipboard(uuid, text)
                        Toast.makeText(context, "已发送剪贴板", Toast.LENGTH_SHORT).show()
                    } else {
                        Toast.makeText(context, "系统剪贴板为空", Toast.LENGTH_SHORT).show()
                    }
                }, modifier = Modifier.size(38.dp)) {
                    Icon(Icons.Filled.ContentPaste, contentDescription = "发送剪贴板", tint = MirageColors.DarkText, modifier = Modifier.size(18.dp))
                }
                IconButton(onClick = {
                    MirageNative.sessionRefresh(uuid)
                    Toast.makeText(context, "已请求刷新画面", Toast.LENGTH_SHORT).show()
                }, modifier = Modifier.size(38.dp)) {
                    Icon(Icons.Filled.Refresh, contentDescription = "刷新", tint = MirageColors.DarkText, modifier = Modifier.size(18.dp))
                }
                IconButton(onClick = { showSettingsSheet = true }, modifier = Modifier.size(38.dp)) {
                    Icon(Icons.Filled.Tune, contentDescription = "显示设置", tint = MirageColors.DarkText, modifier = Modifier.size(18.dp))
                }
            }
        }

        // Bottom toggle pill for shortcut overlay
        Box(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(bottom = if (showImeBar) 68.dp else if (showShortcutBar) 112.dp else 12.dp)
                .clip(RoundedCornerShape(16.dp))
                .background(MirageColors.DarkPill)
                .border(1.dp, MirageColors.DarkBorder, RoundedCornerShape(16.dp))
                .clickable {
                    showShortcutBar = !showShortcutBar
                    if (showShortcutBar) showImeBar = false
                }
                .padding(horizontal = 14.dp, vertical = 6.dp),
        ) {
            Text(
                text = if (showShortcutBar) "收起快捷键" else "快捷键 · ${if (preset == "office") "触控" else if (preset == "trackpad") "触控板" else "只读"}",
                color = MirageColors.DarkText,
                fontSize = 11.sp,
            )
        }

        // Soft keyboard IME bar with zero-width sentinel for reliable Backspace
        if (showImeBar) {
            Row(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .background(MirageColors.DarkSheet)
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                OutlinedTextField(
                    value = imeText,
                    onValueChange = { next ->
                        if (next.length < imeText.length) {
                            sendKeyTap("BackSpace")
                        } else if (next.length > imeText.length) {
                            val added = next.removePrefix(IME_SENTINEL).replace(IME_SENTINEL, "")
                            if (added.isNotEmpty()) {
                                if (added.endsWith("\n")) {
                                    val body = added.dropLast(1)
                                    if (body.isNotEmpty()) MirageNative.inputString(uuid, body)
                                    sendKeyTap("Return")
                                } else {
                                    MirageNative.inputString(uuid, added)
                                }
                            }
                        }
                        imeText = IME_SENTINEL
                    },
                    singleLine = true,
                    placeholder = { Text("输入文字发送至远端", fontSize = 12.sp, color = MirageColors.DarkSubtext) },
                    modifier = Modifier.weight(1f),
                )
                Button(
                    onClick = { sendKeyTap("Return") },
                    colors = ButtonDefaults.buttonColors(containerColor = MirageColors.DarkCardActive),
                ) { Text("↵", color = MirageColors.DarkText) }
            }
        }

        // Virtual shortcut overlay
        if (showShortcutBar) {
            Column(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .background(MirageColors.DarkSheet)
                    .border(1.dp, MirageColors.DarkBorder)
                    .padding(8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    ModChip("Ctrl", ctrlSticky) { ctrlSticky = !ctrlSticky }
                    ModChip("Alt", altSticky) { altSticky = !altSticky }
                    ModChip("Shift", shiftSticky) { shiftSticky = !shiftSticky }
                    ModChip("Win", cmdSticky) { cmdSticky = !cmdSticky }
                    KeyChip("Esc") { sendKeyTap("Escape") }
                    KeyChip("Tab") { sendKeyTap("Tab") }
                    KeyChip("Del") { sendKeyTap("Delete") }
                }
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    KeyChip("Ctrl+C") { MirageNative.inputKey(uuid, "c", true, true, false, true, false, false) }
                    KeyChip("Ctrl+V") { MirageNative.inputKey(uuid, "v", true, true, false, true, false, false) }
                    KeyChip("Alt+Tab") { MirageNative.inputKey(uuid, "Tab", true, true, true, false, false, false) }
                    KeyChip("CAD") { MirageNative.inputKey(uuid, "Delete", true, true, true, true, false, false) }
                    KeyChip("←") { sendKeyTap("Left") }
                    KeyChip("↑") { sendKeyTap("Up") }
                    KeyChip("↓") { sendKeyTap("Down") }
                    KeyChip("→") { sendKeyTap("Right") }
                }
            }
        }
    }

    if (showSettingsSheet) {
        ModalBottomSheet(onDismissRequest = { showSettingsSheet = false }, containerColor = MirageColors.BgCard) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp)
                    .padding(bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text("会话与画面设置 (${protocol.uppercase()})", fontSize = 17.sp, fontWeight = FontWeight.Bold)

                Text("交互模式", fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf("office" to "触控办公", "trackpad" to "触控板", "watch" to "只读观看").forEach { (id, label) ->
                        val sel = preset == id
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(10.dp))
                                .background(if (sel) MirageColors.Brand else MirageColors.BgSubtle)
                                .clickable {
                                    preset = id
                                    store.saveControlSettings(store.loadControlSettings().copy(preset = id))
                                }
                                .padding(vertical = 8.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(label, fontSize = 12.sp, color = if (sel) Color.White else MirageColors.TextPrimary)
                        }
                    }
                }

                if (protocol == "rustdesk") {
                    Text("画质预设", fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        listOf("best" to "高清", "balanced" to "均衡", "low" to "省流").forEach { (q, label) ->
                            val sel = qualityMode == q
                            Box(
                                modifier = Modifier
                                    .weight(1f)
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(if (sel) MirageColors.Brand else MirageColors.BgSubtle)
                                    .clickable {
                                        qualityMode = q
                                        MirageNative.saveImageQuality(uuid, q)
                                    }
                                    .padding(vertical = 8.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                Text(label, fontSize = 12.sp, color = if (sel) Color.White else MirageColors.TextPrimary)
                            }
                        }
                    }
                    Text("视频编码偏好", fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        listOf("auto" to "自动", "h265" to "H.265", "h264" to "H.264", "vp9" to "VP9").forEach { (pref, label) ->
                            val sel = codecPref == pref
                            Box(
                                modifier = Modifier
                                    .weight(1f)
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(if (sel) MirageColors.Brand else MirageColors.BgSubtle)
                                    .clickable {
                                        codecPref = pref
                                        MirageNative.sessionSetOption(uuid, "codec-preference", pref)
                                        MirageNative.updateSupportedDecodings(uuid)
                                    }
                                    .padding(vertical = 8.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                Text(label, fontSize = 12.sp, color = if (sel) Color.White else MirageColors.TextPrimary)
                            }
                        }
                    }
                    Text("目标帧率上限: ${customFps} FPS", fontSize = 13.sp)
                    Slider(
                        value = customFps.toFloat(),
                        onValueChange = { customFps = it.roundToInt() },
                        valueRange = 15f..120f,
                        onValueChangeFinished = {
                            MirageNative.setCustomFps(uuid, customFps)
                            store.saveControlSettings(store.loadControlSettings().copy(customFps = customFps))
                        },
                    )
                    if (displaysCount > 1) {
                        Text("切换显示器", fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            for (i in 0 until displaysCount) {
                                OutlinedButton(onClick = { MirageNative.switchDisplay(uuid, i) }) {
                                    Text("屏 ${i + 1}")
                                }
                            }
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(onClick = { MirageNative.sessionReconnect(uuid, false) }, modifier = Modifier.weight(1f)) {
                            Text("重连")
                        }
                        OutlinedButton(onClick = { MirageNative.sessionReconnect(uuid, true) }, modifier = Modifier.weight(1f)) {
                            Text("强制中继")
                        }
                    }
                } else if (protocol == "vnc") {
                    Text("VNC 实时色深", fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        listOf(8, 16, 32).forEach { depth ->
                            val sel = vncDepth == depth
                            Box(
                                modifier = Modifier
                                    .weight(1f)
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(if (sel) MirageColors.Brand else MirageColors.BgSubtle)
                                    .clickable {
                                        vncDepth = depth
                                        val act = JSONObject().put("type", "vnc_set_options").put("color_depth", depth).toString()
                                        MirageNative.protoAction(uuid, act)
                                    }
                                    .padding(vertical = 8.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                Text("${depth}-bit", fontSize = 12.sp, color = if (sel) Color.White else MirageColors.TextPrimary)
                            }
                        }
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("Zlib 压缩", fontSize = 14.sp)
                        Switch(checked = vncCompress, onCheckedChange = {
                            vncCompress = it
                            MirageNative.protoAction(uuid, JSONObject().put("type", "vnc_set_options").put("compress", it).toString())
                        })
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("只读模式", fontSize = 14.sp)
                        Switch(checked = vncViewOnly, onCheckedChange = {
                            vncViewOnly = it
                            MirageNative.protoAction(uuid, JSONObject().put("type", "vnc_set_options").put("view_only", it).toString())
                        })
                    }
                    Text("VNC 帧率上限: ${vncMaxFps} FPS", fontSize = 13.sp)
                    Slider(
                        value = vncMaxFps.toFloat(),
                        onValueChange = { vncMaxFps = it.roundToInt() },
                        valueRange = 10f..60f,
                        onValueChangeFinished = {
                            MirageNative.protoAction(uuid, JSONObject().put("type", "vnc_set_options").put("max_fps", vncMaxFps).toString())
                        },
                    )
                }

                Button(
                    onClick = { showSettingsSheet = false },
                    colors = ButtonDefaults.buttonColors(containerColor = MirageColors.Brand),
                    modifier = Modifier.fillMaxWidth(),
                ) { Text("完成") }
            }
        }
    }

    if (showPasswordDialog) {
        AlertDialog(
            onDismissRequest = { showPasswordDialog = false },
            title = { Text("需要访问密码") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (dialogText.isNotBlank()) Text(dialogText, fontSize = 13.sp)
                    OutlinedTextField(
                        value = pwdInput,
                        onValueChange = { pwdInput = it },
                        label = { Text("密码") },
                        visualTransformation = PasswordVisualTransformation(),
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(checked = rememberPwd, onCheckedChange = { rememberPwd = it })
                        Text("记住密码", fontSize = 13.sp)
                    }
                }
            },
            confirmButton = {
                Button(onClick = {
                    MirageNative.sessionLogin(uuid, pwdInput, rememberPwd)
                    showPasswordDialog = false
                }) { Text("登录") }
            },
            dismissButton = {
                TextButton(onClick = {
                    showPasswordDialog = false
                    onExit()
                }) { Text("取消") }
            },
        )
    }

    if (show2faDialog) {
        AlertDialog(
            onDismissRequest = { show2faDialog = false },
            title = { Text("双重验证 (2FA)") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (dialogText.isNotBlank()) Text(dialogText, fontSize = 13.sp)
                    OutlinedTextField(
                        value = twofaInput,
                        onValueChange = { twofaInput = it },
                        label = { Text("6 位验证码") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(checked = trustDevice, onCheckedChange = { trustDevice = it })
                        Text("信任此设备", fontSize = 13.sp)
                    }
                }
            },
            confirmButton = {
                Button(onClick = {
                    MirageNative.sessionSend2fa(uuid, twofaInput.trim(), trustDevice)
                    show2faDialog = false
                }) { Text("验证") }
            },
            dismissButton = {
                TextButton(onClick = {
                    show2faDialog = false
                    onExit()
                }) { Text("取消") }
            },
        )
    }
}

@Composable
private fun androidx.compose.foundation.layout.RowScope.ModChip(
    label: String,
    active: Boolean,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .weight(1f)
            .clip(RoundedCornerShape(7.dp))
            .background(if (active) MirageColors.DarkAccentOrWhite() else MirageColors.DarkCard)
            .clickable(onClick = onClick)
            .padding(vertical = 8.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            label,
            fontSize = 11.sp,
            fontWeight = FontWeight.SemiBold,
            color = if (active) MirageColors.TextPrimary else MirageColors.DarkText,
        )
    }
}

@Composable
private fun androidx.compose.foundation.layout.RowScope.KeyChip(
    label: String,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .weight(1f)
            .clip(RoundedCornerShape(7.dp))
            .background(MirageColors.DarkCard)
            .clickable(onClick = onClick)
            .padding(vertical = 8.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(label, fontSize = 10.sp, color = MirageColors.DarkText, maxLines = 1)
    }
}

private fun MirageColors.DarkAccentOrWhite(): Color = Color(0xFFF4F4F2)
