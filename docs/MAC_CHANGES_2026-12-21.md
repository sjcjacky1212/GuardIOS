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

---

## 第五轮（03:00 之后；文档对齐 + 远程 URL 设置 + GuardCore 冒烟扩展）

A) 文档对齐（只改事实陈述）：
- `HANDOFF_MAC.md`：顶部「最新 commit 50d038f」→ `40a6ab8`（CI run 50666538905 两个 job 均 success；前序 `54f2f38` 的 run 50666373013 build job 失败（`async(flags: .concurrent)` 编译错误，已在 `40a6ab8` 修复），文档中已注明）——*此前误写为 54f2f38/50666373013 全绿，已按 lead 更正*；§0 表 GitHub 仓库/CI 行与「签名未做」行同步；§5「最新已验证 commit ed86b2c」→ `40a6ab8`；§8 启动提示词里的 commit；§5 工程描述 `resources:` → `sources + buildPhase: resources`；§9 增补 `docs/REAL_DEVICE_TEST_PLAN.md` / `docs/AUDIT_2026-12-21.md` / `MAC_PREP_REPORT.md` / `docs/APPLE_DEVELOPER_SETUP.md` 与新检查数字（PASS 97 / FAIL 0 / WARN 3）。明确保留「Xcode 未装、真机未联调」。
- `README.md`：状态横幅与 §6「CI 尚未运行过」改为「已在 GitHub 运行并通过（最新 40a6ab8 / run 50666538905；此前 8573cfd/a2c61fe/8442690/318d7b9 亦 success；54f2f38 的 run 50666373013 build job 失败，已在 40a6ab8 修复）」，同时保留「Mac 本机 Xcode 仍未装」；§5.3 检查数字；§3.2 设置页描述加远程 URL；§3.5 / §8 热更新描述改「设置页可填、Tunnel 每小时拉取并 ConfigStore.validate 校验」。
- `docs/PROJECT_CHECK.md`：用 `python3 tools/check_project.py --report docs/PROJECT_CHECK.md` 重新生成（PASS 97 / FAIL 0 / WARN 3）。
- `tools/check_project.py`：工作面有 xcodegen 生成物（Info.plist / *.entitlements，且 .gitignore 已忽略）不再误报 WARN（按 .gitignore 识别为生成物 → PASS）；未忽略的仍 WARN。

B) 直接做：
- B1 远程 URL 设置：`GuardIOS/App/AppModel.swift` 新增 `@Published finderDomainsRemoteURL`（init 从 App Group 读）、`saveFinderDomainsRemoteURL()`（trim；空=remove；仅接受 http/https 且 host 非空；合法才写 `finder_domains_remote_url`）；`GuardIOS/App/ContentView.swift` 设置页新增一个 Section「视频号域名配置（可选远程更新）」（当前值展示 + TextField + 保存按钮；`onDisappear` 也与推送配置一起保存）。`SharedKeys.finderDomainsRemoteURL` 已存在，未新增 key。
- B2 GuardCore 冒烟：`GuardCore/Scripts/smoke_core_logic.swift` 新增 11 条断言（23→34）：`DailyQuotaLedger.update` 幂等（重复 update 不重复升级；`exceedCount` 只 +1；used 下降不回退）；截断 DNS 包 `DNSParser.parse` 返回 nil 不崩溃；8 线程 × 200 次并发 `DomainMatcher.matches`/`DNSParser.parse`/`ConfigStore.validate` 结果一致。

验证：`tools/check_project.py` PASS 97 / FAIL 0 / WARN 3；`GuardCore/Scripts/run_smoke.sh` ALL OK（34 断言）；`swiftc -parse` 19 文件 OK；`bash scripts/mac/verify_all.sh` 全绿。

### CI 修复同步（CI run 50666373013 build job 失败）

- 失败原因：`GuardIOS/Tunnel/TunnelProvider.swift:445` 的 `upstreamQueue.async(flags: .concurrent)` —— iOS SDK 的 `DispatchWorkItemFlags` 没有 `.concurrent` 成员（并发是 `DispatchQueue.Attributes` 的成员）。
- Windows lead 已在 40a6ab8 修复为 `upstreamQueue.async { ... }`（`upstreamQueue` 本身是 `DispatchQueue(label:attributes: .concurrent)`，无需 flags）。Mac 工作区已同步为同一行（无 flags），并在 `scripts/mac/verify_all.sh` 增加回归检查：禁止 `DispatchQueue.async(flags:` 用法（忽略注释文本）。
- 本地验证：`swiftc -typecheck` 复现 `type 'DispatchWorkItemFlags' has no member 'concurrent'`（CLT Swift 同一结论）；`swiftc -parse` 19 文件 OK；`check_project.py` PASS 97 / FAIL 0 / WARN 3；`run_smoke.sh` ALL OK；`verify_all.sh` 全绿。

