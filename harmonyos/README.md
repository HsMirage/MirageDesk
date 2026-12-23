# MirageDesk 鸿蒙（HarmonyOS）手机端

原生 ArkTS 应用 + Rust 远程核心动态库的混合架构，去品牌化定制版本（包名 `com.miragedesk.ohos`，应用名 `MirageDesk`，原生核心库 `libmiragedesk.so`），完整兼容标准自建/公共远程桌面服务端与 PC 被控端。

## 核心交互特性（类 UU 远程手机缩放与自由聚焦）

- **全屏无死区双指缩放 + 焦点锁定平移**：在竖屏/横屏任意位置（含上下左右黑边区域）均可双指捏合（`0.75x` 弹性回弹至 `10x` 放大）并同步自由平移，双指中点所指的远端像素精准锁定在指间。
- **无拘束自由聚焦边界**：可将远端桌面的任意边角（如任务栏、窗口关闭按钮、系统托盘）自由拖至手机屏幕正中央操作；未放大时也可在竖屏将 16:9 画面自由上推至软键盘上方，不被遮挡。
- **放大后单指滑屏漫游 + 惯性滑动**：触控模式下画面放大或偏移后，单指滑动即可顺滑漫游视野并带惯性减速；快速点按后紧接拖动仍可触发远端左键拖拽（拖窗口/框选文本）。
- **指针模式边缘自动跟随聚焦**：切换至虚拟触控板（指针模式）且画面放大时，单指移动光标靠近手机屏幕边缘会自动平滑移动视角跟随光标。
- **悬浮缩放胶囊 + 聚焦缩略导航框**：缩放或移动视角时自动浮现顶部缩放胶囊，支持实时百分比显示、一键 **铺满 / 适应**、一键 **复位** 及 **锁定视角**；拖拽/捏合时左下角显示聚焦缩略图，实时呈现当前视野在整个远端桌面中的位置。

## 构建步骤（macOS + DevEco Studio）

### 1. 安装前置工具

1. 安装华为 **DevEco Studio**（macOS ARM64 / Intel 版本），打开一次完成 SDK 初始化（默认位于 `/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony`）。
2. 添加 Rust 鸿蒙交叉编译目标（一次性）：
   ```bash
   rustup target add aarch64-unknown-linux-ohos
   ```

### 2. 预编译 C 音视频依赖库（首次约 15–30 分钟）

```bash
bash harmonyos/client/build-ohos-deps.sh
```

脚本会自动探测 macOS 上的 DevEco Studio / OHOS SDK，并编译 `libvpx`、`libyuv`、`opus`、`libsodium` 到 `harmonyos/client/deps/`。

### 3. 交叉编译 Rust 核心为 `libmiragedesk.so`

```bash
bash harmonyos/client/build-rust.sh
```

产物自动输出至：
- `harmonyos/client/out/aarch64-ohos/libmiragedesk.so`
- `harmonyos/entry/libs/arm64-v8a/libmiragedesk.so`

### 4. 在 DevEco Studio 中签名并安装到鸿蒙手机

1. 用 DevEco Studio 打开 `harmonyos/` 目录。
2. 如安装的 DevEco Studio SDK 版本与 `harmonyos/build-profile.json5` 中的 `compileSdkVersion`（当前 `26.0.0`）不同，按 IDE 提示一键同步即可。
3. USB 连接鸿蒙手机并开启开发者模式，在 **File → Project Structure → Signing Configs** 勾选 **Automatically generate signature** 登录华为账号自动生成真机调试签名。
4. 点击 **Run** 即可编译、签名并安装到手机。

> **个人手机自动签名权限提示**：
> `harmonyos/entry/src/main/module.json5` 中为了兼容 PC/2in1 被控端声明了三项受限 ACL 权限（`READ_PASTEBOARD`、`CUSTOM_SCREEN_RECORDING`、`CONTROL_DEVICE`）。如果个人手机使用自动签名安装时提示 `9568289 install failed due to grant request permissions failed`，直接从 `module.json5` 的 `requestPermissions` 中删除这三项即可（不影响手机主控电脑、手势缩放、剪贴板粘贴发送、语音通话与文件传输的全部功能）。

## 命令行安装 / 重启

```bash
bash harmonyos/run.sh
bash harmonyos/run.sh --no-install
```
