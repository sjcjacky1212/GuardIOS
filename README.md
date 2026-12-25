# GuardIOS — iOS 版 GuardApp（使用管控）

> 状态：W2（GuardCore 纯逻辑包 + 54 个单测）与 W3（4 个 target 源码盲写 + XcodeGen 工程定义 + CI 配置）已在 Windows 上完成；
> CI（GitHub Actions，Xcode 16.4 / iOS 18.5 SDK）已实际运行并**无签名编译通过**（最新 `40a6ab8`，run 50666538905 两个 job 均 success；`core-tests` 54 tests 0 failures）。前序 `54f2f38` 的 run 50666373013 build job 失败（`DispatchQueue.async(flags: .concurrent)` 编译错误），已在 `40a6ab8` 修复。
> 但**本机 Mac 仍未安装 Xcode**（无 `iphoneos` SDK、`swift test` 不可跑），**签名 / 真机安装 / 真机联调仍未开始**。
> Mac 侧组装、签名与联调步骤见 [HANDOFF_MAC.md](HANDOFF_MAC.md) 与 [docs/REAL_DEVICE_TEST_PLAN.md](docs/REAL_DEVICE_TEST_PLAN.md)。

## 1. 项目简介

- **目标**：在 iPhone 上复刻 Android 版 GuardApp 的「使用管控」能力——按日配额管控短视频 App、游戏类别与微信视频号，达到 80% 预警、100% 上锁/拦截，并通过 Bark / ntfy / 企业微信机器人推送通知与日报。
- **与 Android 版 GuardApp（`../GuardApp`，Kotlin）的关系**：同名功能、同一套概念（三本账：短视频 / 游戏 / 视频号；80% 预警、100% 到额；推送通道与报文格式；`finder_domains.json` 配置格式与 Android 共用）。GuardCore 的 `QuotaCategory`、`QuotaEngine`、`PushPayload` 等都按 Android 侧同名逻辑对齐（源码注释中多处写明「与 Android 版 xxx 对齐」）。iOS 侧因系统限制采用完全不同的拦截机制（见下）。
- **技术路线来源**（位于工作区根目录，与本目录同级）：
  - `../iOS管控Windows先行开发技术路线.md`：总体架构、GuardCore 纯逻辑包（可在 Windows 上 `swift test`）、W1/W2/W3 分阶段计划、§6 真机联调清单、§3.3 的 60 秒活跃分钟桶、§4.1 流量计量思路。
  - `../短视频管控iOS技术路线.md`：短视频/游戏的 FamilyControls + DeviceActivity + ManagedSettings Shield 方案、Shield 文案、日重置日程等。
- **iOS 侧技术路线（一段话）**：
  1. 短视频与游戏：FamilyControls 选择集 → DeviceActivity 每日日程 + 两个阈值事件（`shortVideo` = 选中的应用合计分钟数、`games` = 选中的类别合计分钟数）→ Monitor 扩展在阈值/预警回调中通过 ManagedSettings 上锁（Shield），Shield 扩展提供遮罩文案。
  2. 视频号：iOS 没有无障碍读屏接口，改用 **DNS-only 的半透明 Packet Tunnel 扩展**识别视频号域名，按「活跃分钟」近似计量，超额后对该域名返回 NXDOMAIN（新域名解析失败 → 视频号加载失败，聊天/支付不受影响）。
  3. 账本、事件、待发推送队列放在 App Group（`group.com.sjcj.guard`）的 UserDefaults 里，由主 App、Monitor、Tunnel 三个进程共享。

## 2. 仓库结构

```text
GuardIOS/
├── README.md                       # 本文件
├── HANDOFF.md                      # Windows → Mac 交接包（签名、构建、真机联调清单、CI）
├── setup-xcodegen-on-mac.md        # Mac/CI 上生成工程的简要说明
├── project.yml                     # XcodeGen 工程定义（4 个 target、capability、scheme）；生成的 .xcodeproj 不入库
├── .gitignore                      # 忽略 *.xcodeproj、build/、*.entitlements 生成产物等
├── .github/workflows/ios.yml       # CI：macos-15 + Xcode 16.4 无签名编译 + GuardCore swift test
├── config/
│   └── finder_domains.json         # 视频号域名清单（初版 2 条域名，未经真机校准）
├── docs/
│   ├── API_NOTES.md                # Windows 盲写时核对过的 Apple API 签名备忘（FamilyControls/DeviceActivity/NE…）
│   └── W1_CALIBRATION.md           # W1 域名校准 SOP（G0 预验证、A/B/C 三段抓包、B−A−C 差集、定稿与热更新）
├── references/
│   └── AdGuard_TunnelProvider.swift # 参考源码（AdGuard for iOS 的 PacketTunnelProvider）
├── tools/
│   ├── swift.cmd / swift_env.ps1   # Windows 上调用 Swift 工具链的包装脚本（VS 2022 Build Tools + Swift 6.4.3）
│   └── w1/                         # W1 抓包工具（sni_tshark.ps1、mitm_sniffer.py、diff_domains.py、make_demo_samples.py、README.md、demo_out/）
├── GuardCore/                      # 跨平台纯逻辑 SwiftPM 包（仅 import Foundation）
│   ├── Package.swift
│   ├── Info.plist                  # SwiftPM 用来生成测试资源包（GuardCoreTests 资源包）
│   ├── Sources/GuardCore/          # QuotaEngine / ActiveMinuteBucket / DomainMatcher / DNSParser / SNIParser / ConfigStore / PushPayload / GuardCoreResource
│   └── Tests/GuardCoreTests/       # 8 个测试文件共 54 个测试 + TestSupport.swift + Fixtures/（合成样本，见其 README）
├── GuardIOS/                       # 4 个 target 的源码
│   ├── App/        # 主 App：GuardIOSApp、AppModel、ContentView、FinderModels(SharedKeys)、LedgerStore、AppGroupStore、TunnelControl
│   ├── Monitor/    # DeviceActivityMonitorExtension.swift
│   ├── Shield/     # ShieldConfigurationExtension.swift、ShieldActionExtension.swift（未挂载，仅留存）
│   └── Tunnel/     # TunnelProvider.swift（PacketTunnelProvider）
└── (xcodegen generate 之后才会出现 GuardIOS.xcodeproj、各 target 的 Info.plist 与 *.entitlements，不入库)
```

