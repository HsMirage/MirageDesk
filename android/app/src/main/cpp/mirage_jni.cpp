#include <android/log.h>
#include <android/native_window.h>
#include <android/native_window_jni.h>
#include <dlfcn.h>
#include <jni.h>
#include <pthread.h>
#include <stdlib.h>

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <string>

#define LOG_TAG "MirageDeskJNI"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

namespace {

// ---------------------------------------------------------------------------
// libmiragedesk.so C ABI (shared with HarmonyOS ohos_ffi.rs)
// ---------------------------------------------------------------------------

typedef void (*rd_event_cb_t)(const char* json);
typedef void (*rd_rgba_cb_t)(int32_t display, const uint8_t* data, int32_t len,
                             int32_t w, int32_t h, int32_t stride);
typedef void (*rd_clipboard_cb_t)(const char* text);

typedef char* (*fn_version_t)(void);
typedef void (*fn_free_string_t)(char* s);
typedef int32_t (*fn_init_t)(const char* home_dir, const char* app_dir,
                             const char* custom_client_config);
typedef char* (*fn_get_option_t)(const char* key);
typedef int32_t (*fn_set_option_t)(const char* key, const char* value);
typedef int32_t (*fn_set_callbacks_t)(rd_event_cb_t event_cb, rd_rgba_cb_t rgba_cb,
                                      rd_clipboard_cb_t clipboard_cb);
typedef int32_t (*fn_init_video_t)(const char* uuid, int32_t display, uint64_t surface_id,
                                   int32_t width, int32_t height);
typedef int32_t (*fn_deinit_video_t)(const char* uuid);

typedef char* (*fn_session_new_t)(const char* peer_id, int32_t session_kind,
                                  const char* password, int32_t force_relay);
typedef int32_t (*fn_session_start_t)(const char* uuid);
typedef int32_t (*fn_session_login_t)(const char* uuid, const char* password, int32_t remember);
typedef int32_t (*fn_session_send2fa_t)(const char* uuid, const char* code,
                                        int32_t trust_this_device);
typedef int32_t (*fn_session_reconnect_t)(const char* uuid, int32_t force_relay);
typedef int32_t (*fn_session_close_t)(const char* uuid);

typedef int32_t (*fn_send_mouse_t)(const char* uuid, int32_t mask, int32_t x, int32_t y,
                                   int32_t alt, int32_t ctrl, int32_t shift, int32_t command);
typedef int32_t (*fn_input_key_t)(const char* uuid, const char* name, int32_t down, int32_t press,
                                  int32_t alt, int32_t ctrl, int32_t shift, int32_t command);
typedef int32_t (*fn_input_hid_key_t)(const char* uuid, int32_t usb_hid, int32_t down);
typedef int32_t (*fn_input_string_t)(const char* uuid, const char* value);
typedef int32_t (*fn_session_refresh_t)(const char* uuid);
typedef int32_t (*fn_switch_display_t)(const char* uuid, int32_t display);
typedef int32_t (*fn_send_clipboard_t)(const char* uuid, const char* text);

typedef int32_t (*fn_read_dir_t)(const char* uuid, const char* path, int32_t include_hidden,
                                 int32_t is_remote);
typedef int32_t (*fn_send_files_t)(const char* uuid, int32_t act_id, const char* path,
                                   const char* to, int32_t file_num, int32_t include_hidden,
                                   int32_t is_remote);
typedef int32_t (*fn_set_confirm_override_file_t)(const char* uuid, int32_t act_id,
                                                  int32_t file_num, int32_t need_override,
                                                  int32_t remember, int32_t is_upload);
typedef int32_t (*fn_cancel_job_t)(const char* uuid, int32_t act_id);
typedef int32_t (*fn_remove_file_t)(const char* uuid, int32_t act_id, const char* path,
                                    int32_t file_num, int32_t is_remote);

typedef char* (*fn_session_get_option_t)(const char* uuid, const char* key);
typedef int32_t (*fn_session_set_option_t)(const char* uuid, const char* key, const char* value);
typedef int32_t (*fn_save_image_quality_t)(const char* uuid, const char* value);
typedef int32_t (*fn_save_custom_image_quality_t)(const char* uuid, int32_t quality);
typedef int32_t (*fn_set_custom_fps_t)(const char* uuid, int32_t fps);
typedef int32_t (*fn_toggle_option_t)(const char* uuid, const char* name);
typedef int32_t (*fn_get_toggle_option_t)(const char* uuid, const char* name);
typedef int32_t (*fn_update_supported_decodings_t)(const char* uuid);
typedef char* (*fn_alternative_codecs_t)(const char* uuid);

typedef char* (*fn_proto_connect_t)(const char* config_json);
typedef int32_t (*fn_proto_action_t)(const char* uuid, const char* action_json);
typedef char* (*fn_lan_scan_t)(const char* scope);
typedef char* (*fn_tailscale_devices_t)(const char* api_key, const char* tailnet);
typedef char* (*fn_tailscale_tunnel_t)(const char* action, const char* params_json);

struct RustFns {
    void* handle = nullptr;
    fn_version_t version = nullptr;
    fn_free_string_t free_string = nullptr;
    fn_init_t init = nullptr;
    fn_get_option_t get_option = nullptr;
    fn_set_option_t set_option = nullptr;
    fn_set_callbacks_t set_callbacks = nullptr;
    fn_init_video_t init_video = nullptr;
    fn_deinit_video_t deinit_video = nullptr;
    fn_session_new_t session_new = nullptr;
    fn_session_start_t session_start = nullptr;
    fn_session_login_t session_login = nullptr;
    fn_session_send2fa_t session_send2fa = nullptr;
    fn_session_reconnect_t session_reconnect = nullptr;
    fn_session_close_t session_close = nullptr;
    fn_send_mouse_t send_mouse = nullptr;
    fn_input_key_t input_key = nullptr;
    fn_input_hid_key_t input_hid_key = nullptr;
    fn_input_string_t input_string = nullptr;
    fn_session_refresh_t session_refresh = nullptr;
    fn_switch_display_t switch_display = nullptr;
    fn_send_clipboard_t send_clipboard = nullptr;
    fn_read_dir_t read_dir = nullptr;
    fn_send_files_t send_files = nullptr;
    fn_set_confirm_override_file_t set_confirm_override_file = nullptr;
    fn_cancel_job_t cancel_job = nullptr;
    fn_remove_file_t remove_file = nullptr;
    fn_session_get_option_t session_get_option = nullptr;
    fn_session_set_option_t session_set_option = nullptr;
    fn_save_image_quality_t save_image_quality = nullptr;
    fn_save_custom_image_quality_t save_custom_image_quality = nullptr;
    fn_set_custom_fps_t set_custom_fps = nullptr;
    fn_toggle_option_t toggle_option = nullptr;
    fn_get_toggle_option_t get_toggle_option = nullptr;
    fn_update_supported_decodings_t update_supported_decodings = nullptr;
    fn_alternative_codecs_t alternative_codecs = nullptr;
    fn_proto_connect_t proto_connect = nullptr;
    fn_proto_action_t proto_action = nullptr;
    fn_lan_scan_t lan_scan = nullptr;
    fn_tailscale_devices_t tailscale_devices = nullptr;
    fn_tailscale_tunnel_t tailscale_tunnel = nullptr;
};

std::mutex g_fns_mu;
RustFns g_fns;
bool g_loaded = false;

JavaVM* g_jvm = nullptr;
jclass g_bridge_cls = nullptr;
jmethodID g_on_event = nullptr;
jmethodID g_on_clipboard = nullptr;
jmethodID g_on_video_size = nullptr;
jclass g_string_cls = nullptr;
jmethodID g_string_ctor_bytes = nullptr;
jstring g_utf8_name = nullptr;

pthread_key_t g_env_key;
pthread_once_t g_env_key_once = PTHREAD_ONCE_INIT;

std::mutex g_surface_mu;
ANativeWindow* g_window = nullptr;
int32_t g_win_w = 0;
int32_t g_win_h = 0;
std::atomic<int32_t> g_last_vid_w{0};
std::atomic<int32_t> g_last_vid_h{0};

void detach_thread(void* /*ptr*/) {
    if (g_jvm != nullptr) {
        g_jvm->DetachCurrentThread();
    }
}

void create_env_key() {
    pthread_key_create(&g_env_key, detach_thread);
}

JNIEnv* get_env() {
    if (g_jvm == nullptr) {
        return nullptr;
    }
    JNIEnv* env = nullptr;
    jint st = g_jvm->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6);
    if (st == JNI_OK) {
        return env;
    }
    if (st == JNI_EDETACHED) {
        if (g_jvm->AttachCurrentThread(&env, nullptr) != JNI_OK) {
            return nullptr;
        }
        pthread_once(&g_env_key_once, create_env_key);
        pthread_setspecific(g_env_key, env);
        return env;
    }
    return nullptr;
}

