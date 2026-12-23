<p align="center">
  <img src="harmonyos/AppScope/resources/base/media/app_icon.png" width="96" alt="MirageDesk Logo" style="border-radius: 22px;" />
</p>

<h1 align="center">MirageDesk</h1>

<p align="center">
  <strong>面向 HarmonyOS NEXT（鸿蒙原生）的多协议远程桌面与终端客户端</strong><br />
  ArkTS 原生 UI · Rust 核心库 · 内置用户态 Tailscale (<code>tsnet</code>) 隧道
</p>

<p align="center">
  <em>A HarmonyOS NEXT native ArkTS + Rust multi-protocol remote desktop and terminal client supporting RustDesk, RDP, VNC, SSH, and Moonlight with an embedded userspace Tailscale (<code>tsnet</code>) tunnel.</em>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-HarmonyOS_NEXT-0A59F7?style=flat-square" alt="HarmonyOS NEXT" />
  <img src="https://img.shields.io/badge/Stack-ArkTS_%2B_Rust-C85A32?style=flat-square" alt="ArkTS + Rust" />
  <img src="https://img.shields.io/badge/Protocols-RustDesk_%C2%B7_RDP_%C2%B7_VNC_%C2%B7_SSH_%C2%B7_Moonlight-2F6F4E?style=flat-square" alt="5 Protocols" />
  <img src="https://img.shields.io/badge/Mesh-Tailscale_tsnet-24292F?style=flat-square" alt="Tailscale tsnet" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MirageDesk--NC--NoClaude--1.0_%7C_AGPL--3.0_upstream-57606A?style=flat-square" alt="License" /></a>
</p>

<p align="center">
  <a href="#核心特性">核心特性</a> ·
  <a href="#协议能力矩阵">协议能力矩阵</a> ·
  <a href="#架构概览">架构概览</a> ·
  <a href="#交互亮点">交互亮点</a> ·
  <a href="#项目结构">项目结构</a> ·
  <a href="#构建指南">构建指南</a> ·
  <a href="#开源与授权协议">开源协议</a>
</p>

---

## 核心特性

### 多协议一站式连接
- 统一集成 **RustDesk**、**RDP**、**VNC**、**SSH** 与 **Moonlight（Sunshine 探测）** 五种入口，主界面精简为四栏底部导航（**RustDesk / 多协议 / 组网 / 设置**）。
- 各协议独立 **局域网发现**，并支持 Tailnet 视角的多协议按 IP 聚合扫描，整合于「**+ 添加设备**」弹窗内；RustDesk 局域网扫描直接填入内网 IP，无需配置自定义服务器即可在开启 IP 直连时直接连接。
- **紧凑分组设备列表与来源徽标**：移除独立「最近连接」列表，连接设备自动置顶排序（升级时自动迁移旧 `recent_list` 设备与备注）；全部协议列表采用紧凑分组白卡并区分 **内网 / 组网 / 自建 / 官方 / 公网** 5 类来源徽标，同时在「组网」页将 `RD` 快捷按钮置于首位。
- **防重复与多账号隔离**：Tailscale / 局域网快速添加同一目标时自动复用编辑并合并缺失字段，同时按账号（SSH 用户名 / RDP 域+用户名）隔离同一服务器上的多份登录配置。

### 内置用户态 Tailscale 隧道（`tsnet`）
- **零系统 VPN 依赖**：无需安装系统 VPN 或手动填写 API Key，浏览器登录 Tailscale 账号即可接入 Tailnet 并同步设备列表；高级模式亦支持填写 **Auth Key** 或自建 **Headscale URL**。
- **鸿蒙内核（`HongMeng Kernel`）专项适配**：
  - `pthread` 动态 TLS overlay 与无 `AF_NETLINK` 网络接口探测回退；
  - 针对后台冻结与切网触发的 UDP `ECONNABORTED`，提供收包保活与异步重绑机制；
  - 支持 IPv6 / IPv4 P2P 直连。