---

## 第六轮（03:10 之后，Windows lead 任务 A/B/C）

A) `docs/PROJECT_CHECK.md`：用 `python3 tools/check_project.py --report docs/PROJECT_CHECK.md` 重新生成（当前工作区，AppModel 730 行 / ContentView 601 行等行数为最新）；头部注明「生成于 2026-12-21（Mac）：PASS 97 / FAIL 0 / WARN 3」，与 Windows 侧同脚本同 commit 输出一致。

B) `finderDomainsRemoteURL` 复核：`SharedKeys.finderDomainsRemoteURL = "finder_domains_remote_url"` 已定义（FinderModels.swift:55）；`AppModel.@Published var finderDomainsRemoteURL`（init 读 App Group）与 `saveFinderDomainsRemoteURL()`（trim/空=remove/仅 http(s) 且 host 非空）；`ContentView` SettingsTabView 现有 Section 内 `TextField(text: $model.finderDomainsRemoteURL)`（与 `$model.pushConfig.*` 同模式，`@Published String` Binding 在 SwiftUI 视图内可编译）；`onDisappear` 也保存。README §8「主 App 暂未提供」已改为「设置页视频号域名配置（可选远程更新）可填」；`docs/REAL_DEVICE_TEST_PLAN.md` §7 预期与附 A 键表补 `finder_domains_remote_url`。

C) 真机首跑问题（详见 `docs/AUDIT_2026-12-21.md` 第二轮）：
1. 通知 delegate 未设置 → App 在前台看不到本地通知：已修（`GuardAppDelegate` 实现 `UNUserNotificationCenterDelegate` + `willPresent` 返回 `.banner/.list/.sound/.badge`，`didFinishLaunching` 设 delegate）。
2. Monitor 回调 `workQueue.async` 后立即返回 → 系统可能提前挂起扩展丢 work：改为 `workQueue.sync`。
3. `readLoopActive` 使 `readPackets` 循环只读一次就停（上一轮引入的退化）：拆成 `startPacketLoop()`（启动，带 guard）+ `readPacketsOnce()`（回调里递归继续，不检查标志）。
4. 管控 Tab 切回不刷新账本/事件：`onAppear` 每次刷新，`registerMonitoring` 仍仅首次。
5. 路由/回包 10.8.0.1：静态核对回包构造/过滤/路由三者一致，**不成立**（真机按 §7 验证）。

验证：`tools/check_project.py` PASS 97 / FAIL 0 / WARN 3；`run_smoke.sh` ALL OK（34 断言）；`swiftc -parse` 19 文件 OK；`verify_all.sh` 全绿。

---

## 第七轮（03:20 之后，Windows lead 4 候选）

详见 `docs/AUDIT_2026-12-21.md` 第三轮。结论：1 成立（已改）、2 不成立、3 不成立（加了防御性 in-flight 保护）、4 不成立（安全）。

代码改动：
- `GuardIOS/Tunnel/TunnelProvider.swift`：接口地址 `10.8.0.1/32` 与虚拟 DNS 地址分开 → `virtualDNS = 10.8.0.2`、`includedRoutes = 10.8.0.2/32`、`NEDNSSettings(servers: ["10.8.0.2"])`、`handleInbound` 按 10.8.0.2 匹配（避免发往接口自身地址的包被本地交付 → 隧道收不到 DNS 查询）；回包 srcIP 用 `parsed.dstIP`（10.8.0.2）不变。
- `GuardIOS/App/AppModel.swift`：`sendCatchUpPushIfNeeded` 增加 `catchUpPushInFlight` 在途保护（防未来异步调用重复；主线程读写，完成回调复位）。

文档同步：README §3.5/§8.4、docs/API_NOTES.md §5、HANDOFF_MAC.md §6（DNS 10.8.0.2/路由 10.8.0.2/32）；REAL_DEVICE_TEST_PLAN 同步 80% 标题「GuardApp 预警：短视频已用 80%」、前台通知 delegate、Monitor sync、readPackets 循环、Tab 刷新、DNS 地址；MAC_CHECKLIST_MAP 同步 80% 标题；PROJECT_CHECK.md 头部加第 6/7 轮说明。

验证：`tools/check_project.py` PASS 97 / FAIL 0 / WARN 3；`run_smoke.sh` ALL OK（34 断言）；`swiftc -parse` 19 文件 OK；`verify_all.sh` 全绿。

---

## 第八轮（03:30 之后，Windows lead 3 候选）

