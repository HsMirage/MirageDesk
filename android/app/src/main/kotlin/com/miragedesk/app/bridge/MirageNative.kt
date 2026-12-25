package com.miragedesk.app.bridge

import android.content.Context
import android.util.Log
import android.view.Surface
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONObject

data class MirageEvent(
    val name: String,
    val sid: String,
    val raw: JSONObject,
) {
    fun str(key: String, default: String = ""): String = raw.optString(key, default)
    fun int(key: String, default: Int = 0): Int =
        raw.optString(key, "").toIntOrNull() ?: raw.optInt(key, default)
    fun double(key: String, default: Double = 0.0): Double =
        raw.optString(key, "").toDoubleOrNull() ?: raw.optDouble(key, default)
    fun bool(key: String, default: Boolean = false): Boolean {
        val v = raw.opt(key) ?: return default
        return when (v) {
            is Boolean -> v
            is Number -> v.toInt() != 0
            is String -> v == "true" || v == "1" || v == "Y"
            else -> default
        }
    }
}

object MirageNative {
    private const val TAG = "MirageNative"

    const val SESSION_KIND_CONTROL = 0
    const val SESSION_KIND_FILE_TRANSFER = 1
    const val SESSION_KIND_VIEW_CAMERA = 2

    const val MOUSE_TYPE_MOVE = 0
    const val MOUSE_TYPE_DOWN = 1
    const val MOUSE_TYPE_UP = 2
    const val MOUSE_TYPE_WHEEL = 3

    const val MOUSE_BUTTON_LEFT = 0x01
    const val MOUSE_BUTTON_RIGHT = 0x02
    const val MOUSE_BUTTON_WHEEL = 0x04

    @Volatile
    var initialized: Boolean = false
        private set

    @Volatile
    var initError: String = ""
        private set

    private val _events = MutableSharedFlow<MirageEvent>(extraBufferCapacity = 256)
    val events: SharedFlow<MirageEvent> = _events.asSharedFlow()

    private val _clipboard = MutableSharedFlow<String>(extraBufferCapacity = 32)
    val clipboard: SharedFlow<String> = _clipboard.asSharedFlow()

    private val _videoSize = MutableStateFlow(Pair(0, 0))
    val videoSize: StateFlow<Pair<Int, Int>> = _videoSize.asStateFlow()

    init {
        try {
            System.loadLibrary("mirage_jni")
        } catch (t: Throwable) {
            initError = "Failed to load libmirage_jni.so: ${t.message}"
            Log.e(TAG, initError, t)
        }
    }

    @Synchronized
    fun ensureInitialized(context: Context): Boolean {
        if (initialized) return true
        val homeDir = context.filesDir.absolutePath
        val appDir = context.filesDir.absolutePath
        val nativeLibDir = context.applicationInfo.nativeLibraryDir ?: ""
        return try {
            val rc = nativeInit(homeDir, appDir, nativeLibDir, "")
            initialized = rc == 0
            if (!initialized) {
                initError = "nativeInit returned $rc"
                Log.e(TAG, initError)
            } else {
                Log.i(TAG, "MirageDesk core initialized (version=${version()})")
            }
            initialized
        } catch (t: Throwable) {
            initError = t.message ?: "nativeInit failed"
            Log.e(TAG, "ensureInitialized failed", t)
            false
        }
    }

    @JvmStatic
    fun onNativeEvent(json: String) {
        try {
            val obj = JSONObject(json)
            val name = obj.optString("name", "")
            val sid = obj.optString("sid", "")
            _events.tryEmit(MirageEvent(name = name, sid = sid, raw = obj))
        } catch (t: Throwable) {
            Log.w(TAG, "Bad event JSON: $json", t)
        }
    }

    @JvmStatic
    fun onNativeClipboard(text: String) {
        _clipboard.tryEmit(text)
    }

    @JvmStatic
    fun onVideoSizeChanged(width: Int, height: Int) {
        if (width > 0 && height > 0) {
            _videoSize.value = Pair(width, height)
        }
    }

    fun version(): String = runCatching { nativeVersion() }.getOrDefault("")
    fun getOption(key: String): String = runCatching { nativeGetOption(key) }.getOrDefault("")
    fun setOption(key: String, value: String): Int =
        runCatching { nativeSetOption(key, value) }.getOrDefault(-1)

    fun setSurface(surface: Surface) = runCatching { nativeSetSurface(surface) }
    fun clearSurface() = runCatching { nativeClearSurface() }
    fun initVideo(uuid: String, display: Int, width: Int, height: Int): Int =
        runCatching { nativeInitVideo(uuid, display, width, height) }.getOrDefault(-1)
    fun deinitVideo(uuid: String): Int =
        runCatching { nativeDeinitVideo(uuid) }.getOrDefault(-1)