各 target 的源码目录里**没有** Info.plist / .entitlements 文件：它们由 `project.yml` 的 `info:` / `entitlements:` 块在 `xcodegen generate` 时自动写出。

## 3. 组件说明

### 3.1 GuardCore（纯逻辑包，54 个单测）

`GuardCore/` 是 SwiftPM 包（`swift-tools-version:5.9`，平台 macOS 12 / iOS 16），仅依赖 Foundation，因此在 Windows 上可以完整 `swift test`。`project.yml` 通过本地 SwiftPM 包（`packages: GuardCore: { path: GuardCore }` + 各 target `dependencies: - package: GuardCore`）引用，4 个 target 里 `import GuardCore` 可用；同一个 `Package.swift` 也供 CI 的 `core-tests` job 跑 `swift test`。

| 模块 | 职责 |
|---|---|
| `QuotaEngine.swift` | 配额状态机 `normal < 80% warning < 100% exceeded`（分钟与秒两种整数判定，`limit ≤ 0` 表示不限）；`QuotaCategory`（shortVideo / games / finder / sharedOther，rawValue `short_video`/`games`/`finder`/`other_shared`；sharedOther 与 Android 的共用池类别对齐（iOS 不逐 App 计量，仅估计用））；`DailyQuotaLedger`（日期键、账本、`notifiedLevel` 只升不降、`exceedCount`、跨日 `resetIfNeeded`）；`DayKey` 日期工具 |
| `ActiveMinuteBucket.swift` | 60 秒桶 × 字节阈值 → 活跃分钟。桶号 = `ts / 60`，进入新桶时结算上一桶（`bytes ≥ bytesPerBucket` 记 1 分钟），空桶不计，乱序累加到当前桶，`flush()` 结算当前桶，`reset()` 清零 |
| `DomainMatcher.swift` | 视频号域名匹配：精确域名或 `.suffix` / `*.suffix` 后缀（大小写无关、忽略结尾点）；`ambiguousDomains` 默认不计；`IPDomainMap` DNS 应答 A 记录 → IP→域名映射（带 TTL 过期） |
| `DNSParser.swift` | RFC 1035 解析（名称压缩指针、A/CNAME 答案，容忍损坏报文）；`buildNXDomain(for:)` 构造 NXDOMAIN 应答；`buildAnswer` 构造测试应答 |
| `SNIParser.swift` | TLS ClientHello → SNI 纯字节解析（ECH 时返回外层 public_name）。DNS-only 隧道下**未接入**，留给将来全流量版本 |
| `ConfigStore.swift` | `GuardConfig`（`finder_domains.json` 模型，缺省字段回退默认值）与 `ConfigStore` 热更新：校验 → 版本严格递增才接受 → 备份旧版 → 落盘，`rollback()` 回滚 |
| `PushPayload.swift` | `PushConfig`（barkKey / ntfyTopic / wecomKey / ntfyServer）与 Bark、ntfy、企业微信机器人三种请求构造（企业微信 key 长度校验 36；**2026-12-23 与 Android 版同步改 `msgtype: text` 纯文本**，微信里直接显示文字，不再出现「暂不支持此消息类型」链接）；`dailyReportText` 日报文本 |
| `GuardCoreResource.swift` | 在多个 Bundle 中探测 `finder_domains.json`（iOS 工程里不使用 `Bundle.module`） |
| `PacketBuilder.swift` | 纯字节级 IPv4/UDP 包构造与解析（`PacketTools` 校验和/伪首部/IPv4 头、`PacketParser.parse`/`buildUDP`、`ParsedPacket`）——从 Tunnel 扩展提取，使隧道最易错的报文编解码可在 Windows 单测；Tunnel 只保留 socket/隧道 I/O |