详见 `docs/AUDIT_2026-12-21.md` 第四轮：1 不成立（每个 key 单次读改写，不合并；加注释说明）；2 成立（只加注释说明 stopMonitoring 无参语义，当前仅 daily）；3 不成立（无数据竞争；顺手删除 PushSender 中无用途、会被两组 send 共用清空的 `tasks` 数组）。

文档：`docs/REAL_DEVICE_TEST_PLAN.md` §7 增加「隧道参数」（接口 10.8.0.1/32、虚拟 DNS 10.8.0.2、includedRoutes 10.8.0.2/32、NEDNSSettings servers 10.8.0.2 matchDomains [""]）与「验证 DNS 走隧道」（nslookup finder.video.qq.com + finder_bytes_today 增长；浏览器仅辅助不能单独证明；排查顺序）；`README.md` §8.3 同步一句验证方式。

验证：`tools/check_project.py` PASS 97 / FAIL 0 / WARN 3；`run_smoke.sh` ALL OK；`swiftc -parse` 19 文件 OK；`verify_all.sh` 全绿。

---

## 第九轮（03:40 之后，Windows lead 3 候选）

详见 `docs/AUDIT_2026-12-21.md` 第五轮：1 成立（低概率）→ Tunnel 的共享 `ledger` 写入单独 30 秒节流（finder 独立 key 仍 10 秒；跨日/start/teardown 仍立即写），tick/recordHit/minuteRollover 的 persistState 改 force:false；2 不成立（Monitor writeFreshLedger 已清 ledger.finder；Tunnel 独立 key 无读取方）；3 不成立（catch 里已 refreshAuthorizationStatus）。

文档：`docs/PROJECT_CHECK.md` 重新生成确认行数与最新代码一致。
验证：`tools/check_project.py` PASS 97 / FAIL 0 / WARN 3；`run_smoke.sh` ALL OK；`swiftc -parse` 19 文件 OK；`verify_all.sh` 全绿。

---

## 第十轮（03:55 之后，Windows lead：真机装好后第一次能跑起来）

详见 `docs/AUDIT_2026-12-21.md` 第六轮：1 不成立（无 iOS 16 不支持 API：`.banner/.list` iOS 14+、单参 onChange iOS 14+、NavigationStack iOS 16+；无 iOS 17+ 专属 API）；2 不成立（不需要改 Info.plist）；3 一致且无循环引用（Package.swift `.iOS(.v16)` == project.yml 16.0；`UNUserNotificationCenter.delegate` 是 weak，GuardAppDelegate 由 @UIApplicationDelegateAdaptor 持有）。
- 文档：`docs/REAL_DEVICE_TEST_PLAN.md` 附 C 的「第 6/7 轮修复」段移除与 §6/§7 重复的前台通知/DNS 细节，改为交叉引用；补第 9 轮 ledger 30 秒节流说明；无代码改动。

---

## 最终自检（2026-12-21 04:00 之后，第 11 轮 / 收尾）

- 文档一致性：`docs/AUDIT_2026-12-21.md` 第一轮「PASS 95 / WARN 5」标注为**当时值**（当前 PASS 97 / FAIL 0 / WARN 3）；`docs/MAC_CHANGES_2026-12-21.md` 各轮的 PASS 95 为历史记录，保留；`docs/PROJECT_CHECK.md` 已重新生成（PASS 97 / FAIL 0 / WARN 3，头部注明）；`docs/REAL_DEVICE_TEST_PLAN.md` 的 §6/§7 与附 C 交叉引用无重复、无冲突。
- `MAC_PREP_REPORT.md` 顶部新增「最新状态」段：GitHub main = `ee08bf1`（CI run 50672200797 success；前序 `933ff58`/`968a733`/`c4475e1`/`3e8cbf4` 等 success）；本地 PASS 97 / FAIL 0 / WARN 3；冒烟 34 断言 ALL OK；`swiftc -parse` 19 OK；`verify_all.sh` 全绿；**Xcode 仍未安装、真机未签名/未联调**；§2/§3 中的 95/0/5 等标注为当时值并改写；删掉「ShieldExt FC 规则改 WARN」的错误描述（最终为 FAIL 口径 + 已删 ShieldAction 的 import FamilyControls）。
- 最终验证：`tools/check_project.py` PASS 97 / FAIL 0 / WARN 3；`GuardCore/Scripts/run_smoke.sh` ALL OK；`swiftc -parse` 19 文件 OK；`scripts/mac/verify_all.sh` 全绿（含 ShieldExt excludes、主 App networkextension、无 `async(flags:)` 三项核对）。
- 最终结论：**没有未修的静态阻塞项**；剩余阻塞只有 ① 装 Xcode 16.4（需登录 Apple ID）② 真机签名 + HANDOFF_MAC §4 十项联调（需付费 Apple Developer 账号 + iPhone）③ W1 抓包/校准（Windows 侧）。工作区状态：13 个修改文件 + 8 个未跟踪目录/文件（`GuardCore/Scripts/`、`MAC_PREP_REPORT.md`、`docs/APPLE_DEVELOPER_SETUP.md`、`docs/AUDIT_2026-12-21.md`、`docs/MAC_CHANGES_2026-12-21.md`、`docs/MAC_CHECKLIST_MAP.md`、`docs/REAL_DEVICE_TEST_PLAN.md`、`scripts/`）；未 fetch/pull/push。