    fun sessionNew(
        peerId: String,
        sessionKind: Int,
        password: String = "",
        forceRelay: Boolean = false,
    ): String = runCatching {
        nativeSessionNew(peerId, sessionKind, password, forceRelay)
    }.getOrDefault("")

    fun sessionStart(uuid: String): Int =
        runCatching { nativeSessionStart(uuid) }.getOrDefault(-1)
    fun sessionLogin(uuid: String, password: String, remember: Boolean): Int =
        runCatching { nativeSessionLogin(uuid, password, remember) }.getOrDefault(-1)
    fun sessionSend2fa(uuid: String, code: String, trustDevice: Boolean): Int =
        runCatching { nativeSessionSend2fa(uuid, code, trustDevice) }.getOrDefault(-1)
    fun sessionReconnect(uuid: String, forceRelay: Boolean): Int =
        runCatching { nativeSessionReconnect(uuid, forceRelay) }.getOrDefault(-1)
    fun sessionClose(uuid: String): Int =
        runCatching { nativeSessionClose(uuid) }.getOrDefault(-1)

    fun sendMouse(
        uuid: String,
        mask: Int,
        x: Int,
        y: Int,
        alt: Boolean = false,
        ctrl: Boolean = false,
        shift: Boolean = false,
        command: Boolean = false,
    ): Int = runCatching {
        nativeSendMouse(uuid, mask, x, y, alt, ctrl, shift, command)
    }.getOrDefault(-1)

    fun inputKey(
        uuid: String,
        name: String,
        down: Boolean,
        press: Boolean,
        alt: Boolean = false,
        ctrl: Boolean = false,
        shift: Boolean = false,
        command: Boolean = false,
    ): Int = runCatching {
        nativeInputKey(uuid, name, down, press, alt, ctrl, shift, command)
    }.getOrDefault(-1)

    fun inputHidKey(uuid: String, usbHid: Int, down: Boolean): Int =
        runCatching { nativeInputHidKey(uuid, usbHid, down) }.getOrDefault(-1)

    fun inputString(uuid: String, value: String): Int =
        runCatching { nativeInputString(uuid, value) }.getOrDefault(-1)

    fun sessionRefresh(uuid: String): Int =
        runCatching { nativeSessionRefresh(uuid) }.getOrDefault(-1)
    fun switchDisplay(uuid: String, display: Int): Int =
        runCatching { nativeSwitchDisplay(uuid, display) }.getOrDefault(-1)
    fun sendClipboard(uuid: String, text: String): Int =
        runCatching { nativeSendClipboard(uuid, text) }.getOrDefault(-1)

    fun readDir(uuid: String, path: String, includeHidden: Boolean, isRemote: Boolean): Int =
        runCatching { nativeReadDir(uuid, path, includeHidden, isRemote) }.getOrDefault(-1)
    fun sendFiles(
        uuid: String,
        actId: Int,
        path: String,
        to: String,
        fileNum: Int,
        includeHidden: Boolean,
        isRemote: Boolean,
    ): Int = runCatching {
        nativeSendFiles(uuid, actId, path, to, fileNum, includeHidden, isRemote)
    }.getOrDefault(-1)
    fun setConfirmOverrideFile(
        uuid: String,
        actId: Int,
        fileNum: Int,
        needOverride: Boolean,
        remember: Boolean,
        isUpload: Boolean,
    ): Int = runCatching {
        nativeSetConfirmOverrideFile(uuid, actId, fileNum, needOverride, remember, isUpload)
    }.getOrDefault(-1)
    fun cancelJob(uuid: String, actId: Int): Int =
        runCatching { nativeCancelJob(uuid, actId) }.getOrDefault(-1)
    fun removeFile(
        uuid: String,
        actId: Int,
        path: String,
        fileNum: Int,
        isRemote: Boolean,
    ): Int = runCatching {
        nativeRemoveFile(uuid, actId, path, fileNum, isRemote)
    }.getOrDefault(-1)

    fun sessionGetOption(uuid: String, key: String): String =
        runCatching { nativeSessionGetOption(uuid, key) }.getOrDefault("")
    fun sessionSetOption(uuid: String, key: String, value: String): Int =
        runCatching { nativeSessionSetOption(uuid, key, value) }.getOrDefault(-1)
    fun saveImageQuality(uuid: String, value: String): Int =
        runCatching { nativeSaveImageQuality(uuid, value) }.getOrDefault(-1)
    fun saveCustomImageQuality(uuid: String, quality: Int): Int =
        runCatching { nativeSaveCustomImageQuality(uuid, quality) }.getOrDefault(-1)
    fun setCustomFps(uuid: String, fps: Int): Int =
        runCatching { nativeSetCustomFps(uuid, fps) }.getOrDefault(-1)
    fun toggleOption(uuid: String, name: String): Int =
        runCatching { nativeToggleOption(uuid, name) }.getOrDefault(-1)
    fun getToggleOption(uuid: String, name: String): Int =
        runCatching { nativeGetToggleOption(uuid, name) }.getOrDefault(-1)
    fun updateSupportedDecodings(uuid: String): Int =
        runCatching { nativeUpdateSupportedDecodings(uuid) }.getOrDefault(-1)
    fun alternativeCodecs(uuid: String): String =
        runCatching { nativeAlternativeCodecs(uuid) }.getOrDefault("{}")