// Convert arbitrary UTF-8 (including 4-byte emoji and control chars common in
// SSH output) without risking ART CheckJNI aborts on Modified UTF-8.
jstring make_jstring(JNIEnv* env, const char* s) {
    if (s == nullptr) {
        s = "";
    }
    size_t len = strlen(s);
    if (len > static_cast<size_t>(INT32_MAX)) {
        return env->NewStringUTF("");
    }
    jbyteArray arr = env->NewByteArray(static_cast<jsize>(len));
    if (arr == nullptr) {
        return nullptr;
    }
    if (len > 0) {
        env->SetByteArrayRegion(arr, 0, static_cast<jsize>(len),
                                reinterpret_cast<const jbyte*>(s));
    }
    jobject obj = env->NewObject(g_string_cls, g_string_ctor_bytes, arr, g_utf8_name);
    env->DeleteLocalRef(arr);
    if (env->ExceptionCheck()) {
        env->ExceptionClear();
        return env->NewStringUTF("");
    }
    return static_cast<jstring>(obj);
}

template <typename T>
T resolve(void* handle, const char* name) {
    void* sym = dlsym(handle, name);
    if (sym == nullptr) {
        LOGW("dlsym(%s) missing: %s", name, dlerror());
    }
    return reinterpret_cast<T>(sym);
}

