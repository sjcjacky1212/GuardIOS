# Mac 环境检查与接手记录（2026-12-21）

> 本文件由接手 agent 生成；**结论先行**：代码/工程定义可推进的部分已全部验证，
> 剩余 2 件必须人手：① 装 Xcode 16.4（需登录 Apple ID）；② 真机签名与 §4 联调。
>
> **最新状态（2026-12-21 晚，第 10 轮之后）**：GitHub main = `ee08bf1`（CI run **50672200797 success**；前序 `933ff58` / `968a733` / `c4475e1` / `3e8cbf4` 等均 success）。本地 `tools/check_project.py` = **PASS 97 / FAIL 0 / WARN 3**；`GuardCore/Scripts/run_smoke.sh` = 34 条断言 ALL OK；`swiftc -parse` 19 文件 OK；`scripts/mac/verify_all.sh` 全绿。**Xcode 仍未安装（`/Applications/Xcode*.app` 不存在、无 `iphoneos` SDK）、真机未签名 / 未联调**——仍待用户装 Xcode 16.4。各轮修复记录见 `docs/MAC_CHANGES_2026-12-21.md`、`docs/AUDIT_2026-12-21.md`（第 1–6 轮审计）；首跑步骤见 `docs/REAL_DEVICE_TEST_PLAN.md`。下文 §1–§6 为 2026-12-21 首轮环境记录，其中数字为当时值（当前值见本段）。

## 1. 本机环境快照

| 项 | 结果 |
|---|---|
| OS | macOS 15.8.4 (24H326) Intel x86_64 |
| Command Line Tools | ✅ `/Library/Developer/CommandLineTools`（Swift 6.1.2，macOS SDK 15） |
| Xcode | ❌ `/Applications/Xcode*.app` 不存在；`xcodebuild` 报 *requires Xcode*；无 `iphoneos` SDK |
| XcodeGen | ✅ 2.49.1 `/usr/local/bin/xcodegen`，`xcodegen generate --spec project.yml` 成功（4 scheme、4 target、本地 SwiftPM 包 GuardCore 已引用） |
| Homebrew | ❌ 未安装（暂不需要，后续装 Xcode 也不需要 brew） |
| Python | 3.9.6（系统自带；`tools/check_project.py` 需 PyYAML，已用临时目录 `PYTHONPATH` 跑通，未装进系统） |
| `swift test` | ❌ 失败于 `no such module 'XCTest'`（CLT 不带 XCTest）；`swift build --target GuardCore` ✅ 通过；`swiftc -parse` 19 个文件 ✅ 0 错 |
| tshark / mitmdump | ❌ 均未安装（W1 抓包工具链缺，见 §4） |

## 2. `tools/check_project.py` 结果

**当时（首轮）：PASS 95 / FAIL 0 / WARN 5；当前（第 10 轮后）：PASS 97 / FAIL 0 / WARN 3**（本机 CLT + 临时 PyYAML）。

本轮对脚本/工程的调整（含 Windows lead 的指示）：

1. **ShieldActionExtension.swift 删除 `import FamilyControls`**（lead 最终更正：经查 Apple 文档 `managedsettings/applicationtoken` 200、`familycontrols/applicationtoken` 404 → ApplicationToken/ActivityCategoryToken/WebDomainToken 属 **ManagedSettings** 模块；该文件已 import ManagedSettings + ManagedSettingsUI，token 类型可见）。脚本规则保留为 **FAIL** 检查「ShieldExt 不应 import FamilyControls」，并新增一条校验「ShieldActionExtension.swift 未 import FamilyControls 且通过 excludes 未编入 ShieldExt」。
2. **`project.yml` 的 ShieldExt.sources 用 `excludes: [ShieldActionExtension.swift]`**：该文件不挂 NSExtension（Info.plist 只声明 ShieldConfigurationExtension），不编进 ShieldExt；脚本的 sources 解析支持 excludes（分析时跳过）；`xcodegen generate` 后 pbxproj 中 ShieldExt Sources 只有 ShieldConfigurationExtension.swift。
3. **`tools/check_project.py` 兼容 `buildPhase: resources`**（lead 指示，a2c61fe 已合入 main）：`res_entries` 识别 sources 中 `buildPhase: resources` 的条目；sources 检查跳过资源条目——否则会对已合入的 project.yml 误报 2 个 FAIL。
4. 其余：`docs/API_NOTES.md` 修正 ShieldActionDelegate 参数类型（Token 类型）与 `.onChange(of:)` 旧签名说明；`GuardIOS/Tunnel/TunnelProvider.swift` 两处 JSON 数字读取改 `NSNumber.doubleValue` 以兼容整数。

> CI 状态：当时为 `8442690` / `a2c61fe` / `8573cfd` 均 success；**最新为 `ee08bf1`（run 50672200797 success）**——见顶部「最新状态」。

## 3. 当前工作区状态（本轮改动，未提交；由 Windows lead 负责 push）

```
 M .gitignore                                  （追加 scripts/mac/verify_all.log 忽略）
 M GuardIOS/App/AppModel.swift                 （每日日程 intervalEnd 23:59 → 00:00，Apple 全天写法）
 M GuardIOS/App/ContentView.swift              （配额 Stepper step 5 → 1，可设 2 分钟等非 5 倍数）
 M GuardIOS/Tunnel/TunnelProvider.swift        （JSON 数字改 NSNumber.doubleValue 两处）
 M docs/API_NOTES.md                           （ShieldActionDelegate 参数类型 / onChange 说明 / 日程 00:00）
 M HANDOFF_MAC.md                              （日程描述 00:00–00:00 全天）
 M README.md                                   （同上）
 M project.yml                                 （ShieldExt excludes ShieldActionExtension.swift；主 App 加 networkextension entitlement）
 M tools/check_project.py                      （buildPhase resources 兼容；excludes 生效；ShieldExt 不应 import FamilyControls 规则保持 FAIL——最终版已删 ShieldActionExtension.swift 的 import FamilyControls）
?? GuardCore/Scripts/                          （smoke_core_logic.swift + run_smoke.sh；当前 34 条断言）
?? MAC_PREP_REPORT.md
?? docs/APPLE_DEVELOPER_SETUP.md
?? docs/MAC_CHECKLIST_MAP.md
?? scripts/mac/                                 （xcode_setup_after_install.sh / xcode_ready_check.sh / verify_all.sh；verify_all.log 已 gitignore）
```