---

## Xcode 装好后的本地验证（2026-12-21 10:30）

- 环境：Xcode 16.4 (16F6) + iOS 18.5 SDK（本机 Intel Mac）。
- `xcodegen generate` → `xcodebuild -list`（4 targets / 5 schemes）✅；无签名编译 `xcodebuild ... -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO ... build` → **BUILD SUCCEEDED、0 error 0 warning**；`swift test` → **54 tests, 0 failures**；iOS 18.6 模拟器构建 + 安装 + 启动成功（无崩溃）。
- 产物验证：`PlugIns/` 下有 3 个 appex；app bundle 含 `finder_domains.json`；各 Info.plist 的 NSExtension 键已用 `$(PRODUCT_MODULE_NAME)` 正确展开（`MonitorExt.DeviceActivityMonitorExtension` 等），MinimumOSVersion 16.0。
- 真机前置仍未就绪：`DEVELOPMENT_TEAM` 为空、无签名证书、无 Apple ID 账号、未连接 iPhone。详见 `docs/AUDIT_2026-12-21.md` 第七轮与 `docs/REAL_DEVICE_TEST_PLAN.md` §0。
- 文档已同步：MAC_PREP_REPORT 顶部「最新状态」、HANDOFF_MAC 顶部/§0、README 状态横幅/§5.2、REAL_DEVICE_TEST_PLAN 附 D 均更新为「Xcode 已装、本地构建/单测/模拟器通过；真机待签名」。

---

## 2026-12-23 同步 Android 版 f436ac8 / 831f43e（Windows lead 交办）

背景：Windows 侧把 Android 版 GuardApp 2026-12-22 的新功能移植进 iOS 并推到 GitHub main（831f43e，含 f436ac8）：**「其他共用 35 分钟 + 游戏 20 分钟」共用池**（`QuotaCategory.sharedOther` = `other_shared`）、WeCom 纯文本、Monitor/Tunnel 共用池判定、GuardCore 55 测试；并把 Mac 本地 `~/GuardIOS` 同步到 origin/main。

同步与验证（本机）：
- `git fetch --depth 1 origin main` 在这台机器上会挂（已知），`origin/main` 已是 `831f43e`（`git log -1 origin/main` = `831f43e Fix AppModel init: avoid self before all stored properties initialized (Xcode 16.4 compile error)`）；工作区内容与 origin/main 一致（+ 本地 Mac-only 文档）。
- `xcodegen generate` ✅；无签名 `xcodebuild`（generic/platform=iOS）**BUILD SUCCEEDED**（0 error；仅 1 条既有 `status` 捕获 warning + AppIntents 噪声）；`cd GuardCore && swift test` → **55 tests, 0 failures**；`bash scripts/mac/verify_all.sh` **全绿**。

模拟器端到端（iPhone 16 / iOS 18.6，Debug 构建安装启动，截图 OCR）：
- 管控页：每日额度只剩两行 Stepper —— **「其他共用（短视频 + 视频号）35 分钟/天」已用 0/35 正常** + **「游戏 20 分钟/天」已用 0/20 正常**（页脚说明「其他共用（短视频 + 视频号）35 分钟；游戏独立 20 分钟…」）。
- 报表页：**「其他共用（短视频+视频号）0/35」合计 + 「其中短视频」0/35 + 「其中视频号」0/35** + 游戏 0/20 + 视频号网络侧字节 0 B + 规则模式「只计量」。
- 设置页：推送配置（Bark Key / ntfy 主题 / 企业微信机器人 Key / ntfy 服务器）+ 视频号域名远程 URL，与之前一致。
- **共用池 Stepper 写三把 key（实测）**：点「+」一次 → UI 19→21，App Group `group.com.sjcj.guard.plist` 中 `quota_other_minutes` / `quota_short_minutes` / `quota_finder_minutes` 同时变为 21；多点几次 → 36（三把仍一致）；点「游戏」Stepper 只改 `quota_games_minutes`（20→21）。之后把 App Group 恢复 35/20 并重启模拟器，管控页显示 35/20 默认值 ✓。