单测（`GuardCore/Tests/GuardCoreTests/`，共 60 个）：`QuotaEngineTests` 7（含 sharedOther 阈值回归，默认共用池 30 分钟 + 游戏 30 分钟；另 PoolQuotaTests 5 项覆盖防重复计数、手动覆盖、回执和桥接）、`ActiveMinuteBucketTests` 9、`DomainMatcherTests` 6（含 `IPDomainMap`）、`DNSParserTests` 7、`SNIParserTests` 7、`ConfigStoreTests` 6、`PushPayloadTests` 6（企业微信纯文本）、`PacketBuilderTests` 7（校验和测试向量经独立 Python 实现交叉验证；buildUDP→parse 往返；分片/IPv6/截断拒绝；TCP 解析）。`Fixtures/` 中 `hello_finder.bin`、`hello_wechat.bin`、`answer.bin` 是结构合法的**合成**样本（非真机抓包），`finder_domains.json` 与 `config/` 同源。

### 3.2 主 App（`GuardIOS/App`，SwiftUI，iOS 16+，仅 iPhone 竖屏）

- 启动：`GuardIOSApp` 创建 `AppModel`，启动时刷新授权状态、初始化隧道（若期望开启但未连接则重连）、注册监控；回到前台（`applicationDidBecomeActive`）刷新状态并在 VPN 未连通时补发推送。
- 三个 Tab（`ContentView`）：
  1. **管控**：屏幕使用时间授权（`AuthorizationCenter.shared.requestAuthorization(for: .individual)`）、监控对象（`FamilyActivityPicker` 选择短视频 App / 游戏类别 / 域名，保存后重新注册监控）、每日额度（2026-12-25 默认 **其他共用 30 分钟**、**游戏 30 分钟**，老用户存储值保留；只有无已有配额键的新安装写入 30/30。iOS 共用池是短视频阈值与视频号 DNS 活跃分钟的估算，不逐 App、不是两块平方相加；≤0 表示不限）、监控注册状态与「重新注册监控」、视频号隧道开关与「只计量 / 超额丢包（阻断模式）」、视频号域名配置摘要。
  2. **报表**：今日账本（其他共用 = 短视频 + 视频号合计、游戏分钟数、分项明细、视频号查询计数、规则模式）、阈值事件最近记录（新的在前，最多 100 条）、「发送测试推送」。
  3. **设置**：推送配置（Bark Key、ntfy 主题、ntfy 服务器、企业微信 Key，「保存推送配置」）、视频号域名配置的可选远程 URL（`finder_domains_remote_url`，「保存远程 URL」；留空并保存 = 移除，Tunnel 每小时拉取）、App Group 存储状态与「重新读取 App Group 数据」、版本、系统信息、设备端说明/已知限制。
- `AppModel.registerMonitoring()`：`stopMonitoring()` 后 `startMonitoring(.daily, during: 每日 00:00–00:00 全天 repeats, events:)`，事件名为 `shortVideo` / `games`，阈值为对应配额分钟；选择集为空的事件跳过；两个事件都为空时仍注册空 events 的日程以驱动 Monitor 的日重置。
- `TunnelControl`：封装 `NETunnelProviderManager`（provider = `com.sjcj.guard.GuardIOS.TunnelExt`，serverAddress `GuardApp`，描述 `视频号计量隧道`），首次开启会弹系统「允许添加 VPN 配置」。
- **通知授权**：`GuardIOSApp.swift` 的 `GuardAppDelegate.application(_:didFinishLaunchingWithOptions:)` 在启动时调用 `UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])`，为 Monitor / Tunnel 发出的本地通知取得权限（首启弹窗）。该文件近期被并发修改，构建前请确认该调用仍在。

### 3.3 Monitor 扩展（`GuardIOS/Monitor/DeviceActivityMonitorExtension.swift`）

约束：扩展生命周期短、内存受限，全部同步代码、不 import SwiftUI、不发网络请求。`GuardCore` 只使用 `QuotaEngine`。读写的 App Group 键与 `SharedKeys` 一致（扩展内用本地常量重复一份）。

| DeviceActivityMonitor 回调 | 行为 |
|---|---|
| `intervalDidStart`（每日 00:00 日程开始） | 清空默认 `ManagedSettingsStore()` 与命名 store `ManagedSettingsStore(named: "guard")` 的全部设置（次日 0 点解锁）；写 `last_interval_start`；清理非今日的防抖键 `notified_*`；写「今日账本」（`date`=今天、短视频/游戏分钟清零、同步三个限额与 `tunnelEnabledForFinder`，视频号子对象仅在其日期不是今天时清零）；发 Darwin 通知 `GuardLedgerDidChange` |
| `intervalDidEnd` | 只记录 `last_interval_end` |
| `eventDidReachThreshold`（`shortVideo` / `games`） | ① 上锁：`shortVideo` → 两个 store 的 `shield.applications = selection.applicationTokens`；`games` → `shield.applicationCategories = .specific(selection.categoryTokens)`；② 追加 `threshold_events` 日志；③ 账本写入（到额时已用分钟按额度记录）+ `events` 追加 `level: "exceeded"` 事件；④ 同一天同一事件只发一次：本地通知（「GuardApp 到额」/「今日额度已用完，已上锁」）+ `pending_pushes` 入队 |
| `eventWillReachThresholdWarning` | 只预警不上锁（上锁只在 `eventDidReachThreshold`）；`threshold_events` 记 `shortVideo.warning` 等；`events` 追加 `level: "warning"`（「已用 80%（约 N/M 分钟）」）；本地通知「GuardApp 预警：已用 80%」+ `pending_pushes` 入队（每日每事件一次） |