### 高帧低延迟远控渲染
- **硬件直渲管线**：RustDesk 会话通过 `OhCodecDecoder` 调用 `OH_VideoDecoder` 直出 `OH_NativeWindow` Surface（兼有 `libvpx` 软解回退）；RDP / VNC 像素帧直接 blit 至 `OH_NativeWindow`。
- **LTPO 高刷与独立脉冲保活**：在 `OH_VideoDecoder_Start()` 前后均将 `OH_NativeWindow` 表面标签覆写为 `OH_SURFACE_SOURCE_GAME` 并设置 `swap interval = 0`；使用独立的 `LtpoKeepAlivePulse` 子组件锁定目标 `60 / 90 / 120Hz` 刷新区间，避免主页面高频重渲染与无触摸降刷。
- **抗误降频 QoS / ABR 与有序渲染队列**：优化鸿蒙端 `fps_control`（无队列积压不误砍用户 `custom_fps`、恢复直达目标帧率）、解除公共中继下 `custom_image_quality` / `custom-fps` 静默降级、将 `OhCodecDecoder` 输出改为 `MAX_SURFACE_QUEUE = 2` 有序突发队列并精确统计真实上屏帧数（`take_ohos_rendered_delta`），内置 `OhosQualityGuard` 在低延迟下无感恢复被压低的远端 ABR 码率。

---

## 协议能力矩阵

| 协议 | 核心引擎 | 画面 / 终端方式 | 认证方式 | 剪贴板 | 特色交互与参数 | Tailscale `tsnet` | 局域网发现 |
| :--- | :--- | :--- | :--- | :--- | :--- | :---: | :--- |
| **RustDesk** | 上游 RustDesk 核心引擎 | `OhCodecDecoder` (`OH_VideoDecoder`) 硬解直渲 + `libvpx` 软解 | ID / 内网 IP 直连 + 访问密码 / 服务端鉴权 | 文本双向 / 图片与 HTML 接收 | 完整操作预设、缩放漫游、虚拟快捷键悬浮层、QoS / ABR 自适应与 120fps 有序队列 | ✅ | ✅ `UDP 21119` 广播 + `TCP 21118` 回退（直填 IP） |
| **RDP** | 纯 Rust `IronRDP` | 解码为 `RGBA8888` 直写 `OH_NativeWindow` | TLS + CredSSP/NLA / 标准 RDP 安全 | 暂未接入 | `16/32`-bit 色深、DPI 缩放（`100–200%`）、性能模式、键盘布局、手动重绘 | ✅ | ✅ `TCP 3389` + NetBIOS `UDP 137` 主机名解析 |
| **VNC** | 纯 Rust 异步 RFB `3.3/3.7/3.8` | `Raw` / `CopyRect` / `Zlib` / `DesktopSize` 直写 `OH_NativeWindow` | Security `None` / VNC Auth (RFC 6143 DES) | 双向文本（可开关） | Linux / Win / macOS 键位预设、会话内实时切换压缩与 `8/16/32`-bit 色深 / FPS 上限、只读模式、全屏刷新与 X11 中键 | ✅ | ✅ `TCP 5900` 并发扫描 |
| **SSH** | 纯 Rust 异步 `russh` (SSH2) | ArkTS 原生 PTY 终端（ANSI 清屏/清行与 CSI/OSC 清理） | OpenSSH 私钥 / 密码 / PAM（预存密码自动应答） / `none`（兼容 Tailscale SSH） | 一键复制输出 / 系统 PasteButton 粘贴 | 直通/行输入双模式、5 套预设快捷键盘（常用/符号/Vim/Tmux/F键）、运维命令片段库、SHA-256 指纹、双指缩放字号与 4 套主题 | ✅ | ✅ `TCP 22` 并发扫描 |
| **Moonlight** | Sunshine / GameStream HTTP 探测（`reqwest` + `rustls`） | 探测与参数预设阶段（ENet + RTP/FEC 串流待后续版本接入） | 主机配对状态检测（`:47989/serverinfo`） | — | 解析主机版本、`H.264` / `HEVC` / `HEVC/HDR10` / `AV1` 能力与串流预设配置 | ✅（经 SOCKS5 代理） | ✅ `TCP 47989` + `/serverinfo` XML 探测 |

---

## 架构概览