审阅共用池逻辑时发现并修的高置信度问题（原逻辑只在「App 里改过共用池」后才一致；**旧版本迁移过来的用户**会出现 App 显示与扩展判定不一致）：
1. **Tunnel legacy 回退错误**：`buildConfig` 在 `quota_other_minutes` 缺失（老用户）时用 `quota_finder_minutes` 当共用池额度，而不是 `min(short, finder)`；且显式 0（不限）被当成 35。例：老用户 short=2 / finder=20 → App 显示其他共用 2 分钟，Tunnel 却按 20 分钟阻挡。→ 改为与 AppModel 迁移一致的 `min(short, finder)`（0 参与 min，0 即不限），并给 `AppGroupKeys` 补 `quotaShortMinutesDefault = 35`；`otherSharedLimitMinutes` 直接返回 `config.quotaOtherMinutes`（去掉 `>0 ? : quotaFinder` 的回退，避免显式 0 被当成 finder 值）。
2. **Monitor 写账本的 `otherSharedLimitMinutes` 回退错误**：`quota_other_minutes` 缺失时回退 35（而 App 显示 min(short, finder)、短视频阈值按 quota_short）。→ 新增 `otherSharedLimitOrDefault()`：other ?? min(short, finder)（与 AppModel 一致），`writeFreshLedger` / `updateLedgerOnEvent` 两处改用它。
3. **AppModel.init 旧数据迁移未落盘 `quota_other_minutes`**：老用户（没有 quota_other_minutes）启动后 App 显示 `min(short, finder)`，但不写 key，扩展仍读旧分项。→ 迁移时（hasOther 或 min 与分项不同）把 `quota_short_minutes` / `quota_finder_minutes` / `quota_other_minutes` 统一写成共用池值，并同步 `shortVideoMinutes`/`finderMinutes`/`committed*`。
4. **管控页共用池行标题**：`QuotaCategory.title` 的 `.sharedOther` 由「其他共用」改为「其他共用（短视频 + 视频号）」，与报表行名和 lead 预期一致（仅 UI 文案）。

（以上 4 处为本机改动，未 push；行号以当前工作区为准：AppModel init ≈ 175-200、QuotaCategory.title ≈ 797；Monitor `otherSharedLimitOrDefault` ≈ 315；Tunnel `otherSharedLimitMinutes` ≈ 605、`buildConfig` ≈ 716-730。）

Apple 账号（23 日 18:30）：Xcode 仍为 Personal Team `WP6MJBR6RP`（isFreeProvisioningTeam=1）；Safari 读 developer.apple.com 时 AppleEvent 超时（Safari 未响应），未重读页面；16:45 时仍为「杰聪 孙 (待处理) / 立即完成购买」。**账号未激活，未重试 free team 签名。**

---

## 2026-12-25 同步 Android 12/25 进展（共用池 30/30 · 远程控制 · 本机 Shield 操作）+ APK 对照 + 自查

背景：Windows 侧把 2026-12-25 安卓 GuardApp 进展（共用池 30 分钟 = 短视频+视频号，游戏 30 分钟；手机本机到额按 App 断网；到额通知；Pi remote `youtube_block/game_block/unlock` 手动优先）移植成 iOS 代码副本放在 `/private/tmp/guardios_code_20261225/`（独立副本，结构同 ~/GuardIOS；TunnelProvider 本轮未改）。Mac 侧负责审查、并轨、编译、测试、模拟器 E2E。

### 并轨（先备份，未 clean）
- 备份：`cp -a ~/GuardIOS ~/GuardIOS_bak_20261225`（整目录副本）。
- 只替换本次副本里的 12 个文件（+ 3 个新文件）：GuardCore `QuotaEngine.swift` / `PoolQuota.swift`(新) / 测试 `QuotaEngineTests.swift` / `PoolQuotaTests.swift`(新)；App `AppModel.swift` / `ContentView.swift` / `FinderModels.swift` / `LedgerStore.swift` / `QuotaProgress.swift`(新) / `GuardRemoteClient.swift`(新) / `GuardRemoteSettingsView.swift`(新)；Monitor `DeviceActivityMonitorExtension.swift`。副本里的空文件 `_probe` 未拷。
- 保留 Mac-only：`GuardIOSApp.swift`（通知 delegate）、`ShieldActionExtension.swift`（已无 FamilyControls import）、`TunnelProvider.swift`（16.4 编译修复、10.8.0.2、30 秒 ledger 节流等）、`project.yml` 的 ShieldExt excludes / 主 App networkextension、`tools/check_project.py`、`scripts/mac/*`、`docs/*` Mac-only 文档。
- 注意：副本在 17:54 又被更新过一次（AppModel 从 58402 字节变为 57352，Windows 侧删除了重复的同步方法 `applyRemoteShieldAndPersist(_:) -> Bool`），并轨时以最新副本为准。

