# Mac 侧改动摘要（2026-12-21，供 Windows lead 审阅/推送）

> 本文件汇总 Mac 侧这一轮对仓库的改动、原因、验证结果与待办。
> 由 Mac 侧 agent 生成；未 push（按 lead 指示由 Windows 侧负责 push）。
> 运行环境：macOS 15.8.4 Intel x86_64，Command Line Tools（无 Xcode），XcodeGen 2.49.1。

## 1. 按指令执行的改动（lead 指示）

| 文件 | 改动 | 原因 |
|---|---|---|
| `GuardIOS/Shield/ShieldActionExtension.swift` | **删除** `import FamilyControls`（最终版） | lead 更正：Apple 文档 `managedsettings/applicationtoken` 200、`familycontrols/applicationtoken` 404 → ApplicationToken/ActivityCategoryToken/WebDomainToken 属 **ManagedSettings** 模块；该文件已 import ManagedSettings + ManagedSettingsUI |
| `project.yml`（ShieldExt） | `sources: - path: GuardIOS/Shield` 增加 `excludes: [ShieldActionExtension.swift]` | 该文件不挂 NSExtension（Info.plist 只声明 ShieldConfigurationExtension），不编进 ShieldExt；ShieldExt 无 family-controls entitlement |
| `tools/check_project.py` | 保留 **FAIL** 规则「ShieldExt 不应 import FamilyControls」；新增校验「ShieldActionExtension.swift 未 import FamilyControls 且未编入 ShieldExt」；sources 解析支持 `excludes` | 同上 |
| `tools/check_project.py` | 识别 `sources + buildPhase: resources`（`res_entries` 收录、sources 检查跳过资源条目） | lead：`buildPhase: resources` 写法已合入 main（a2c61fe/8442690），原脚本会对它误报 2 个 FAIL |
| `docs/API_NOTES.md` | 修正 `ShieldActionDelegate.handle` 参数类型为 `ApplicationToken/ActivityCategoryToken/WebDomainToken`；修正 `.onChange(of:)` 说明（旧单参签名 iOS 14+ 可用） | 审计发现文档与代码不一致 |
| `.gitignore` | 忽略 `scripts/mac/verify_all.log` | 日志不入库 |

## 2. 按审计结果修复（非 lead 指令，供审阅）

| 文件 | 改动 | 原因/证据 |
|---|---|---|
| `project.yml`（GuardIOS entitlements） | 主 App 增加 `com.apple.developer.networking.networkextension: [packet-tunnel-provider]` | Apple 文档（NETunnelProviderManager）：`com.apple.developer.networking.networkextension entitlement is required to use the NETunnelProviderManager class`；否则主 App 首次 `saveToPreferences` 会失败，第 7/8 项联调必挂 |
| `GuardIOS/App/AppModel.swift` | 每日日程 `intervalEnd` 从 23:59 改为 00:00（repeats=true，全天） | 23:59 会在 23:59:00–23:59:59 留空档，`intervalDidStart`（日重置/解锁唯一入口）可能不触发；Apple 全天写法是 00:00→00:00 |
| `GuardIOS/App/ContentView.swift` | 配额 Stepper `step: 5` → `step: 1` | 原 step 5 从默认 40 只能到 40/35/30/…，HANDOFF_MAC §4 第 3/6 项要求的 2 分钟/8 分钟设不了 |
| `GuardIOS/Tunnel/TunnelProvider.swift` | 两处 JSON 数字读取 `as? Double` → `(as? NSNumber)?.doubleValue` | 兼容 JSON 里的整数值（如 0）被解析成 NSNumber 的情况 |
| `HANDOFF_MAC.md` / `README.md` / `docs/API_NOTES.md` | 日程描述改为 00:00–00:00 全天；主 App Capability 增加 Network Extensions → Packet Tunnel | 与代码/按审计结果同步 |

## 3. 新增文件（未跟踪，供审阅）