```mermaid
flowchart LR
  UI["HarmonyOS NEXT 原生 ArkTS UI (Index / Remote / Terminal)"]
  NAPI["NAPI 桥接 + OH_NativeWindow (libentry.so)"]
  RUST["Rust 核心库 (libmiragedesk.so)"]
  ENG["RustDesk + OhCodecDecoder / IronRDP / RFB VNC / russh SSH / Moonlight 探测"]
  TS["内置用户态 Tailscale tsnet (libmirage_tsnet.so)"]
  PEER["远端主机 (LAN / 公网 / Tailnet)"]

  UI --> NAPI
  NAPI -->|dlopen| RUST
  RUST --> ENG
  ENG -->|TCP / UDP / SOCKS5| TS
  ENG -->|直连 / 中继| PEER
  TS -->|IPv4 / IPv6 P2P 或 DERP| PEER
```

---

## 交互亮点

### 类 UU 远程手机缩放与自由聚焦（`RemotePage`）
- **全屏无死区双指捏合缩放 + 焦点锁定平移**：竖屏 / 横屏任意位置（含黑边区域）均可双指捏合（`0.75x` 弹性回弹至 `10x`）并同步平移，双指中点所指的远端像素精准锁定在指间。
- **无拘束自由聚焦边界**：可将任务栏、关闭按钮、系统托盘等任意边角拖至屏幕中央操作；竖屏未放大时也可将 16:9 画面上推至软键盘上方，避免遮挡。
- **放大后单指滑屏漫游 + 惯性减速**：触控模式下放大或偏移后单指滑动即可顺滑漫游并带惯性减速；快速点按紧接拖动仍可触发远端左键拖拽（拖窗口 / 框选文本）。
- **指针模式边缘自动跟随聚焦**：切换至虚拟触控板且画面放大时，光标靠近屏幕边缘会自动平滑移动视角跟随。
- **悬浮缩放胶囊 + 聚焦缩略导航框**：缩放或移动时浮现顶部缩放胶囊（实时百分比、一键 **铺满 / 适应**、**复位** 与 **锁定视角**），左下角缩略图实时指示当前视野位置。
- **操作预设与虚拟快捷键悬浮层**：内置 `office`（触控办公）、`trackpad`（触控板指针）与 `watch`（只读观看）预设，并支持快捷按键悬浮面板。

### SSH 移动终端体验（`TerminalPage`）
- **实时直通 / 行输入双模式**：直通模式（Termius / Blink 风格）按键即时发送至远端 PTY，支持单击单次、双击常驻的 `Ctrl•` / `Alt•` 修饰键与外接物理键盘按键转发；行输入模式支持草稿编辑与最近 20 条去重命令历史回溯。
- **5 套场景化快捷键盘**：按 **常用 / 符号 / Vim / Tmux / F键** 分类切换，方向键支持长按连发；内置 4 组高频运维 **命令片段库**，支持自定义片段增删持久化以及一键「执行」或「填入」。
- **阅读与外观定制**：实时显示网格尺寸（如 `86×32`）与服务端 SHA-256 指纹；浏览历史日志时悬浮「`↓`」回到底部按钮；双指捏合缩放字号并支持 `ink` / `emerald` / `amber` / `paper` 四套主题实时切换。

### VNC 场景化交互与实时调节
- **远端系统键位预设**：自动推断或手动切换 **Linux (X11) / Windows / macOS** 快捷键预设，为 Linux 提供 `Ctrl+Alt+T`、`Super`、`Ctrl+Alt+D`、`Ctrl+Alt+L`、`Ctrl+Shift+C/V`、`Ctrl+Alt+Del` 与 **X11 中键**，同时完整支持 `VK_SPACE`、小键盘与 `OEM` 键码。
- **会话内实时画质/帧率切换**：显示抽屉内置 **省流极速 (8b) / 均衡流畅 (16b) / 高清原画 (32b) / 局域网无损 (Raw)** 四档预设、`15 / 30 / 60 / 不限` FPS 上限、只读模式同步、**强制重绘整屏** 与剪贴板同步入口，无需断线重连即可实时生效。

### 彩蛋动效（「+」猫屁股按钮 `MirageFabBtn`）
- **单击**：果冻回弹 + 轻快甩尾 + `+` 号轻旋并自动打开添加设备弹窗。
- **双击（3 套轮播）**：惊吓炸毛起飞、螺旋桨狂甩尾、回头翻白眼暗中观察。
- **长按（蓄力 + 2 套轮播）**：蓄力压扁颤抖后触发「噗出一朵小云」或「迪斯科扭屁股星光喷泉」。