### 编译/测试修复（Windows 侧副本在本机 Xcode 16.4 下不能直接编译，已修）
1. `GuardIOS/App/QuotaProgress.swift` 被 Monitor target 使用但不在其 sources；`GuardQuotaProgress` 中有三个方法依赖 App 侧 `DailyLedger` 类型。
   → 把纯逻辑部分移到 `GuardCore/Sources/GuardCore/GuardQuotaProgress.swift`（App/Monitor/Tunnel 共享），依赖 `DailyLedger` 的 `shortVideoEstimate/gamesEstimate/finderEstimate` 留在 App 侧 `GuardIOS/App/QuotaProgress.swift` 的 extension（internal，因 `DailyLedger` 为 internal）。
2. `GuardCore/Sources/GuardCore/PoolQuota.swift`：`GuardEnforcement` 需 `Codable`（Monitor/App 里 `JSONDecoder().decode(GuardEnforcement.self, ...)`）；`GuardCompanionResponse` 由 `private` 改 `public`（AppModel 要解码）；`GuardCompanionBridge` 由 `enum` 改 `struct` 并添加 `public init()`（AppModel 里 `GuardCompanionBridge().pull(...)`）；`CommandLease` 加 `Codable`（App 用 `JSONEncoder/Decoder`）。
3. `GuardIOS/Monitor/DeviceActivityMonitorExtension.swift`：`Keys` 缺 `quotaProgress`（`"guard_quota_progress"`，与 SharedKeys 一致）→ 补；`d.status(at: Keys.quotaProgress)` 不存在 → 改 `d.data(forKey: Keys.quotaProgress)`（两处读取，line ~110 / ~486）。
4. `GuardIOS/App/FinderModels.swift`：`SharedKeys.quota*Default` 现在引用 `GuardQuotaDefaults` → 补 `import GuardCore`。
5. `GuardIOS/App/AppModel.swift:872`：`SharedKeys.companionMode` 不存在 → `SharedKeys.companionPaired`（同一个 key `"companion_mode"`）。
6. `GuardIOS/App/GuardRemoteClient.swift:28-31`：`q?.port = ...; q?.queryItems = (q?.queryItems ?? []) + [...]` 对同一个可选变量读写叠加导致独占访问错误（"overlapping accesses to 'q'"）→ 先 `guard var q = URLComponents(...)` 再设置。
7. **PoolQuota 逻辑 bug（测试抓到）**：`PoolQuotaTests.testSourceCannotDoubleChargeOrMissAfterThrottledEstimate` 第 24 行失败（期望 exceeded 实得 normal）——`automaticExceeded = reached || minimumExceeded.map { limitMinutes > 0 && $0 >= limitMinutes } ?? false` 只把「已确认到额额度 ≥ 当前额度」算到额；注释写「调高目标后仍不得重新放行」、测试也要求「曾在 30 确认到额的来源，在额度调到 40 后仍为 exceeded」。→ 改为 `automaticExceeded = limitMinutes > 0 && (reachedInSource || minimumExceeded != nil)`（`reached` 本身仍由 `limitMinutes > 0 && reachedInSource` 计算，0=不限不拦）。
   （GuardCore 测试从 55 增到 **60**：55 + PoolQuotaTests 5。）

### 验证结果（本机 Xcode 16.4 / iOS 18.5 SDK，Mac 屏锁着）
- `xcodegen generate` ✅；无签名 `xcodebuild`（generic/platform=iOS）→ **BUILD SUCCEEDED，0 error**；Swift 警告 10 条左右（Monitor `applyShields` 返回值未用 ×3、Tunnel `self` 未用、AppModel `status` 捕获非 Sendable ×2、`center` 未用等，均非阻塞；`appintentsmetadataprocessor` 噪声另计）。
- `cd GuardCore && swift test` → **Executed 60 tests, with 0 failures**（55 + PoolQuotaTests 5）。
- `scripts/mac/verify_all.sh` → 全绿（check_project PASS 97 / FAIL 0 / WARN 3、parse 19 文件 OK、smoke ALL OK、xcodebuild -list、无签名编译、swift test）。
- **注意**：Windows 侧说的「ConfigStore 持久化单项 Windows 平台问题」在 Mac 上不存在——本机 60 个测试全过。

