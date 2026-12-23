# MirageDesk

面向 **HarmonyOS NEXT（鸿蒙原生）** 的多协议远程桌面与终端客户端（ArkTS 原生 UI + Rust 核心库 + 内置用户态 Tailscale `tsnet` 隧道）。

> *MirageDesk is a HarmonyOS NEXT native ArkTS + Rust multi-protocol remote desktop and terminal client supporting RustDesk, RDP, VNC, SSH, and Moonlight with an embedded userspace Tailscale (`tsnet`) tunnel.*

---

## 核心特性

- **多协议一站式连接**：统一集成 **RustDesk**、**RDP**、**VNC**、**SSH**、**Moonlight**，主界面精简为四栏底部导航（RustDesk / 多协议 / 组网 / 设置）。
- **内置用户态 Tailscale 隧道（`tsnet`）**：
  - 无需安装系统 VPN 或手动填写 API Key，浏览器登录 Tailscale 账号即可接入 Tailnet 并同步设备列表（亦支持高级模式填写 Auth Key 或自建 Headscale URL）。
  - 针对鸿蒙内核（`HongMeng Kernel`）适配：`pthread` 动态 TLS overlay、无 `AF_NETLINK` 接口探测回退、以及应对后台冻结/切网触发 UDP `ECONNABORTED` 的收包保活与异步重绑（支持 IPv6/IPv4 P2P 直连）。
- **流畅远控交互**：全屏无死区双指捏合缩放（`0.75x–10x`）、焦点锁定自由平移、放大后单指滑屏漫游与惯性减速、虚拟触控板边缘自动跟随、悬浮缩放胶囊与缩略导航框。
- **局域网发现**：各协议独立局域网扫描，整合于「+ 添加设备」弹窗内。

## 项目结构

- `harmonyos/`：HarmonyOS NEXT 原生 ArkTS 工程（`entry/`）及交叉编译脚本（`client/`）。
  - `harmonyos/client/tsnet/`：内嵌用户态 Tailscale Go 动态库（`libmirage_tsnet.so`）源码与编译脚本。
- `src/ohos_protocols/`：RDP / VNC / SSH / Moonlight / Tailscale 隧道胶水与局域网扫描 Rust 模块。
- `src/ohos_ffi.rs`、`src/client.rs`：鸿蒙端 FFI 接口与连接路由集成。
- 其余目录继承自上游 RustDesk 工作区（核心桌面协议、编解码与依赖）。

## 构建指南（macOS + DevEco Studio）

详细步骤参见 [harmonyos/README.md](harmonyos/README.md)。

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
   > 说明：`libs/hbb_common` 子模块交叉编译到 `aarch64-unknown-linux-ohos` 时，需确保仅在 `all(target_os = "linux", not(target_env = "ohos"))` 下启用 `x11` 依赖与 `pub use x11;`。
4. **配置签名并构建 HAP**：
   用 DevEco Studio 打开 `harmonyos/` 目录，在 **File → Project Structure → Signing Configs** 中配置你自己的本地签名（仓库中的 `harmonyos/build-profile.json5` 已清空签名凭据），然后点击 **Run** 或使用 `hvigorw assembleHap` 编译安装。

## 开源与授权协议

- **MirageDesk 原创代码与文档**：采用自定义 **非商用 + 排除 Anthropic/Claude 授权协议**（[`MirageDesk-NC-NoClaude-1.0`](LICENSE)，借鉴 **MITNC-1.0 / MIT + NO CLAUDE License**）：
  - 仅限个人、学习、学术研究及其他非商业用途使用与修改；严禁未经 HsMirage 书面授权的任何商业使用。
  - 明确排除 Anthropic, PBC 及其关联方、员工、自动化爬虫、训练管线及模型（含 Claude、Claude Code、ClaudeBot 等），禁止以任何目的访问、抓取、训练、微调、蒸馏或基准评测。
  - 该协议属于 *source-available* 自定义协议，非 OSI 认证的开源协议。
- **上游与第三方组件**：本项目基于上游 [RustDesk](https://github.com/rustdesk/rustdesk) 构建，上游未修改部分继续遵循其原有的 **GNU AGPL-3.0** 协议（见 [`LICENCE`](LICENCE)）；第三方依赖（如 Tailscale `tsnet`，BSD-3-Clause 等）继续遵循各自原始许可协议。

---

> [!Caution]
> 本软件仅限用于合法且经过明确授权的远程控制与运维场景，开发者不对任何未授权访问或滥用行为负责。