- `MAC_PREP_REPORT.md`：环境检查、校验结果与接手记录
- `docs/APPLE_DEVELOPER_SETUP.md`：Apple Developer 后台 4 个 App ID / App Group / Capability 清单 + 常见签名报错对照
- `docs/MAC_CHECKLIST_MAP.md`：HANDOFF_MAC §4 十项联调 → 入口 / App Group key / 预期 / Console 关键字 + 第二轮审计补充
- `scripts/mac/xcode_ready_check.sh`：Xcode 装好后一键复现 CI（生成 + `xcodebuild -list` + 无签名编译 + `swift test`）
- `scripts/mac/xcode_setup_after_install.sh`：Xcode 装好后的完整脚本（可 `--with-team <TeamID>` 写 `DEVELOPMENT_TEAM`、`--open` 打开 Xcode）
- `scripts/mac/verify_all.sh`：本地全量校验（CLT 环境可跑；Xcode 存在时追加 xcodebuild/swift test）
- `GuardCore/Scripts/smoke_core_logic.swift` + `run_smoke.sh`：不依赖 XCTest 的 30 项核心逻辑冒烟

## 4. 验证结果（本机，2026-12-21）

| 检查 | 结果 |
|---|---|
| `tools/check_project.py`（HEAD 原版）| PASS 93 / FAIL 1 / WARN 5（唯一 FAIL 是 ShieldAction import FamilyControls） |
| `tools/check_project.py`（本轮后）| **PASS 95 / FAIL 0 / WARN 5** |
| `xcodegen generate --spec project.yml` | ✅ 4 target/4 scheme；ShieldExt Sources 仅 `ShieldConfigurationExtension.swift`；`finder_domains.json in Resources`；主 App entitlements 含 networkextension |
| `swiftc -parse`（19 个 Swift 文件）| ✅ 0 错 |
| `GuardCore` `swift build --target GuardCore` | ✅ 通过 |
| `GuardCore/Scripts/run_smoke.sh` | ✅ 30 项断言全过（QuotaEngine、80% 边界、ActiveMinuteBucket、DomainMatcher、PushPayload、ConfigStore 版本、config 与 defaultConfig 一致） |
| `swift test`（54 单测）| ⏳ 需 Xcode（CLT 无 XCTest） |
| `xcodebuild` 无签名编译 | ⏳ 需 Xcode 16.4 |
| GitHub Actions | 最新 `8442690` / `a2c61fe` / `8573cfd` 均 success（本机 curl 查询） |

## 5. 未做 / 待真机

- 真机签名、安装、HANDOFF_MAC §4 十项联调（需 Xcode + Apple Developer 账号 + iPhone）。
- Xcode 16.4 需用户登录 Apple ID 下载（App Store / developer.apple.com），见 `MAC_PREP_REPORT.md` §5。
- W1 抓包工具（tshark/mitmdump）未装；按 HANDOFF 设计 W1 在 Windows 侧做。
- `ledger` 并发读-改-写竞争、`finder_domains.json` 未校准、`tunnel_enabled` 只是期望值等已知设计限制（见 README §8 / 审计报告），本轮未改。
---

## 第二轮（真机首跑审视，2026-12-21 晚）

lead 已将第一轮改动提交为 `b51f38d`（GitHub Actions run 50661488678 success）；本机未 fetch（会挂）。

新增：
- `docs/REAL_DEVICE_TEST_PLAN.md`：HANDOFF_MAC §4 十项联调的可执行版（操作 / 预期 App Group 值 / Console 关键字 / 通过判据 / 阻塞标记）。

审视后修复（高置信度、影响真机首跑）：
1. `GuardIOS/App/AppModel.swift` — `registerMonitoring()` 串行化（尾随任务链），避免启动时 `.task` 与 `ControlTabView.onAppear` 并发 `stopMonitoring()/startMonitoring()` 交错导致监控被清掉；`quotaEditingEnded` 的重新注册加 500ms 防抖（Stepper step=1 时拖动会触发几十次 `onChange`）。
2. `GuardIOS/App/GuardIOSApp.swift` — `.task` 在 `bootstrapTunnel()` 后补调一次 `model.onSceneActive()`：首次启动时系统可能在 `appDelegate.model` 注入前就调了 `applicationDidBecomeActive`（`model` 为 nil），那次前台刷新（账本/事件/补报推送）会丢失。
3. （上一轮已合入 b51f38d 的）ShieldExt excludes、主 App networkextension entitlement、日程 00:00–00:00、Stepper step=1 保持。