### 模拟器 E2E（iPhone 16 / iOS 18.6 + iPhone 16e / 18.6）
- **全新安装（iPhone 16e，全新 App Group）**：App 启动后 App Group `group.com.sjcj.guard.plist` = `guard_quota_schema=2026-12-25`、`quota_other_minutes=30`、`quota_games_minutes=30`、`quota_short_minutes=30`、`quota_finder_minutes=30` → 管控页 OCR：**「其他共用（短视频 + 视频号）额度 30 分钟/天 · 已用 0/30 · 正常」「游戏 额度 30 分钟/天 · 已用 0/30 · 正常」**；页脚「其他共用（短视频＋视频号）默认 30 分钟；游戏独立 30 分钟」。授权状态「未授权」（全新安装，正常）+ 通知授权弹窗。
- **旧用户（iPhone 16 模拟器，已有 App Group 35/20）**：覆盖安装新版本后保持 **35/20**（未被 30/30 覆盖）→ 管控页 OCR「其他共用… 额度 35」「游戏 额度 20」。原因：旧 App Group 里已有 quota 键 → `GuardQuotaStore.prepareLegacyDefaults(existingKeys:)` 的 `hasQuota` 为 true → 返回 false，不写 30/30。✓
- **三 Tab + 设置→远程控制（XCUITest，临时 UI 测试 target，验证完已移除）**：XCUITest `testTabsAndRemoteSettingsOpen` passed —— 管控 / 报表 / 设置 三个 tab 存在；设置页滚动后找到「远程控制与外部执行」并 tap → 打开远程设置页（导航标题「远程控制与外部执行」；按钮「屏幕时间：屏蔽视频/视频号」「屏幕时间：屏蔽游戏」「临时放行屏幕时间」存在）；返回后报表页有「其他共用（短视频+视频号）」，管控页有「其他共用」。
  （注：Mac 屏幕此时处于锁屏态，CGEvent 合成点击无法送达 Simulator，所以这一轮用 XCUITest 做点击验证；临时 `project.yml` 的 `GuardUIUITests` target 已在验证后删除并重新 `xcodegen generate`，工作区不留。）
- 说明：模拟器里 family controls 在全新安装显示「未授权」；已授权的 iPhone 16 模拟器上（旧数据）仍显示「已授权」。

### 本轮没验证的（诚实列出）
- **真机**：Apple 账号仍是免费 Personal Team `WP6MJBR6RP`（`isFreeProvisioningTeam=1`），**未付款/未激活**；Safari 读取 developer.apple.com 时 AppleEvent 超时（Mac 锁屏），本轮未重读网页；iPhone 12 Pro 已连接但 `devicectl` 显示 unavailable（锁屏）。→ 无签名/未上真机；未重试 free team 签名。
- **三个本地 Shield 操作（屏蔽视频/游戏、临时放行）真实生效**：需真机（ManagedSettings + DeviceActivity 回调 + 屏幕时间授权），模拟器上无法验证 Screen Time 屏蔽是否真的应用到 App；代码路径为：`requestRemoteAction` → `applyRemoteShieldAndPersist` 写 `guard_companion_command`/`guard_quota_progress`/`guard_enforcement` → `registerMonitoring()` 触发 Monitor `intervalDidStart` → `applyRemoteControl` → `saveShields`（默认 store + `guard` store 写/清 `shield.applications` / `shield.applicationCategories`）→ `appliedShields` 写入后 `awaitRemoteConfirmation` 最多等 3 秒核对，未确认不 ACK。**未验证的是系统是否真的按 Screen Time 显示屏蔽。**
- **Pi 远程轮询（/pull /ack）与安卓桥接（companion）**：没有 Pi/安卓配对；`GuardRemoteTransport` 联网请求未实测；Pi 未配置时 App 不联网（`RemoteServerConfig` 校验失败即 `remoteCommandStatus = "未配置 Pi…"`，`refreshRemoteOnce` 直接 return；`saveRemoteSettings` 留空 → 仅本机）。
- **APK 对照**：安卓侧「到额按 App 断网」的 VPN 能力 iOS 没有（无 Per-App VPN，需 MDM）；iOS 的视频「断网」按钮只做 Screen Time Shield（UI 已标「不是网络断网」）；Tunnel 仍只是 DNS-only（10.8.0.2/32，只拦视频号 DNS），不是全流量；安卓 «按 App 断网» 仍由受控安卓执行（桥接默认关闭）。

### 2026-12-25 补充：AppModel.shieldRefresh（DeviceActivity 刷新窗口）审查

Windows lead 在 17:54 更新副本 AppModel：新增 `DeviceActivityName.shieldRefresh = DeviceActivityName("guard_shield_refresh")`；`armShieldRefreshIfPossible()` 以当前本地时分秒为 start、+900 秒为 end（15 分钟、`repeats: false`、`events: [:]`）注册；`registerMonitoring()` 成功后调用 `requestShieldRefresh()`；另在 `saveSelection()` 里也调了一次 `requestShieldRefresh()`。本机已确认工作区 AppModel 与该新版一致（仅保留我的 `SharedKeys.companionPaired` 修正）。