Monitor 发的本地通知与入队的待发推送来自同一次回调（文案相同），推送由 Tunnel 进程异步发送。

### 3.4 Shield 遮罩（`GuardIOS/Shield`）

- `ShieldConfigurationExtension`（`com.apple.ManagedSettingsUI.shield-configuration-service` 的 principal class）：对应用、类别内应用、网页域、类别内网页域返回同一配置——
  - 标题：「今日额度已用完」
  - 副标题：「明天 0 点自动解锁，或联系管理员」
  - 主按钮：「知道了」（蓝色），无次按钮，图标 `hourglass`，`systemMaterial` 模糊背景。
- `ShieldActionExtension.swift` 已写好（主/次按钮都返回 `.close`，不做延时放行），但 `project.yml` 里 ShieldExt 只声明 `ShieldConfigurationExtension` 为 principal class，**该文件不挂载**，只是留给将来单独建 target。
- ShieldExt 不 import FamilyControls → 只有 App Groups entitlement，没有 family-controls。

### 3.5 Tunnel 扩展（`GuardIOS/Tunnel/TunnelProvider.swift`，`NEPacketTunnelProvider`）

- **DNS-only 半透明隧道**：接口地址 `10.8.0.1/32`，`includedRoutes` 只有虚拟 DNS 地址 `10.8.0.2/32`，`dnsSettings = NEDNSSettings(servers: ["10.8.0.2"], matchDomains: [""])`。接口地址与 DNS 地址分开（避免发往接口自身地址的包被系统本地交付而不进入 packetFlow，导致隧道收不到任何 DNS 查询）。除 DNS 外的流量不经过隧道，聊天/支付/其他 App 照常走 Wi-Fi/蜂窝；只处理发往 10.8.0.2 的 IPv4/UDP DNS 查询，其它包忽略。
- **每个 DNS 查询**：
  - 用 `DNSParser` 取查询域名，`DomainMatcher`（来自 App Group `finder_domains_json`，缺省用 `GuardConfig.defaultConfig`）匹配；
  - 命中：`ActiveMinuteBucket(bytesPerBucket: 1).feed(ts, len: 1)` 记一次访问（任一 60 秒桶内有命中即 1 活跃分钟）；若 `rule_mode == "block"` 且额度 > 0 且 `今日活跃分钟 ≥ quota_finder_minutes` → 回 `DNSParser.buildNXDomain`（并记到额事件/通知/推送），该域名随后 2 分钟内的重复查询直接 NXDOMAIN；`meter` 模式只计量不拦截；否则转发上游；
  - 未命中：BSD UDP socket 转发上游（223.5.5.5 / 119.29.29.29，每个上游 poll 1.5 s 超时）；应答 A 记录 `IPDomainMap.ingest`；若应答的 CNAME/记录名命中视频号域名，同样计数并遵守超额条件；
  - 转发失败则丢弃该查询（客户端会重试）。
- **定时任务**（每秒 tick，内部节流）：
  - 每 10 秒：热加载 `finder_domains_json`、`quota_finder_minutes`、`rule_mode`；清理过期 IP 映射；落盘状态与 `ledger.finder`；23:50 之后（每天一次）生成日报并推送；
  - 每 30 秒：`pending_pushes` 队列（最多同时 4 条），用 `PushPayload.requests` + `URLSession` 发 Bark/ntfy/企业微信，所有通道成功才删除该条目，失败留待重试；
  - 分钟切换：结算当前桶（`flush`），80% → 「GuardApp 预警：已用 80%」事件 + 本地通知 + 入队推送；100% → 「GuardApp 到额」事件 + 本地通知 + 入队推送（每级别每天一次）；
  - 每 1 小时：若 App Group 有 `finder_domains_remote_url`（https/http）则拉取候选配置，经 `ConfigStore.validate` 校验且版本号不降级时写入 `finder_domains_json`。
- **日报**：`PushPayload.dailyReportText` 文本（日期、视频号活跃分钟与查询次数即 bytes、短视频/游戏是否到额、今日最多 12 条事件摘要），同时存到 `last_report_text`。
- Tunnel 自身发起的 DNS 上游查询与 URLSession 推送由系统强制走物理网卡，不会回环进本隧道（见 `docs/API_NOTES.md` §5）。

## 4. App Group 与共享 key