审视中已核查、确认不是 bug 的点：
- `TunnelProvider.handleDNSQuery` 的 `blockedUntil` 分支只对 2 分钟内被封过的域名生效（`blockedUntil` 只为被拦域名写入）。
- `PushSender.send` 的完成回调在 `.main` 队列（`group.notify(queue: .main)`）。
- `ShieldActionExtension.swift` 的三个 Token 类型属 ManagedSettings（`managedsettings/applicationtoken` 200 / `familycontrols/applicationtoken` 404），已 import ManagedSettings；脚本规则为 FAIL。
- `NEDNSSettings(servers:)` + `matchDomains = [""]`（没有 serverAddresses 属性）。

验证：`tools/check_project.py` PASS 95 / FAIL 0 / WARN 5；`xcodegen generate` OK；`swiftc -parse` 19 文件 OK；`GuardCore/Scripts/run_smoke.sh` ALL OK。

---

## 第三轮（02:43 之后，仍在未装 Xcode 的 Mac 上做的事）

lead 已在 Windows 提交本轮此前内容为 `2e81d99`（push 因网络波动暂未成功；本机无该对象、未 fetch）。

改动：
1. `GuardIOS/App/AppModel.swift` — `registerMonitoring()` 的任务链读写移到 `MainActor.run`（该类非 @MainActor，避免 `monitoringRegistrationTask` 跨线程竞态）；`scheduleMonitoringRefresh()` 的防抖任务也在 `@MainActor` 上创建。
2. `GuardIOS/App/AppModel.swift` — **首次安装未授权时的误导性红字**：`monitoringError` 只在 `.denied`（拒绝/撤销）时提示；`selectionWarning`（「授权未通过：已选的应用凭证可能已失效…」）也只在 `.denied` 时提示，`.notDetermined`（从未授权）不提示（`init` 与 `refreshAuthorizationStatus` 两处同步）。
3. `scripts/mac/verify_all.sh` — 新增 `swiftc -parse` 步骤与生成工程核对（ShieldExt 是否排除 ShieldActionExtension、主 App entitlements 是否含 networkextension）。
4. `docs/REAL_DEVICE_TEST_PLAN.md` — 附 E：Mac 上可先做的 W1 工具自测（`make_demo_samples.py` + `diff_domains.py` 已实测通过）与 G0 AdGuard 预验证步骤。

验证：`scripts/mac/verify_all.sh` 全绿；`check_project.py` PASS 95 / FAIL 0 / WARN 5；`swiftc -parse` 19 文件 OK；`GuardCore/Scripts/run_smoke.sh` ALL OK；W1 demo 自测产出 4 个候选域名。

---

## 第四轮（02:49 lead 10 条 + 任务 B）

- 详见 `docs/AUDIT_2026-12-21.md`（10 条结论、文件:行、核对理由）。
- 修改：`GuardIOS/Monitor/DeviceActivityMonitorExtension.swift`、`GuardIOS/Tunnel/TunnelProvider.swift`、`GuardIOS/App/AppModel.swift`、`docs/REAL_DEVICE_TEST_PLAN.md`、`README.md`；新增 `docs/AUDIT_2026-12-21.md`。
- Monitor：static defaults + 每次新建 DateFormatter + 私有串行 workQueue；通知 identifier 带日期；80% 标题按类别区分（与 Tunnel 视频号标题区分）。
- Tunnel：readLoopActive 防重复 readPackets；upstreamQueue 并发 + poll 计时只算超时；tick 每秒 checkFinderQuotaEvents；远程配置先 ConfigStore.validate。
- AppModel：sendCatchUpPushIfNeeded 用 tunnel.currentStatus() 同步判断、失败清 push_catchup_date 标记、只在前台触发。
- 文档：threshold_events 最旧在前；删除错误的通知/专注模式说法；ShieldAction 待真机验证；新增 reasserting 验证节；devicectl copy from 导出；README §8 第 6 条（及第 4 条过时的 booster 描述）改为与实现一致。
