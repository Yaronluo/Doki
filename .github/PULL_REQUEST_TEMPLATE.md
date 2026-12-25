## 改动说明 / Summary

<!-- 简述本 PR 解决的问题或新增的能力 -->

## 影响范围 / Scope

- [ ] Apple TV (`App/tvOS` / `App/TopShelf`)
- [ ] iPhone (`App/iOS` / `App/Widget`)
- [ ] Apple Silicon Mac (`App/macOS`)
- [ ] 共享内核 (`Packages/`)
- [ ] 服务端 / 脚本 / 文档 (`SyncServer/` / `scripts/` / `docs/`)

## 验证情况 / Verification

<!-- 请如实勾选实际跑过的验证层级，不虚报未验项 -->

- [ ] `python3 scripts/check-docs.py`（文档链接、隐私与零内置规则门禁）
- [ ] `python3 scripts/sync-opt-in-tests.py --check` & `git diff --check`
- [ ] 受影响 Swift 包主机单测（`swift test`）
- [ ] 对应端编译或定向测试（`mac-lane.sh` / `ios-lane.sh` / `tv-lane.sh`）
- [ ] Python 单测（`scripts/tests` / `SyncServer`）
- [ ] UI 改动已实际查看浅/深色及边界态截图（请在下方贴图）

## 截图预览（UI 改动必填） / Screenshots

<!-- 如有界面调整，请附浅/深色前后对比图，确保不含个人账号或敏感信息 -->

## 合规与工程红线自检 / Checklist

- [ ] 未手改 `Doki.xcodeproj/project.pbxproj`（工程改动均通过 `project.yml` + `xcodegen generate`）
- [ ] `Packages/` 非 UI 包未引入 `SwiftUI` / `UIKit` / `AppKit`
- [ ] 未提交任何真实 API Key、Token、Apple Team ID、个人域名/IP、Bangumi UID、设备 UDID 或真实片源站点规则