App Group：`group.com.sjcj.guard`（entitlements：`com.apple.security.application-groups`；4 个 target 都有）。存储为 `UserDefaults(suiteName:)`；`AppGroupStore` 打开失败时降级到 standard 并在 UI 提示。

### 4.1 共享 key 表（以 `GuardIOS/App/FinderModels.swift` 的 `SharedKeys` 为准）

| key | 类型 | 写入方 | 读取方 | 说明 |
|---|---|---|---|---|
| `selection` | JSON `FamilyActivitySelection` | 主 App | Monitor | 选择集 |
| `quota_other_minutes` | Int | 主 App | Monitor / Tunnel | 「其他共用」额度（分钟），默认 35；改它时同时写下面两把分项 key（Android 版 `other_shared` 对齐） |
| `quota_short_minutes` / `quota_games_minutes` / `quota_finder_minutes` | Int | 主 App | Monitor / Tunnel | 设备侧分项每日配额（分钟），≤0 不限；默认 35 / 20 / 35（旧版本 40/60/20 的 App Group 数据在首次启动时迁移为 35/20） |
| `bark_key` / `ntfy_topic` / `wecom_key` / `ntfy_server` | String | 主 App | 主 App、Tunnel | 推送配置；`ntfy_server` 默认 `https://ntfy.sh` |
| `tunnel_enabled` | Bool | 主 App | Monitor / Tunnel | 期望的隧道开关 |
| `rule_mode` | String | 主 App | Monitor / Tunnel | `meter`（只计量，默认）/ `block`（超额时 NXDOMAIN 拦截）；Monitor 只抄进账本 `thresholdMode`，拦截由 Tunnel 执行 |
| `ledger` | JSON `DailyLedger` | 主 App、Monitor、Tunnel | 主 App、Tunnel | 今日账本（见 4.2） |
| `events` | JSON `[LedgerEvent]` | 主 App、Monitor、Tunnel | 主 App、Tunnel | 最近事件，新的在前，最多 100 条 |
| `pending_pushes` | JSON `[{title, body, at}]` | Monitor、Tunnel | Tunnel | 待发推送；Tunnel 发成功后删除；同 title+body 去重 |
| `threshold_events` | JSON `[{event, at, date}]` | Monitor | 主 App | 阈值日志，最多 200 条 |
| `last_interval_start` / `last_interval_end` | Date | Monitor | — | 日程起止时间 |

Tunnel 侧另有（`TunnelProvider.swift` 的 `AppGroupKeys`）：`finder_domains_json`（GuardConfig JSON，主 App 启动时把 bundle 配置写入，版本不旧于现有值时不覆盖）、`finder_domains_remote_url`、`finder_domains_last_fetch`、`finder_active_minutes_today`、`finder_bytes_today`、`video_date`、`finder_ledger`、`last_report_date`、`last_report_text`、`last_report_push_date`。Monitor 侧另有防抖布尔键 `notified_<事件>_<yyyy-MM-dd>`、`notified_<事件>.warning_<yyyy-MM-dd>` 与 `last_event_<事件>`。

### 4.2 JSON 结构（与 `LedgerStore.swift`、Monitor、Tunnel 代码核对一致）

`ledger`（`DailyLedger`，所有字段读时缺省回退默认值）：
```json
{
  "date": "2026-12-16",
  "shortVideoMinutes": 0,
  "gamesMinutes": 0,
  "shortVideoLimitMinutes": 40,
  "gamesLimitMinutes": 60,
  "finderLimitMinutes": 20,
  "tunnelEnabledForFinder": true,
  "finder": {
    "date": "2026-12-16",
    "minutes": 3,
    "bytes": 57,
    "thresholdMode": "meter",
    "lastUpdated": 1797350400.0
  }
}
```
- `finder.minutes` = 今日活跃分钟；`finder.bytes` = 今日命中视频号域名的 DNS 查询次数（当前 = `bucket.totalBytes`，每次命中 feed 1）；`thresholdMode` = 写入时的 `rule_mode`；`lastUpdated` = unix 秒。
- 短视频/游戏分钟数只在阈值事件时写入，值 = 额度（原始用量拿不到）。
- Monitor 与 Tunnel 都采用「读-改-写整对象」的方式更新 `ledger`（Monitor 保留未知字段；Tunnel 只替换 `finder`、`finderLimitMinutes`、`tunnelEnabledForFinder`）。两者并发写时后写者覆盖，`finder` 子对象可能被 Monitor 的旧副本覆盖，反之亦然（已知竞态，见 §7）。
- 主 App 读取时若 `date` 不是今天则显示清零后的今日账本（不写回）。

`events`（`[LedgerEvent]`，插入头部，最多 100 条）：
```json
[
  {
    "id": "UUID 字符串",
    "date": "2026-12-16",
    "timestamp": 1797350400.0,
    "category": "shortVideo",
    "level": "exceeded",
    "message": "短视频今日额度已用完，已上锁"
  }
]
```
- `category`：`shortVideo` / `games` / `finder`；`level`：`warning`（80%）/ `exceeded`（100%）。
- 主 App 读取时兼容 NDJSON（每行一条对象）。