bool ensure_loaded(const std::string& lib_path) {
    std::lock_guard<std::mutex> lock(g_fns_mu);
    if (g_loaded && g_fns.handle != nullptr) {
        return true;
    }
    const char* target = lib_path.empty() ? "libmiragedesk.so" : lib_path.c_str();
    void* handle = dlopen(target, RTLD_NOW | RTLD_GLOBAL);
    if (handle == nullptr) {
        LOGE("dlopen(%s) failed: %s", target, dlerror());
        handle = dlopen("libmiragedesk.so", RTLD_NOW | RTLD_GLOBAL);
        if (handle == nullptr) {
            LOGE("fallback dlopen(libmiragedesk.so) failed: %s", dlerror());
            return false;
        }
    }
    g_fns.handle = handle;
    g_fns.version = resolve<fn_version_t>(handle, "ohos_version");
    g_fns.free_string = resolve<fn_free_string_t>(handle, "ohos_free_string");
    g_fns.init = resolve<fn_init_t>(handle, "ohos_init");
    g_fns.get_option = resolve<fn_get_option_t>(handle, "ohos_get_option");
    g_fns.set_option = resolve<fn_set_option_t>(handle, "ohos_set_option");
    g_fns.set_callbacks = resolve<fn_set_callbacks_t>(handle, "ohos_set_callbacks");
    g_fns.init_video = resolve<fn_init_video_t>(handle, "ohos_init_video");
    g_fns.deinit_video = resolve<fn_deinit_video_t>(handle, "ohos_deinit_video");
    g_fns.session_new = resolve<fn_session_new_t>(handle, "ohos_session_new");
    g_fns.session_start = resolve<fn_session_start_t>(handle, "ohos_session_start");
    g_fns.session_login = resolve<fn_session_login_t>(handle, "ohos_session_login");
    g_fns.session_send2fa = resolve<fn_session_send2fa_t>(handle, "ohos_session_send2fa");
    g_fns.session_reconnect = resolve<fn_session_reconnect_t>(handle, "ohos_session_reconnect");
    g_fns.session_close = resolve<fn_session_close_t>(handle, "ohos_session_close");
    g_fns.send_mouse = resolve<fn_send_mouse_t>(handle, "ohos_send_mouse");
    g_fns.input_key = resolve<fn_input_key_t>(handle, "ohos_input_key");
    g_fns.input_hid_key = resolve<fn_input_hid_key_t>(handle, "ohos_input_hid_key");
    g_fns.input_string = resolve<fn_input_string_t>(handle, "ohos_input_string");
    g_fns.session_refresh = resolve<fn_session_refresh_t>(handle, "ohos_session_refresh");
    g_fns.switch_display = resolve<fn_switch_display_t>(handle, "ohos_switch_display");
    g_fns.send_clipboard = resolve<fn_send_clipboard_t>(handle, "ohos_send_clipboard");
    g_fns.read_dir = resolve<fn_read_dir_t>(handle, "ohos_read_dir");
    g_fns.send_files = resolve<fn_send_files_t>(handle, "ohos_send_files");
    g_fns.set_confirm_override_file =
        resolve<fn_set_confirm_override_file_t>(handle, "ohos_set_confirm_override_file");
    g_fns.cancel_job = resolve<fn_cancel_job_t>(handle, "ohos_cancel_job");
    g_fns.remove_file = resolve<fn_remove_file_t>(handle, "ohos_remove_file");
    g_fns.session_get_option = resolve<fn_session_get_option_t>(handle, "ohos_session_get_option");
    g_fns.session_set_option = resolve<fn_session_set_option_t>(handle, "ohos_session_set_option");
    g_fns.save_image_quality = resolve<fn_save_image_quality_t>(handle, "ohos_save_image_quality");
    g_fns.save_custom_image_quality =
        resolve<fn_save_custom_image_quality_t>(handle, "ohos_save_custom_image_quality");
    g_fns.set_custom_fps = resolve<fn_set_custom_fps_t>(handle, "ohos_set_custom_fps");
    g_fns.toggle_option = resolve<fn_toggle_option_t>(handle, "ohos_toggle_option");
    g_fns.get_toggle_option = resolve<fn_get_toggle_option_t>(handle, "ohos_get_toggle_option");
    g_fns.update_supported_decodings =
        resolve<fn_update_supported_decodings_t>(handle, "ohos_update_supported_decodings");
    g_fns.alternative_codecs = resolve<fn_alternative_codecs_t>(handle, "ohos_alternative_codecs");
    g_fns.proto_connect = resolve<fn_proto_connect_t>(handle, "ohos_proto_connect");
    g_fns.proto_action = resolve<fn_proto_action_t>(handle, "ohos_proto_action");
    g_fns.lan_scan = resolve<fn_lan_scan_t>(handle, "ohos_lan_scan");
    g_fns.tailscale_devices = resolve<fn_tailscale_devices_t>(handle, "ohos_tailscale_devices");
    g_fns.tailscale_tunnel = resolve<fn_tailscale_tunnel_t>(handle, "ohos_tailscale_tunnel");
    g_loaded = true;
    LOGI("loaded %s successfully", target);
    return true;
}

