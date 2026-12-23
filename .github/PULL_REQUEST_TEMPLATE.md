## 背景与改动说明

<!-- 简述问题现场、根因或需求背景，以及核心改法。若本次 PR 触发正式发版，此正文将自动作为 GitHub Release 说明。 -->

-

## 影响范围与取舍

<!-- 如有兼容性变更、配置项调整或已知局限，请写明；无则可删除此节。 -->

-

## 验证

- [ ] CI `check` 通过（`app.json5` 版本合法、`string.json` 中英文对称、无签名凭据或构建产物入库、脚本语法检查）
- [ ] Rust 有改动时已跑 `bash harmonyos/client/build-rust.sh --check` / 相关单测
- [ ] ArkTS / HarmonyOS 有改动时已完成签名打包与真机验证

## 发版确认

<!-- 触发正式发版只需在本 PR 中同步递增 `harmonyos/AppScope/app.json5` 的 `versionName` 与 `versionCode`，合并到 `main` 后将自动创建 `v<versionName>` tag 并生成 GitHub Release。 -->

- [ ] 仅合入代码，不发版（未修改版本号）
- [ ] 本次合入后自动发版：已同步更新 `harmonyos/AppScope/app.json5` 的 `versionName` 与 `versionCode`
