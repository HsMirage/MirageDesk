# MirageDesk Android 原生端

面向 Android（`arm64-v8a`，API 24+）的 MirageDesk 原生客户端，与 `harmonyos/` 并行维护，复用同一套 Rust 多协议核心（`src/ohos_protocols/`）、C ABI（`src/ohos_ffi.rs`）与内置用户态 Tailscale 隧道（`harmonyos/client/tsnet/`）。

## 目录结构

```text
android/
├── app/src/main/
│   ├── cpp/                         # JNI + ANativeWindow 直渲桥接（libmirage_jni.so）
│   ├── kotlin/com/miragedesk/app/
│   │   ├── bridge/MirageNative.kt   # JNI 封装与事件总线
│   │   ├── data/MirageStore.kt      # 本地设备配置、设置与 SSH 片段持久化
│   │   ├── model/Models.kt          # 数据模型
│   │   └── ui/                      # Jetpack Compose 页面（Main / Remote / Terminal / Files）
│   └── jniLibs/arm64-v8a/           # 构建脚本生成的 .so（已 gitignore）
└── scripts/
    ├── build-android-deps.sh        # 预编译 libsodium / opus / libyuv / libvpx
    ├── build-tsnet.sh               # 交叉编译 libmirage_tsnet.so（Go c-shared）
    └── build-rust.sh                # 交叉编译 libmiragedesk.so（feature: mirage_android）
```

## 前置依赖

- **JDK 17**（`JAVA_HOME`）
- **Android SDK**（`platforms;android-34`、`build-tools;34.0.0`、`ndk;27.2.12479018`、`cmake;3.22.1`）
- **Rust** + `rustup target add aarch64-linux-android`
- **Go 1.22+**（编译 `libmirage_tsnet.so`）

## 构建步骤

```bash
# 1. 预编译静态 C 音视频依赖库（首次或升级依赖时执行）
bash android/scripts/build-android-deps.sh

# 2. 交叉编译内置 Tailscale tsnet 动态库
bash android/scripts/build-tsnet.sh

# 3. 交叉编译 Rust 核心库（使用 --features mirage_android）
bash android/scripts/build-rust.sh

# 4. 使用 Gradle 构建 Debug APK
cd android && ./gradlew assembleDebug
```

输出产物：`android/app/build/outputs/apk/debug/app-debug.apk`。

## 当前说明

- Android 版支持通过 NDK `AMediaCodec` 进行 **H.264 / H.265 硬件解码直出 `ANativeWindow` Surface**（支持低延迟模式、输出格式裁剪通知、Surface 变更自动重建），并在不支持硬解时自动回退至 ByteBuffer 模式与 `libvpx` VP8/VP9 软解；RDP / VNC 像素帧直写 `ANativeWindow`。
- 被控端屏幕采集与输入注入在 Android 原生版中尚未接入。
- Moonlight 当前提供 Sunshine `:47989/serverinfo` 能力探测（与鸿蒙端一致）。