**已按审计结果修复（2026-12-21 第二轮）：**
- 主 App 加 `com.apple.developer.networking.networkextension = [packet-tunnel-provider]` entitlements（Apple 文档：`NETunnelProviderManager` 需要该 entitlement；否则首次开启隧道 `saveToPreferences` 会报 NEVPNError）。`docs/APPLE_DEVELOPER_SETUP.md` 已同步后台 App ID Capability。
- 日程 `intervalEnd` 改为 00:00（全天，repeats=true；避免 23:59:00–23:59:59 空档导致次日 `intervalDidStart` 不触发）。
- 配额 Stepper `step: 1`（原来 step 5 无法按 §4 设 2 分钟/8 分钟）。
- ShieldExt 不再编译未挂载的 ShieldActionExtension.swift（excludes）。

**仍未提交、未 push** —— 按「push 先问」与 lead 指示，由 Windows lead 负责 push。

## 4. 已知缺口（到 Xcode 装好后才会暴露/解决）

- `swift test`（GuardCore 54 单测）需 Xcode 安装后的工具链（XCTest 在 Xcode 里）。
- `xcodebuild` 无签名编译、scheme 列表 → 见 `scripts/mac/xcode_ready_check.sh`（一条命令把 CI 的 build job 在本地复现）。
- W1 抓包：tshark / mitmdump 未装；按 HANDOFF 设计 W1 本来就在 Windows 侧做，这里只记录缺口。
- 真机签名、Apple Developer 后台（4 个 App ID + App Group + Capability）全部未做（§2 前提）。

## 5. Xcode 装好后「我先做」的 5 步

```bash
# 0) 用户装好 Xcode 16.4（唯一必须人手的步骤，详见下）
sudo xcodebuild -license accept
sudo xcodebuild -runFirstLaunch
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer

# 1) 一键复现 CI 编译 + 单测
bash scripts/mac/xcode_ready_check.sh

# 2) 若编译报错：改源码 → 再跑 1) → 让用户决定是否 push（CI 自动验证）
# 3) 生成签名工程：把 DEVELOPMENT_TEAM 填进 project.yml 或 Xcode 里选 Team → xcodegen generate
# 4) open GuardIOS.xcodeproj → 4 个 target 选 Team、核对 Capability → 连 iPhone Run
# 5) 按 HANDOFF_MAC.md §4 逐项过 10 项联调清单
```

### Xcode 16.4 安装（必须人工）

Xcode 只从 Apple 分发、**需要 Apple ID 登录**，命令行无法自动完成：

1. 打开浏览器 → https://developer.apple.com/download/all/ → 用 Apple ID 登录（免费账号即可，装 Xcode 不需要付费开发者）；
2. 搜索「Xcode 16.4」→ 下载 `Xcode_16.4.xip`（约 3–4 GB；Intel Mac 上限版本即 16.4）；
3. 双击解压到 `/Applications/Xcode.app`（或用 `xip -x Xcode_16.4.xip`）；
4. 执行上面 0) 的三条命令。
   - 若 App Store 里能搜到 Xcode 直接点「安装」也可（会要求 Apple ID）。

> 注：免费 Apple ID 能装 Xcode，但**真机签名 Family Controls / Network Extension 需要付费 Apple Developer Program（$99/年）**，见 HANDOFF_MAC.md §2。

## 6. 本轮新增文件

- `MAC_PREP_REPORT.md`（本文件）
- `scripts/mac/xcode_ready_check.sh`（与 CI 同款的无签名编译 + swift test）
- `scripts/mac/xcode_setup_after_install.sh`（Xcode 装好后一条命令：检查/生成/编译/单测，可 `--with-team <TeamID>` 写 Team、`--open` 打开 Xcode）
- `scripts/mac/verify_all.sh`（本地全量校验；CLT 环境也能跑，日志 `scripts/mac/verify_all.log`）
- `GuardCore/Scripts/smoke_core_logic.swift` + `run_smoke.sh`（不依赖 XCTest 的核心逻辑冒烟，当前 34 条断言，本机 CLT 已跑通）
- 本轮验证（首轮）：`bash scripts/mac/verify_all.sh` 全绿（check_project 当时 PASS 95/FAIL 0、xcodegen 生成、冒烟、19 个 Swift 文件 `swiftc -parse` 通过）；当前为 PASS 97/FAIL 0/WARN 3、34 断言、verify_all 全绿；`swift test` 与 `xcodebuild` 仍需 Xcode。
- `docs/MAC_CHECKLIST_MAP.md` 已补充：Stepper 可设任意整数、日程 00:00–00:00、主 App NetworkExtension entitlement 等审计发现的注意事项。
- `docs/APPLE_DEVELOPER_SETUP.md`（Apple Developer 后台 4 个 App ID + App Group + Capability 逐项清单与常见签名报错对照）
- `docs/MAC_CHECKLIST_MAP.md`（HANDOFF_MAC §4 的 10 项联调 → App 内入口 / App Group key / 预期 / Console 关键字）