std::string to_std_string(JNIEnv* env, jstring s) {
    if (s == nullptr) {
        return {};
    }
    jsize len = env->GetStringUTFLength(s);
    if (len <= 0) {
        return {};
    }
    const char* chars = env->GetStringUTFChars(s, nullptr);
    if (chars == nullptr) {
        return {};
    }
    std::string out(chars, static_cast<size_t>(len));
    env->ReleaseStringUTFChars(s, chars);
    return out;
}

jstring take_rust_string(JNIEnv* env, char* p) {
    if (p == nullptr) {
        return make_jstring(env, "");
    }
    jstring out = make_jstring(env, p);
    if (g_fns.free_string != nullptr) {
        g_fns.free_string(p);
    }
    return out;
}

void on_event_cb(const char* json) {
    JNIEnv* env = get_env();
    if (env == nullptr || g_bridge_cls == nullptr || g_on_event == nullptr) {
        return;
    }
    jstring msg = make_jstring(env, json);
    if (msg != nullptr) {
        env->CallStaticVoidMethod(g_bridge_cls, g_on_event, msg);
        env->DeleteLocalRef(msg);
        if (env->ExceptionCheck()) {
            env->ExceptionClear();
        }
    }
}

void on_clipboard_cb(const char* text) {
    JNIEnv* env = get_env();
    if (env == nullptr || g_bridge_cls == nullptr || g_on_clipboard == nullptr) {
        return;
    }
    jstring msg = make_jstring(env, text);
    if (msg != nullptr) {
        env->CallStaticVoidMethod(g_bridge_cls, g_on_clipboard, msg);
        env->DeleteLocalRef(msg);
        if (env->ExceptionCheck()) {
            env->ExceptionClear();
        }
    }
}

void notify_video_size(int32_t w, int32_t h) {
    int32_t prev_w = g_last_vid_w.load(std::memory_order_relaxed);
    int32_t prev_h = g_last_vid_h.load(std::memory_order_relaxed);
    if (prev_w == w && prev_h == h) {
        return;
    }
    g_last_vid_w.store(w, std::memory_order_relaxed);
    g_last_vid_h.store(h, std::memory_order_relaxed);

    JNIEnv* env = get_env();
    if (env != nullptr && g_bridge_cls != nullptr && g_on_video_size != nullptr) {
        env->CallStaticVoidMethod(g_bridge_cls, g_on_video_size, static_cast<jint>(w),
                                  static_cast<jint>(h));
        if (env->ExceptionCheck()) {
            env->ExceptionClear();
        }
    }
}