`pending_pushes`（`[PendingPush]`）：
```json
[ { "title": "GuardApp 到额", "body": "短视频今日额度已用完，已上锁", "at": 1797350400.0 } ]
```
- `at` 为入队时间（unix 秒）。Monitor 上限 30 条、Tunnel 上限 50 条（超出截取末尾）；Tunnel 读取兼容 JSON 字符串形式；写回为 JSON 数据，空数组时删除该键。
- 同 `title|body` 的条目不会重复入队。

`threshold_events`（Monitor 写）：`[{ "event": "shortVideo", "at": 1797350400.0, "date": "2026-12-16" }]`，预警事件为 `shortVideo.warning` 形式。

## 5. 本地构建

### 5.1 Windows：运行 GuardCore 单测

前提：VS 2022 Build Tools（C++ 工作负载）+ Windows SDK + Swift for Windows 工具链。本机已装（Swift 6.4.3 位于 `C:\Users\sjc\AppData\Local\Programs\Swift`，`tools/swift.cmd` 已指向它）。在命令提示符（cmd）中：
```bat
cd /d C:\Users\sjc\DSH20261213\GuardIOS\GuardCore
cmd /c "C:\Users\sjc\DSH20261213\GuardIOS\tools\swift.cmd test"
```
`tools/swift.cmd` 会先调用 `VsDevCmd.bat -arch=amd64`，再设置 Swift 工具链的 PATH / SDKROOT / DEVELOPER_DIR，然后执行传入的参数。已知结果：54 个测试全部通过。`.build/` 为本地构建产物，不入库。

### 5.2 Mac：生成工程并运行（详见 HANDOFF.md）

```bash
cd GuardIOS
xcodegen generate      # 读取 project.yml，生成 GuardIOS.xcodeproj、各 target 的 Info.plist 与 *.entitlements
open GuardIOS.xcodeproj
```
需要 Xcode 16.4（Intel i5 Mac 的上限版本）与 XcodeGen ≥ 2.38.0（`project.yml` 中 `minimumXcodeGenVersion: 2.38.0`）。`DEVELOPMENT_TEAM` 目前为空，需在 Xcode 中为 4 个 target 选择 Team，或在 `project.yml` 填入 Team ID 后重新生成。

### 5.3 Windows 静态校验脚本：`python tools/check_project.py`

检查 `project.yml`（target/依赖/包/entitlements/Info 键）、`Package.swift`、bundle id/App Group 一致性、`ios.yml` 引用的 scheme 等断言；当前本机输出 **PASS 97 / FAIL 0 / WARN 3**（WARN：MonitorExt/ShieldExt/TunnelExt 未声明 resources ×3；xcodegen 生成的 Info.plist/entitlements 被识别为生成物、不再误报），报告见 `docs/PROJECT_CHECK.md`（用 `python3 tools/check_project.py --report docs/PROJECT_CHECK.md` 重新生成）。

### 5.4 用手写命令复现 CI 的无签名编译（可选，macOS 终端）

```bash
xcodegen generate --spec project.yml
xcodebuild -project GuardIOS.xcodeproj -scheme GuardIOS -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```

## 6. CI（`.github/workflows/ios.yml`）

- 触发：push、pull_request、workflow_dispatch；并发组 `ios-${{ github.ref }}`，新推送取消旧运行。
- `build` job（`macos-15`，超时 45 分钟）：checkout → `maxim-lobanov/setup-xcode@v1` 选 Xcode `16.4` → 打印 `xcodebuild -version` / `swift --version` / `sw_vers` → 无 `xcodegen` 时 `brew install xcodegen` → `xcodegen generate --spec project.yml` → `xcodebuild -project GuardIOS.xcodeproj -scheme GuardIOS -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build > xcodebuild.log 2>&1` → 始终打印 error 行、warning 行（前 200 行）与日志末尾 120 行 → 上传 artifact `xcodebuild-log`（`xcodebuild.log` + `build/Logs/Build/*.xcactivitylog`，保留 14 天）。
- `core-tests` job（`macos-15`，超时 20 分钟）：选 Xcode 16.4 → 在 `GuardCore/` 目录 `swift test`。
- **现状：CI 已在 GitHub 上实际运行并通过**（最新 `40a6ab8` 的 run 50666538905：`build` 与 `core-tests` 两个 job 均 success；此前 `8573cfd` / `a2c61fe` / `8442690` / `318d7b9` 亦 success；`54f2f38` 的 run 50666373013 build job 失败，原因 `DispatchQueue.async(flags: .concurrent)` 在 iOS SDK 下 `DispatchWorkItemFlags` 无 `.concurrent`，已在 `40a6ab8` 改为 `upstreamQueue.async { }` 修复）。
- 本机 Mac 上 Xcode 仍未安装，`xcodebuild` / `swift test` 尚不能在本机复现（`scripts/mac/xcode_ready_check.sh` 与 `docs/REAL_DEVICE_TEST_PLAN.md` 为装好 Xcode 后的步骤）。

## 7. W1 域名校准工具（`tools/w1/`）