    fun protoConnect(configJson: String): String =
        runCatching { nativeProtoConnect(configJson) }.getOrDefault("")
    fun protoAction(uuid: String, actionJson: String): Int =
        runCatching { nativeProtoAction(uuid, actionJson) }.getOrDefault(-1)
    fun lanScan(scope: String): String =
        runCatching { nativeLanScan(scope) }.getOrDefault("[]")
    fun tailscaleDevices(apiKey: String, tailnet: String): String =
        runCatching { nativeTailscaleDevices(apiKey, tailnet) }.getOrDefault("{}")
    fun tailscaleTunnel(action: String, paramsJson: String): String =
        runCatching { nativeTailscaleTunnel(action, paramsJson) }.getOrDefault("{}")

    private external fun nativeInit(
        homeDir: String,
        appDir: String,
        nativeLibDir: String,
        customConfig: String,
    ): Int
    private external fun nativeSetSurface(surface: Surface)
    private external fun nativeClearSurface()
    private external fun nativeVersion(): String
    private external fun nativeGetOption(key: String): String
    private external fun nativeSetOption(key: String, value: String): Int
    private external fun nativeInitVideo(uuid: String, display: Int, width: Int, height: Int): Int
    private external fun nativeDeinitVideo(uuid: String): Int
    private external fun nativeSessionNew(
        peerId: String,
        sessionKind: Int,
        password: String,
        forceRelay: Boolean,
    ): String
    private external fun nativeSessionStart(uuid: String): Int
    private external fun nativeSessionLogin(uuid: String, password: String, remember: Boolean): Int
    private external fun nativeSessionSend2fa(
        uuid: String,
        code: String,
        trustDevice: Boolean,
    ): Int
    private external fun nativeSessionReconnect(uuid: String, forceRelay: Boolean): Int
    private external fun nativeSessionClose(uuid: String): Int
    private external fun nativeSendMouse(
        uuid: String,
        mask: Int,
        x: Int,
        y: Int,
        alt: Boolean,
        ctrl: Boolean,
        shift: Boolean,
        command: Boolean,
    ): Int
    private external fun nativeInputKey(
        uuid: String,
        name: String,
        down: Boolean,
        press: Boolean,
        alt: Boolean,
        ctrl: Boolean,
        shift: Boolean,
        command: Boolean,
    ): Int
    private external fun nativeInputHidKey(uuid: String, usbHid: Int, down: Boolean): Int
    private external fun nativeInputString(uuid: String, value: String): Int
    private external fun nativeSessionRefresh(uuid: String): Int
    private external fun nativeSwitchDisplay(uuid: String, display: Int): Int
    private external fun nativeSendClipboard(uuid: String, text: String): Int
    private external fun nativeReadDir(
        uuid: String,
        path: String,
        includeHidden: Boolean,
        isRemote: Boolean,
    ): Int
    private external fun nativeSendFiles(
        uuid: String,
        actId: Int,
        path: String,
        to: String,
        fileNum: Int,
        includeHidden: Boolean,
        isRemote: Boolean,
    ): Int
    private external fun nativeSetConfirmOverrideFile(
        uuid: String,
        actId: Int,
        fileNum: Int,
        needOverride: Boolean,
        remember: Boolean,
        isUpload: Boolean,
    ): Int
    private external fun nativeCancelJob(uuid: String, actId: Int): Int
    private external fun nativeRemoveFile(
        uuid: String,
        actId: Int,
        path: String,
        fileNum: Int,
        isRemote: Boolean,
    ): Int
    private external fun nativeSessionGetOption(uuid: String, key: String): String
    private external fun nativeSessionSetOption(uuid: String, key: String, value: String): Int
    private external fun nativeSaveImageQuality(uuid: String, value: String): Int
    private external fun nativeSaveCustomImageQuality(uuid: String, quality: Int): Int
    private external fun nativeSetCustomFps(uuid: String, fps: Int): Int
    private external fun nativeToggleOption(uuid: String, name: String): Int
    private external fun nativeGetToggleOption(uuid: String, name: String): Int
    private external fun nativeUpdateSupportedDecodings(uuid: String): Int
    private external fun nativeAlternativeCodecs(uuid: String): String
    private external fun nativeProtoConnect(configJson: String): String
    private external fun nativeProtoAction(uuid: String, actionJson: String): Int
    private external fun nativeLanScan(scope: String): String
    private external fun nativeTailscaleDevices(apiKey: String, tailnet: String): String
    private external fun nativeTailscaleTunnel(action: String, paramsJson: String): String
}