void on_rgba_cb(int32_t display, const uint8_t* data, int32_t len,
                int32_t w, int32_t h, int32_t stride) {
    if (data == nullptr || w <= 0 || h <= 0 || stride <= 0 || len <= 0) {
        return;
    }
    if (static_cast<int64_t>(stride) * static_cast<int64_t>(h) > static_cast<int64_t>(len)) {
        return;
    }
    if (display == 0) {
        notify_video_size(w, h);
    }

    std::lock_guard<std::mutex> lock(g_surface_mu);
    if (g_window == nullptr) {
        return;
    }
    if (g_win_w != w || g_win_h != h) {
        int32_t st = ANativeWindow_setBuffersGeometry(g_window, w, h, WINDOW_FORMAT_RGBA_8888);
        if (st == 0) {
            g_win_w = w;
            g_win_h = h;
        }
    }
    ANativeWindow_Buffer out{};
    if (ANativeWindow_lock(g_window, &out, nullptr) != 0) {
        return;
    }
    uint8_t* dst = static_cast<uint8_t*>(out.bits);
    const int32_t dst_stride = out.stride * 4;
    const int32_t copy_h = std::min(h, out.height);
    const int32_t copy_row_bytes = std::min(w * 4, std::min(stride, dst_stride));
    if (dst != nullptr && copy_h > 0 && copy_row_bytes > 0) {
        if (stride == dst_stride && copy_row_bytes == stride) {
            std::memcpy(dst, data, static_cast<size_t>(copy_h) * static_cast<size_t>(stride));
        } else {
            for (int32_t y = 0; y < copy_h; ++y) {
                std::memcpy(dst + static_cast<size_t>(y) * dst_stride,
                            data + static_cast<size_t>(y) * stride,
                            static_cast<size_t>(copy_row_bytes));
            }
        }
    }
    ANativeWindow_unlockAndPost(g_window);
}

}  // namespace

extern "C" JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM* vm, void* /*reserved*/) {
    g_jvm = vm;
    JNIEnv* env = nullptr;
    if (vm->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6) != JNI_OK) {
        return JNI_ERR;
    }
    jclass cls = env->FindClass("com/miragedesk/app/bridge/MirageNative");
    if (cls == nullptr || env->ExceptionCheck()) {
        return JNI_ERR;
    }
    g_bridge_cls = reinterpret_cast<jclass>(env->NewGlobalRef(cls));
    env->DeleteLocalRef(cls);
    if (g_bridge_cls == nullptr) {
        return JNI_ERR;
    }

    g_on_event = env->GetStaticMethodID(g_bridge_cls, "onNativeEvent", "(Ljava/lang/String;)V");
    if (g_on_event == nullptr || env->ExceptionCheck()) {
        return JNI_ERR;
    }
    g_on_clipboard =
        env->GetStaticMethodID(g_bridge_cls, "onNativeClipboard", "(Ljava/lang/String;)V");
    if (g_on_clipboard == nullptr || env->ExceptionCheck()) {
        return JNI_ERR;
    }
    g_on_video_size = env->GetStaticMethodID(g_bridge_cls, "onVideoSizeChanged", "(II)V");
    if (g_on_video_size == nullptr || env->ExceptionCheck()) {
        return JNI_ERR;
    }

    jclass str_cls = env->FindClass("java/lang/String");
    if (str_cls == nullptr || env->ExceptionCheck()) {
        return JNI_ERR;
    }
    g_string_cls = reinterpret_cast<jclass>(env->NewGlobalRef(str_cls));
    env->DeleteLocalRef(str_cls);
    if (g_string_cls == nullptr) {
        return JNI_ERR;
    }
    g_string_ctor_bytes =
        env->GetMethodID(g_string_cls, "<init>", "([BLjava/lang/String;)V");
    if (g_string_ctor_bytes == nullptr || env->ExceptionCheck()) {
        return JNI_ERR;
    }
    jstring utf8 = env->NewStringUTF("UTF-8");
    if (utf8 == nullptr || env->ExceptionCheck()) {
        return JNI_ERR;
    }
    g_utf8_name = reinterpret_cast<jstring>(env->NewGlobalRef(utf8));
    env->DeleteLocalRef(utf8);
    if (g_utf8_name == nullptr) {
        return JNI_ERR;
    }
    return JNI_VERSION_1_6;
}