逐项核查：
1. **API 签名/编译**：`DeviceActivitySchedule(intervalStart:intervalEnd:repeats:warningTime:)`、`stopMonitoring([.shieldRefresh])`、`startMonitoring(.shieldRefresh, during:events: [:])` 均在 Xcode 16.4 / iOS 18.5 SDK 下编译通过（BUILD SUCCEEDED、0 error）。`DateComponents(hour:minute:second:)` 用作 intervalStart/intervalEnd 可编译；窗口正好 900 s = Apple 的 15 分钟最短 interval，`repeats:false`、无阈值事件。
2. **只有 approved 才申请 / 不抢 daily**：改前 `requestShieldRefresh()` 用的 `guard authorizationStatus == .approved` 是 @Published 镜像（刚授权那一刻可能仍是旧值 → 首次可能不申请）。→ 改为 `guard AuthorizationCenter.shared.authorizationStatus == .approved`（权威值）。`armShieldRefreshIfPossible()` 只 `stopMonitoring([.shieldRefresh])`（按名称，不会停 `daily`），再 `startMonitoring(.shieldRefresh, …)`。`performRegisterMonitoring` 的顺序：`stopMonitoring()`（全部）→ `startMonitoring(.daily)` → `requestShieldRefresh()` → `stopMonitoring([.shieldRefresh])` → `startMonitoring(.shieldRefresh)` → `daily` 保留 ✓；未授权分支 `stopMonitoring()`（全部）清掉 `daily` 与 `shieldRefresh` ✓。
   另修一处：改前 `requestShieldRefresh()` 里还有 `remoteRefreshNeeded = true`（与 Pi 远程开关共用该标志）→ 每次注册监控会把设置页「启用 Pi 远程控制」开关显示为开、并在前台触发一次 `refreshRemoteOnce()`（无 URL 时会改写 `remoteCommandStatus`）。这不像该函数的本意（函数注释只说拉开 Shield 刷新窗口），已移除该行；`remoteRefreshNeeded` 只由 `setRemoteLoop`/`startRemoteLoopIfConfigured` 设置。
   Monitor 侧 `intervalDidStart(for:)` 已对 `activity.rawValue != "daily"` 走 `applyShields(now:rollDay: true, allowRelease: true, attempt: true)`（含 `applyRemoteControl` 读 `guard_companion_command`），与 App 的刷新窗口配合；`guard_refresh_request` 键被写入但无人读取（无害，留备注）。
3. **无网络仍走系统 Shield / 不伪造 ACK**：三个本机按钮 → `requestRemoteAction` → `applyRemoteShieldAndPersist(cmd)`：只在主线程写 `guard_companion_command` / `guard_quota_progress` / `guard_enforcement` 后 `registerMonitoring()`（daily）→ `requestShieldRefresh()`（shield_refresh）→ Monitor `intervalDidStart`(refresh) → `applyRemoteControl` → `saveShields` → 写 `guard_applied_shields`；主 App `awaitRemoteConfirmation(cmd)` 最多 15×200ms 轮询 `applied_shields`，未确认就返回 false → `requestRemoteAction` 显示「操作尚未得到系统确认…」不报成功；Pi 侧只在 `applyRemoteShieldAndPersist` 返回 true 后才 `snapshot.markProcessed()` 并发送 `/ack`。整条链路不依赖网络（飞机模式也可执行 Shield）；`GuardRemoteTransport` 仅在配置了 Pi 且用户开启远程时使用。**本轮仍未在真机验证 Shield 是否真的生效**（模拟器不行）。
4. **重复定义/引用**：`DeviceActivityName.shieldRefresh` 只在 `AppModel.swift:14` 定义一次；全仓库 `guard_shield_refresh` 字面量只此一处；`AppModel.swift` / Monitor 内无同名 `func` 重复（grep 检查）；`DeviceActivityName.daily` 仍唯一。无 `DeviceActivityEvent.Name` 冲突。Monitor 按 `rawValue != "daily"` 识别刷新活动，无第二处引用。
   `Frame`/`停止` API：`stopMonitoring([.shieldRefresh])` 是带参数版本（Apple `stopMonitoring(_ activities: [DeviceActivityName])`），不会误停其他活动。

验证：`xcodebuild` 无签名 BUILD SUCCEEDED（0 error）、`swift test` 60/0、`scripts/mac/verify_all.sh` 全绿、`check_project` PASS 97/FAIL 0/WARN 3。
未改：没有给主 App 加 ManagedSettings 权限（仍只 Monitor 写）；未 commit/push。