说明见 `tools/w1/README.md` 与 `docs/W1_CALIBRATION.md`。要点：

| 工具 | 作用 |
|---|---|
| `sni_tshark.ps1` | 主通道：tshark 抓 Windows 网卡，提取 TCP 443 TLS ClientHello 与 UDP 443 QUIC Initial 的 SNI，统计每域名包数/字节数，输出 `domains.txt` / `domains.json` / `sni.jsonl` |
| `mitm_sniffer.py` | 辅通道：mitmproxy addon，记录 CONNECT 主机 + SNI（装 CA 后还有解密后的 URL）到 `mitm.jsonl` |
| `diff_domains.py` | 合并 A/B/C 三段，计算 B − A − C 视频号候选域名并输出候选 JSON |
| `make_demo_samples.py` | 生成演示样本并跑通 `diff_domains.py`（无需手机；`demo_out/` 为自带演示输出） |

当前 `config/finder_domains.json`（`config_version: 1`，`wechat_version: "uncalibrated"`，`calibrated_at: "2026-12-16"`）：`channels_domains` = `finder.video.qq.com`、`channels.weixin.qq.com`；`ambiguous_domains` = `mpvideo.qpic.cn`（公众号视频，默认不计）；`byte_threshold_per_min` = 204800。**该清单未经真机抓包校准**；校准 SOP 含 AdGuard G0 预验证与 A（聊天 10 分钟）/B（视频号 10 分钟）/C（朋友圈+公众号 5 分钟）三段抓包。

## 8. 已知限制

1. **DNS-only 隧道**：只接管 DNS（IPv4/UDP 53），不做用户态 TCP 转发，不接管普通流量。
2. **无全流量字节计量**：与路线 §4.1 的字节级计量不同，拿不到视频流字节；视频号分钟账 = 「该 60 秒内是否有命中视频号域名的 DNS 查询」的近似值（`ActiveMinuteBucket(bytesPerBucket: 1)`）。DNS 缓存（TTL 内不重复查询）会低估，后台静默刷新会高估；`config/finder_domains.json` 的 `byte_threshold_per_min` 目前未被 Tunnel 使用。是否升级为全流量隧道 + 字节计量（并接入 `SNIParser`）留待 M2 真机阶段评估。
3. **拦截是 DNS 层 NXDOMAIN**：超额后视频号的新域名解析失败 → 加载失败/转圈；已缓存的 IP、已建立的连接、IP 直连、DoH/DoT（系统私有 DNS、部分浏览器）不经过本隧道，存在漏网。**验证 DNS 是否走隧道**：VPN 连接后用 `nslookup` 查 `finder.video.qq.com` → 有解析结果且 App Group `finder_bytes_today` / `ledger.finder.bytes` +1；若恒为 0 先看 Console `GuardTunnel` 与 `makeNetworkSettings` 的 `includedRoutes`（应为 `10.8.0.2/32`）。
4. **IPv6 未接管**：隧道只配 IPv4 接口地址（`10.8.0.1/32`）和 IPv4 DNS（`NEDNSSettings(servers: ["10.8.0.2"])` + `matchDomains = [""]`，系统把所有域名的 DNS 查询交给它；虚拟 DNS 地址 `10.8.0.2` 与接口地址分开，路由只含 `10.8.0.2/32`），IPv6 侧的 DNS 查询与流量不计不拦；IPv6-only 网络下的行为需真机确认。
5. **QUIC/ECH**：不接管 UDP 443，QUIC 流量本身不经隧道；本实现不对 QUIC 做 SNI 解析。ECH 会把 SNI 换成外层 public_name，`SNIParser` 也只能拿到外层域名（隧道目前未使用 SNIParser）。UDNS/DoH 绕过同理。
6. **性能**：上游 DNS 查询在独立的并发队列（`upstreamQueue`）上异步完成，不在 netQueue 上阻塞，慢查询也不会排队等待其它查询（每个上游最多 1.5 s，两个上游合计最多约 3 s；poll 等待只累计真正超时无响应的时间）；netQueue 只做内存中的应答记录与回注。
7. **扩展内存/生命周期限制**：Monitor / Tunnel 扩展由系统按需调度或常驻，内存受限；Monitor 全部同步、不在扩展内发网络请求（推送交给 Tunnel）。
8. **时间精度**：短视频/游戏只有系统阈值事件（80% / 100%），没有逐 App 精确时长；账本中到额时已用分钟 = 额度。
9. **通知**：本地通知依赖主 App 先请求通知权限；`GuardIOSApp.swift` 启动时会请求（首启弹窗），需真机确认已授权（见 HANDOFF M1）。
10. **域名清单未校准**；微信大版本更新后域名可能变化。

### 代码与文档/预期不一致之处（Windows 盲写遗留，需在 Mac 侧确认）