extern "C" {

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeInit(
    JNIEnv* env, jobject /*thiz*/, jstring homeDir, jstring appDir, jstring nativeLibDir,
    jstring customConfig) {
    std::string home = to_std_string(env, homeDir);
    std::string app = to_std_string(env, appDir);
    std::string lib_dir = to_std_string(env, nativeLibDir);
    std::string custom = to_std_string(env, customConfig);

    if (!lib_dir.empty()) {
        std::string tsnet_path = lib_dir + "/libmirage_tsnet.so";
        setenv("MIRAGE_TSNET_PATH", tsnet_path.c_str(), 1);
    }
    std::string core_path = lib_dir.empty() ? "libmiragedesk.so" : lib_dir + "/libmiragedesk.so";
    if (!ensure_loaded(core_path) || g_fns.init == nullptr) {
        return -1;
    }
    int32_t rc = g_fns.init(home.c_str(), app.c_str(), custom.c_str());
    if (g_fns.set_callbacks != nullptr) {
        g_fns.set_callbacks(on_event_cb, on_rgba_cb, on_clipboard_cb);
    }
    return rc;
}

JNIEXPORT void JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSetSurface(
    JNIEnv* env, jobject /*thiz*/, jobject surface) {
    ANativeWindow* next = surface != nullptr ? ANativeWindow_fromSurface(env, surface) : nullptr;
    std::lock_guard<std::mutex> lock(g_surface_mu);
    if (g_window != nullptr) {
        ANativeWindow_release(g_window);
    }
    g_window = next;
    g_win_w = 0;
    g_win_h = 0;
    g_last_vid_w.store(0, std::memory_order_relaxed);
    g_last_vid_h.store(0, std::memory_order_relaxed);
}

JNIEXPORT void JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeClearSurface(
    JNIEnv* /*env*/, jobject /*thiz*/) {
    std::lock_guard<std::mutex> lock(g_surface_mu);
    if (g_window != nullptr) {
        ANativeWindow_release(g_window);
        g_window = nullptr;
    }
    g_win_w = 0;
    g_win_h = 0;
}

JNIEXPORT jstring JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeVersion(
    JNIEnv* env, jobject /*thiz*/) {
    if (g_fns.version == nullptr) {
        return make_jstring(env, "");
    }
    return take_rust_string(env, g_fns.version());
}

JNIEXPORT jstring JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeGetOption(
    JNIEnv* env, jobject /*thiz*/, jstring key) {
    if (g_fns.get_option == nullptr) {
        return make_jstring(env, "");
    }
    return take_rust_string(env, g_fns.get_option(to_std_string(env, key).c_str()));
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSetOption(
    JNIEnv* env, jobject /*thiz*/, jstring key, jstring value) {
    if (g_fns.set_option == nullptr) {
        return -1;
    }
    return g_fns.set_option(to_std_string(env, key).c_str(), to_std_string(env, value).c_str());
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeInitVideo(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jint display, jint width, jint height) {
    if (g_fns.init_video == nullptr) {
        return -1;
    }
    uint64_t surf_ptr = 0;
    {
        std::lock_guard<std::mutex> lock(g_surface_mu);
        surf_ptr = reinterpret_cast<uint64_t>(g_window);
    }
    if (surf_ptr == 0) {
        return -1;
    }
    return g_fns.init_video(to_std_string(env, uuid).c_str(), display, surf_ptr, width, height);
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeDeinitVideo(
    JNIEnv* env, jobject /*thiz*/, jstring uuid) {
    if (g_fns.deinit_video == nullptr) {
        return -1;
    }
    return g_fns.deinit_video(to_std_string(env, uuid).c_str());
}

JNIEXPORT jstring JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSessionNew(
    JNIEnv* env, jobject /*thiz*/, jstring peerId, jint sessionKind, jstring password,
    jboolean forceRelay) {
    if (g_fns.session_new == nullptr) {
        return make_jstring(env, "");
    }
    return take_rust_string(env, g_fns.session_new(to_std_string(env, peerId).c_str(),
                                                   sessionKind,
                                                   to_std_string(env, password).c_str(),
                                                   forceRelay ? 1 : 0));
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSessionStart(
    JNIEnv* env, jobject /*thiz*/, jstring uuid) {
    if (g_fns.session_start == nullptr) {
        return -1;
    }
    return g_fns.session_start(to_std_string(env, uuid).c_str());
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSessionLogin(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jstring password, jboolean remember) {
    if (g_fns.session_login == nullptr) {
        return -1;
    }
    return g_fns.session_login(to_std_string(env, uuid).c_str(),
                               to_std_string(env, password).c_str(),
                               remember ? 1 : 0);
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSessionSend2fa(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jstring code, jboolean trustDevice) {
    if (g_fns.session_send2fa == nullptr) {
        return -1;
    }
    return g_fns.session_send2fa(to_std_string(env, uuid).c_str(),
                                 to_std_string(env, code).c_str(),
                                 trustDevice ? 1 : 0);
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSessionReconnect(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jboolean forceRelay) {
    if (g_fns.session_reconnect == nullptr) {
        return -1;
    }
    return g_fns.session_reconnect(to_std_string(env, uuid).c_str(), forceRelay ? 1 : 0);
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSessionClose(
    JNIEnv* env, jobject /*thiz*/, jstring uuid) {
    if (g_fns.session_close == nullptr) {
        return -1;
    }
    return g_fns.session_close(to_std_string(env, uuid).c_str());
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSendMouse(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jint mask, jint x, jint y,
    jboolean alt, jboolean ctrl, jboolean shift, jboolean command) {
    if (g_fns.send_mouse == nullptr) {
        return -1;
    }
    return g_fns.send_mouse(to_std_string(env, uuid).c_str(), mask, x, y,
                            alt ? 1 : 0, ctrl ? 1 : 0, shift ? 1 : 0, command ? 1 : 0);
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeInputKey(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jstring name, jboolean down, jboolean press,
    jboolean alt, jboolean ctrl, jboolean shift, jboolean command) {
    if (g_fns.input_key == nullptr) {
        return -1;
    }
    return g_fns.input_key(to_std_string(env, uuid).c_str(),
                           to_std_string(env, name).c_str(),
                           down ? 1 : 0, press ? 1 : 0,
                           alt ? 1 : 0, ctrl ? 1 : 0, shift ? 1 : 0, command ? 1 : 0);
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeInputHidKey(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jint usbHid, jboolean down) {
    if (g_fns.input_hid_key == nullptr) {
        return -1;
    }
    return g_fns.input_hid_key(to_std_string(env, uuid).c_str(), usbHid, down ? 1 : 0);
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeInputString(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jstring value) {
    if (g_fns.input_string == nullptr) {
        return -1;
    }
    return g_fns.input_string(to_std_string(env, uuid).c_str(),
                              to_std_string(env, value).c_str());
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSessionRefresh(
    JNIEnv* env, jobject /*thiz*/, jstring uuid) {
    if (g_fns.session_refresh == nullptr) {
        return -1;
    }
    return g_fns.session_refresh(to_std_string(env, uuid).c_str());
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSwitchDisplay(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jint display) {
    if (g_fns.switch_display == nullptr) {
        return -1;
    }
    return g_fns.switch_display(to_std_string(env, uuid).c_str(), display);
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSendClipboard(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jstring text) {
    if (g_fns.send_clipboard == nullptr) {
        return -1;
    }
    return g_fns.send_clipboard(to_std_string(env, uuid).c_str(),
                                to_std_string(env, text).c_str());
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeReadDir(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jstring path, jboolean includeHidden,
    jboolean isRemote) {
    if (g_fns.read_dir == nullptr) {
        return -1;
    }
    return g_fns.read_dir(to_std_string(env, uuid).c_str(),
                          to_std_string(env, path).c_str(),
                          includeHidden ? 1 : 0, isRemote ? 1 : 0);
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSendFiles(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jint actId, jstring path, jstring to,
    jint fileNum, jboolean includeHidden, jboolean isRemote) {
    if (g_fns.send_files == nullptr) {
        return -1;
    }
    return g_fns.send_files(to_std_string(env, uuid).c_str(), actId,
                            to_std_string(env, path).c_str(),
                            to_std_string(env, to).c_str(),
                            fileNum, includeHidden ? 1 : 0, isRemote ? 1 : 0);
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSetConfirmOverrideFile(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jint actId, jint fileNum,
    jboolean needOverride, jboolean remember, jboolean isUpload) {
    if (g_fns.set_confirm_override_file == nullptr) {
        return -1;
    }
    return g_fns.set_confirm_override_file(to_std_string(env, uuid).c_str(), actId, fileNum,
                                           needOverride ? 1 : 0, remember ? 1 : 0,
                                           isUpload ? 1 : 0);
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeCancelJob(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jint actId) {
    if (g_fns.cancel_job == nullptr) {
        return -1;
    }
    return g_fns.cancel_job(to_std_string(env, uuid).c_str(), actId);
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeRemoveFile(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jint actId, jstring path, jint fileNum,
    jboolean isRemote) {
    if (g_fns.remove_file == nullptr) {
        return -1;
    }
    return g_fns.remove_file(to_std_string(env, uuid).c_str(), actId,
                             to_std_string(env, path).c_str(),
                             fileNum, isRemote ? 1 : 0);
}

JNIEXPORT jstring JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSessionGetOption(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jstring key) {
    if (g_fns.session_get_option == nullptr) {
        return make_jstring(env, "");
    }
    return take_rust_string(env, g_fns.session_get_option(to_std_string(env, uuid).c_str(),
                                                          to_std_string(env, key).c_str()));
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSessionSetOption(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jstring key, jstring value) {
    if (g_fns.session_set_option == nullptr) {
        return -1;
    }
    return g_fns.session_set_option(to_std_string(env, uuid).c_str(),
                                    to_std_string(env, key).c_str(),
                                    to_std_string(env, value).c_str());
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSaveImageQuality(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jstring value) {
    if (g_fns.save_image_quality == nullptr) {
        return -1;
    }
    return g_fns.save_image_quality(to_std_string(env, uuid).c_str(),
                                    to_std_string(env, value).c_str());
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSaveCustomImageQuality(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jint quality) {
    if (g_fns.save_custom_image_quality == nullptr) {
        return -1;
    }
    return g_fns.save_custom_image_quality(to_std_string(env, uuid).c_str(), quality);
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeSetCustomFps(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jint fps) {
    if (g_fns.set_custom_fps == nullptr) {
        return -1;
    }
    return g_fns.set_custom_fps(to_std_string(env, uuid).c_str(), fps);
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeToggleOption(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jstring name) {
    if (g_fns.toggle_option == nullptr) {
        return -1;
    }
    return g_fns.toggle_option(to_std_string(env, uuid).c_str(),
                               to_std_string(env, name).c_str());
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeGetToggleOption(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jstring name) {
    if (g_fns.get_toggle_option == nullptr) {
        return -1;
    }
    return g_fns.get_toggle_option(to_std_string(env, uuid).c_str(),
                                   to_std_string(env, name).c_str());
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeUpdateSupportedDecodings(
    JNIEnv* env, jobject /*thiz*/, jstring uuid) {
    if (g_fns.update_supported_decodings == nullptr) {
        return -1;
    }
    return g_fns.update_supported_decodings(to_std_string(env, uuid).c_str());
}

JNIEXPORT jstring JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeAlternativeCodecs(
    JNIEnv* env, jobject /*thiz*/, jstring uuid) {
    if (g_fns.alternative_codecs == nullptr) {
        return make_jstring(env, "{}");
    }
    return take_rust_string(env, g_fns.alternative_codecs(to_std_string(env, uuid).c_str()));
}

JNIEXPORT jstring JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeProtoConnect(
    JNIEnv* env, jobject /*thiz*/, jstring configJson) {
    if (g_fns.proto_connect == nullptr) {
        return make_jstring(env, "");
    }
    return take_rust_string(env, g_fns.proto_connect(to_std_string(env, configJson).c_str()));
}

JNIEXPORT jint JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeProtoAction(
    JNIEnv* env, jobject /*thiz*/, jstring uuid, jstring actionJson) {
    if (g_fns.proto_action == nullptr) {
        return -1;
    }
    return g_fns.proto_action(to_std_string(env, uuid).c_str(),
                              to_std_string(env, actionJson).c_str());
}

JNIEXPORT jstring JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeLanScan(
    JNIEnv* env, jobject /*thiz*/, jstring scope) {
    if (g_fns.lan_scan == nullptr) {
        return make_jstring(env, "[]");
    }
    return take_rust_string(env, g_fns.lan_scan(to_std_string(env, scope).c_str()));
}

JNIEXPORT jstring JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeTailscaleDevices(
    JNIEnv* env, jobject /*thiz*/, jstring apiKey, jstring tailnet) {
    if (g_fns.tailscale_devices == nullptr) {
        return make_jstring(env, "{}");
    }
    return take_rust_string(env, g_fns.tailscale_devices(to_std_string(env, apiKey).c_str(),
                                                         to_std_string(env, tailnet).c_str()));
}

JNIEXPORT jstring JNICALL Java_com_miragedesk_app_bridge_MirageNative_nativeTailscaleTunnel(
    JNIEnv* env, jobject /*thiz*/, jstring action, jstring paramsJson) {
    if (g_fns.tailscale_tunnel == nullptr) {
        return make_jstring(env, "{}");
    }
    return take_rust_string(env, g_fns.tailscale_tunnel(to_std_string(env, action).c_str(),
                                                        to_std_string(env, paramsJson).c_str()));
}

}  // extern "C"