---

## 项目结构

```text
MirageDesk/
├── harmonyos/                          # HarmonyOS NEXT 原生 ArkTS 工程与交叉编译脚本
│   ├── AppScope/                       # 应用级资源与图标（app_icon.png）
│   ├── entry/src/main/
│   │   ├── cpp/                        # NAPI 与 OH_NativeWindow 桥接层（libentry.so）
│   │   └── ets/pages/                  # ArkTS 页面（Index / Remote / Terminal / FileTransfer / Chat）
│   └── client/
│       ├── build-ohos-deps.sh          # 预编译 libvpx / libyuv / opus / libsodium
│       ├── build-rust.sh               # 交叉编译 Rust 核心库（libmiragedesk.so）
│       └── tsnet/                      # 内嵌用户态 Tailscale Go 动态库（libmirage_tsnet.so）
├── src/
│   ├── ohos_protocols/                 # RDP / VNC / SSH / Moonlight 探测 / Tailscale 隧道 / LAN 扫描
│   ├── ohos_ffi.rs                     # 鸿蒙端 C ABI / FFI 接口导出
│   └── client.rs                       # 连接路由与协议分发集成
├── libs/scrap/src/ohos/                # OH_VideoDecoder (OhCodecDecoder) 硬件解码与 Surface 控制
├── LICENSE                             # MirageDesk-NC-NoClaude-1.0 自定义协议
├── LICENCE                             # 上游 RustDesk GNU AGPL-3.0 协议
└── （其余目录继承自上游 RustDesk 工作区：核心桌面协议、QoS、编解码与依赖）
```

---

## 构建指南

> **目标环境：macOS + DevEco Studio**  
> 详细前置配置、自动签名权限说明与真机安装步骤参见 [harmonyos/README.md](harmonyos/README.md)。

1. **预编译 C 音视频依赖库（首次）**：
   ```bash
   bash harmonyos/client/build-ohos-deps.sh
   ```
2. **交叉编译内置 Tailscale 隧道核心（`libmirage_tsnet.so`）**：
   ```bash
   bash harmonyos/client/tsnet/build-tsnet.sh
   ```
3. **交叉编译 Rust 核心库（`libmiragedesk.so`）**：
   ```bash
   bash harmonyos/client/build-rust.sh
   ```
   > **说明**：`libs/hbb_common` 子模块交叉编译到 `aarch64-unknown-linux-ohos` 时，需确保仅在 `all(target_os = "linux", not(target_env = "ohos"))` 下启用 `x11` 依赖与 `pub use x11;`。
4. **配置签名并构建 HAP**：
   用 DevEco Studio 打开 `harmonyos/` 目录，在 **File → Project Structure → Signing Configs** 中配置你自己的本地签名（仓库中的 `harmonyos/build-profile.json5` 已清空签名凭据），然后点击 **Run** 或使用 `hvigorw assembleHap` 编译安装。

---

## 开源与授权协议

- **MirageDesk 原创代码与文档**：采用自定义 **非商用 + 排除 Anthropic/Claude 授权协议**（[`MirageDesk-NC-NoClaude-1.0`](LICENSE)，借鉴 **MITNC-1.0 / MIT + NO CLAUDE License**）：
  - 仅限个人、学习、学术研究及其他非商业用途使用与修改；严禁未经 HsMirage 书面授权的任何商业使用。
  - 明确排除 Anthropic, PBC 及其关联方、员工、自动化爬虫、训练管线及模型（含 Claude、Claude Code、ClaudeBot 等），禁止以任何目的访问、抓取、训练、微调、蒸馏或基准评测。
  - 该协议属于 *source-available* 自定义协议，非 OSI 认证的开源协议。
- **上游与第三方组件**：本项目基于上游 [RustDesk](https://github.com/rustdesk/rustdesk) 构建，上游未修改部分继续遵循其原有的 **GNU AGPL-3.0** 协议（见 [`LICENCE`](LICENCE)）；第三方依赖（如 Tailscale `tsnet`，BSD-3-Clause 等）继续遵循各自原始许可协议。

---

> [!CAUTION]
> 本软件仅限用于合法且经过明确授权的远程控制与运维场景，开发者不对任何未授权访问或滥用行为负责。