- **`rule_mode` 默认是 `meter`**：默认只计量，不拦截；需要超额 NXDOMAIN 时由用户在「管控」页打开「超额丢包（阻断模式）」。（该逻辑近期被并发修改过：早期版本无论模式都会拦截，以构建用的源码为准。）
- **`quota_*_minutes` = 0**：主 App 文案写「额度 ≤ 0 表示不限」。视频号侧已按「键不存在才回退默认 35，显式 0 = 不限」实现；短视频/游戏侧 Stepper 若允许调到 0，`registerMonitoring()` 会跳过对应事件（即不上锁也不预警），日重置日程仍会注册。
- **共用池（2026-12-25 对齐 Android 的默认值）**：Android 的 `other_shared` = 短视频 + 视频号 + 小红书/快手/斗鱼合计 30 分钟，游戏 30 分钟。iOS 的「其他共用」只估算短视频阈值事件与视频号 DNS 活跃分钟；小红书/快手/斗鱼无法在 iOS 逐 App 计量。两次分项到额按同一池判定，不能把估算分钟简单相加。远程「视频断网 / 游戏断网 / 临时放行」在 iOS 只操作 Screen Time 显示（Shield），**不是按 App 阻断联网**；实际到额由 Screen Time 阈值上锁。Android 的自动断网仍由安卓本地 VPN 执行，Pi 可强制覆盖优先；iOS 不冒充 Per-App VPN。
- **域名配置热更新**：主 App 启动时把 bundle 内 `finder_domains.json` 写入 App Group `finder_domains_json`；设置页「视频号域名配置（可选远程更新）」可填 `finder_domains_remote_url`（http/https，留空并保存 = 移除）——Tunnel 每小时拉取该 URL 的 JSON，经 `ConfigStore.validate` 校验且版本号不降级才写入 `finder_domains_json`。（`docs/W1_CALIBRATION.md` §4 提到的键名以 App Group `finder_domains_remote_url` 为准。）
- **`guard` 命名 store**：Monitor 在默认 store 与命名 store `guard` 两处都上锁、都清空；主 App 没有读取或使用 `guard` store。
- **Monitor 里的 `QuotaEngine`**：仅用 `QuotaEngine.warningMinutes(for:)` 计算 80% 预警分钟数（近期代码已从原来的恒等校验改为实际使用）。
- `docs/API_NOTES.md` §6 的文件布局（AppState.swift / SelectionPickerView.swift / ReportView.swift 等）是早期规划，实际代码合并为少数几个文件，以 `project.yml` 的 sources 为准。
- 主 App 设置页声称「主 App 打开时可用 URLSession 直接发推送（发布补报）」，实际只有「发送测试推送」与前台 `sendCatchUpPushIfNeeded`（仅在 VPN 未连通、今日有超额事件且当天未补报过时，发一条「GuardIOS 今日到额补报」）；Monitor 入队的 `pending_pushes` 要等 Tunnel 进程运行（VPN 已连接）才会被发送，VPN 未开启期间只留在队列中（上限：Monitor 30 条 / Tunnel 50 条）。

## 9. 安全与合规提示

- **VPN 开关可由机主手动关闭**：隧道在系统「设置 → 通用 → VPN 与设备管理」可见，用户可随时断开；Always-on VPN 需要受监管（Supervised）或 MDM 设备，本方案不具备。
- **仅自用开发签名**：需要付费 Apple Developer Program 账号；使用个人 Team 的开发签名安装到自己的设备，证书有效期与重签到期后 App 会失效。不做分发、不上架。
- **Family Controls 授权**可被用户在「屏幕使用时间」中撤销；撤销后 Token 失效，需重新授权并重新选择。
- **数据不出本机**：账本、事件、推送配置都只存在本机 App Group；无登录、无云端。**推送 Key（Bark / ntfy / 企业微信）是本机密钥，不要写进仓库、提交记录、截图或文档**。`config/finder_domains.json` 只是域名清单，可公开。
- **推送由第三方服务承载**：默认 ntfy 公共服务器 `https://ntfy.sh`，Bark 与 企业微信机器人 的报文会经过对应服务商；敏感信息不要放进推送正文。
- **DNS 上游**：隧道把 DNS 转发到 223.5.5.5 / 119.29.29.29，查询域名会暴露给这两个公共 DNS。
- **合法使用**：该 App 是自我约束工具；若用于对他人设备的管控，需要遵守当地法律和设备所有者的知情同意；不要利用它规避他人的控制或绕过机构/家长管控。
- **再分发**：`references/AdGuard_TunnelProvider.swift` 是参考实现，仅供学习，其许可证条件需在再发布前核对；仓库内的 App 代码为自写。

## 10. 相关文档

- `HANDOFF.md`：Windows → Mac 交接包（必做前提、逐条命令、真机联调清单 10 项、GitHub CI 步骤、风险与待办）。
- `setup-xcodegen-on-mac.md`：Mac/CI 生成工程的简要步骤。
- `docs/API_NOTES.md`：盲写 API 备忘。
- `docs/W1_CALIBRATION.md`：W1 域名校准 SOP。
- `<repo_root>/../iOS管控Windows先行开发技术路线.md`、`<repo_root>/../短视频管控iOS技术路线.md`：技术路线原文。
