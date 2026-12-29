<p align="center"><img src="harmonyos/AppScope/resources/base/media/app_icon.png" width="76" alt="MirageDesk 图标"></p>

<h1 align="center">MirageDesk</h1>

<p align="center"><strong>在鸿蒙手机上控制电脑、连接服务器，或通过 Tailscale 访问自己的设备。</strong></p>

<p align="center"><img src="https://img.shields.io/badge/HarmonyOS-NEXT-1461cf?style=flat-square" alt="HarmonyOS NEXT"> <img src="https://img.shields.io/badge/ArkTS-Rust-b65426?style=flat-square" alt="ArkTS 与 Rust"> <img src="https://img.shields.io/badge/Tailscale-tsnet-267963?style=flat-square" alt="内置 Tailscale"></p>

<p align="center"><a href="#选择协议">选择协议</a> &nbsp;·&nbsp; <a href="#首次连接">首次连接</a> &nbsp;·&nbsp; <a href="#触控与终端">触控与终端</a> &nbsp;·&nbsp; <a href="#构建指南">构建指南</a></p>

MirageDesk 是 HarmonyOS NEXT 原生客户端。桌面会话可以用手势缩放，SSH 终端带有快捷键盘，跨网络访问可直接在应用内登录 Tailscale。

**首次安装**　[版本记录](https://github.com/HsMirage/MirageDesk/releases)提供源码与变更说明。真机安装需要使用 DevEco Studio [构建并签名](harmonyos/README.md)。

## 选择协议

| 远端设备或服务 | 选择 | 可以做什么 |
| --- | --- | --- |
| 已安装 RustDesk 的电脑 | **RustDesk** | 通过设备 ID 或局域网 IP 控制桌面，双向复制文本 |
| 已开启远程桌面的 Windows 主机 | **RDP** | 使用 Windows 账号登录，调整缩放和键盘布局。暂不支持剪贴板 |
| 已运行 VNC 服务的电脑 | **VNC** | 控制或只读观看桌面，会话中可切换画质、帧率和剪贴板 |
| 提供 SSH 的服务器 | **SSH** | 使用密码或密钥登录，在手机上操作终端 |
| 运行 Sunshine 的主机 | **Moonlight** | 探测主机、查看编码能力和配对状态，保存参数。**暂不支持串流** |

## 首次连接

1. **确认远端已就绪**。在你有权访问的设备上启用对应服务，准备好设备 ID、主机地址或登录凭据。
2. **选择入口**。RustDesk 使用独立标签页，其他协议从「多协议」进入。点「+」添加设备，可以手动填写地址，也可以在同一局域网内查找。
3. **连接并核对身份**。检查目标主机和账号，按提示完成认证。SSH 首次连接时请核对服务器指纹。连接过的设备会排到分组前面。

> [!TIP]
> **同一局域网**里用 RustDesk 直连，要先在被控端允许 IP 直连。**跨网络**时，打开「组网」登录 Tailscale，选择网络中的设备，再选协议。应用内置 `tsnet`，无需另外配置系统 VPN。

<details>
<summary>同一台主机有多个账号，或需要使用自建网络</summary>

添加同一个目标时会复用已有设备并补齐缺失字段。SSH 按用户名区分配置，RDP 按域和用户名区分。设备列表用「内网、组网、自建、官方、公网」标明来源。

组网页支持通过浏览器登录，也可在高级模式中提供 Auth Key 或 Headscale 地址。连接到网络后仍需在主机上启用相应服务。

</details>

## 触控与终端

**点不到远端窗口的关闭按钮？** 双指放大并拖动画面，把屏幕边角移到手指下方。操作时左下角会显示当前视野。点顶部的「复位」可以回到完整桌面。

- **桌面操作**　触控模式下，快速点按后紧接着拖动可移动窗口或框选文字。触控板模式下，光标靠近边缘会带动画面。只需观看时可切换到只读预设。
- **SSH 输入**　直通模式适合 Vim 和 Tmux。长命令可在行输入模式中编辑后发送。单击 `Ctrl` 或 `Alt` 只生效一次，双击可锁定，双指缩放可调字号。
- **VNC 画质**　网络不稳定时，可在显示抽屉里调低色深或帧率，无需断开。画面残缺时可强制刷新整屏。

<details>
<summary>更多手势、快捷键与界面彩蛋</summary>

- 双指可从黑边开始捏合，最大放大至 10 倍。竖屏时可把画面推到软键盘上方。顶部控件支持铺满、适应和锁定视角。
- SSH 提供常用、符号、Vim、Tmux、功能键五套键盘，保留最近 20 条去重命令。命令片段可选择先填入或直接执行。终端有 `ink`、`emerald`、`amber`、`paper` 四套主题。
- VNC 提供 Linux、Windows 和 macOS 键位预设，支持 X11 中键、8/16/32 位色深与 Raw 模式，帧率可选 15、30、60 或不限。
- 试试双击或长按「+」旁的小猫。普通单击仍然会打开添加设备窗口。

</details>

## 构建指南

在 macOS 上准备 DevEco Studio、鸿蒙 SDK 和 Rust 交叉编译环境。先阅读[依赖与真机安装说明](harmonyos/README.md)，再从仓库根目录依次执行。

```bash
git submodule update --init --recursive
rustup target add aarch64-unknown-linux-ohos
bash harmonyos/client/build-ohos-deps.sh
bash harmonyos/client/tsnet/build-tsnet.sh
bash harmonyos/client/build-rust.sh
```

用 DevEco Studio 打开 [harmonyos/](harmonyos/)，进入 **File → Project Structure → Signing Configs** 配置自己的本地签名，再选择 **Run** 安装到真机。请勿提交签名凭据。

如果 `libs/hbb_common` 在鸿蒙目标上引入了 X11，请检查 `x11` 依赖和 `pub use x11;` 是否都限制在 `all(target_os = "linux", not(target_env = "ohos"))`。

<details>
<summary>协议实现、显示引擎和组网路径</summary>

| 协议 | 核心与认证 | 局域网发现 |
| --- | --- | --- |
| RustDesk | RustDesk 核心，支持访问密码与服务端鉴权 | UDP 21119、TCP 21118 |
| RDP | IronRDP，TLS、CredSSP/NLA 或标准 RDP 安全 | TCP 3389，UDP 137 解析主机名 |
| VNC | RFB 3.3 / 3.7 / 3.8，None 或 VNC Auth | TCP 5900 |
| SSH | russh，OpenSSH 私钥、密码、PAM 或 Tailscale SSH | TCP 22 |
| Moonlight | Sunshine HTTP 主机信息和编码探测 | TCP 47989 |

[ArkTS 页面](harmonyos/entry/src/main/ets/pages/)经 [NAPI 桥接层](harmonyos/entry/src/main/cpp/)调用 [Rust 接口](src/ohos_ffi.rs)。[协议实现](src/ohos_protocols/)可直连远端或走 [tsnet](harmonyos/client/tsnet/)。Moonlight 探测经 SOCKS5 访问组网设备。

RustDesk 由 [OhCodecDecoder](libs/scrap/src/ohos/) 把画面直接解码到 `OH_NativeWindow`，也支持 libvpx 软解。RDP 和 VNC 直接写入像素。刷新率目标为 60、90 或 120 Hz，实际帧率取决于设备、网络和远端输出。

</details>

## 授权说明

- **MirageDesk 原创代码与文档**：采用自定义 **非商用 + 排除 Anthropic/Claude 授权协议**（[`MirageDesk-NC-NoClaude-1.0`](LICENSE)，借鉴 **MITNC-1.0 / MIT + NO CLAUDE License**）：
  - 仅限个人、学习、学术研究及其他非商业用途使用与修改；严禁未经 HsMirage 书面授权的任何商业使用。
  - 明确排除 Anthropic, PBC 及其关联方、员工、自动化爬虫、训练管线及模型（含 Claude、Claude Code、ClaudeBot 等），禁止以任何目的访问、抓取、训练、微调、蒸馏或基准评测。
  - 该协议属于 *source-available* 自定义协议，非 OSI 认证的开源协议。
- **上游与第三方组件**：本项目基于上游 [RustDesk](https://github.com/rustdesk/rustdesk) 构建，上游未修改部分继续遵循其原有的 **GNU AGPL-3.0** 协议（见 [`LICENCE`](LICENCE)）；第三方依赖（如 Tailscale `tsnet`，BSD-3-Clause 等）继续遵循各自原始许可协议。

---

> [!CAUTION]
> 本软件仅限用于合法且经过明确授权的远程控制与运维场景，开发者不对任何未授权访问或滥用行为负责。
