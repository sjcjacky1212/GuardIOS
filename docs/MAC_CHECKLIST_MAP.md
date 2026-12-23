# HANDOFF_MAC §4 联调清单 → 代码入口映射（Mac 侧接手用）

> 由接手 agent 生成（2026-12-21）。用途：真机上过 §4 的 10 项时，
> 每一项能直接看到「点哪里 / 读写哪个 App Group key / 预期 / Console 搜索关键字」。
> 代码位置以本仓库当前 `main` 为准，行号可能随修改漂移，用文件名+符号名检索更稳。

约定：App Group = `group.com.sjcj.guard`（`GuardIOS/App/FinderModels.swift` 的 `SharedKeys`）。
Console.app 连接 iPhone 后搜索 `Guard` / `GuardTunnel` / `DeviceActivity` / `GuardApp`。

| # | 清单项 | App 内入口（点击路径） | 涉及 App Group key / 存储 | 预期表现 | 排查关键字（Console） |
|---|---|---|---|---|---|
| 1 | 授权 | 管控页 → 「授权」按钮（`ContentView.swift` 管控 Tab；动作在 `AppModel.swift` 的 `requestAuthorization`，`AuthorizationCenter.shared.requestAuthorization(for: .individual)`） | `authorizationStatus` 由 `AuthorizationCenter.shared.authorizationStatus` 读取；未持久化到 App Group | 状态变「已授权」；撤销授权后 token 失效提示（`AppModel` 的 `updateAuthorizationStatus` 分支） | `FamilyControls`、`requestAuthorization` |
| 2 | 选择器持久化 | 管控页 → 监控对象 → `FamilyActivityPicker`（`ContentView.swift` 的 `sheet` 绑定 `pickerSelection`，保存时调 `AppModel` 的 `saveSelection`） | key `selection`（`FamilyActivitySelection` 经 `JSONEncoder` 编码为 `Data`）；Monitor 用 `loadSelection()` 读取 | 杀 App 重启后 `pickerSelection` 恢复（`AppModel.init` 读 `selection`） | `selection`、`JSONDecoder` |
| 3 | 阈值上锁 | 管控页把「短视频」Stepper 调到 2 → 保存 → 刷抖音 2 分钟 | 写 `quota_short_minutes`；`registerMonitoring()` 用 `DeviceActivityCenter().startMonitoring(.daily, during: 00:00–00:00（全天，repeats）, events: [shortVideo: threshold 2min, games: ...])` | 到 2 分钟出现 Shield：App 图标变暗/点击出遮罩；Monitor 在 `eventDidReachThreshold` 写 `ManagedSettingsStore().shield.applications = selection.applicationTokens` 与命名 store `guard` | `DeviceActivity`、`eventDidReachThreshold`、`ManagedSettings`、`Shield` |
| 4 | 遮罩文案 | 同 #3，点击被锁 App | 无（ShieldExt 读系统 ShieldConfiguration，不读 App Group） | 标题「今日额度已用完」、副标题「明天 0 点自动解锁，或联系管理员」、主按钮「知道了」，无次按钮，图标 hourglass | `ShieldConfiguration`、`ShieldExt` |
| 5 | 日重置 + 15 分钟下限 | 等 0 点，或临时改系统时间（注意：改时间会影响 DeviceActivity 调度，实验后恢复） | Monitor `intervalDidStart` → 清默认 store 与 `guard` 命名 store、写 `last_interval_start`、清理非今日 `notified_*`、写今日账本（`ledger`） | 0 点后 Shield 消失（`clearAllSettings`）；`last_interval_start` 更新 | `intervalDidStart`、`clearAllSettings` |
| 6 | 80% 预警 | 把短视频阈值设 10 分钟 → 刷到 8 分钟 | Monitor `eventWillReachThresholdWarning` → 本地通知「GuardApp 预警：短视频已用 80%」（游戏/视频号标题按类别区分）+ `events` 追加 `level: "warning"` + `pending_pushes` 入队 | 本地通知弹出（需主 App 首启已授权通知） | `UNUserNotificationCenter`、`warning`、`eventWillReachThresholdWarning` |
| 7 | 隧道计量 | 管控页 → 打开「视频号隧道」开关（`TunnelControl.connect`，首次弹「允许添加 VPN 配置」）→ 蜂窝下刷视频号 → 报表页看账本 | 主 App 启动/开关写入 `finder_domains_json`；Tunnel 每 10s 读 `quota_finder_minutes`、`rule_mode`、`finder_domains_json`；命中 `finder.video.qq.com` / `channels.weixin.qq.com` → `ActiveMinuteBucket` 记分钟 → `ledger.finder.minutes`、`finder.bytes` | VPN 显示已连接；报表页 `finder.minutes` 增长；分钟账与人工记录误差 < 3 分钟（DNS 级近似，见 README §8） | `GuardTunnel`、`startTunnel`、`DNS`、`finder.video.qq.com` |
| 8 | 超额拦截 | 管控页 → 规则模式选「超额丢包（阻断模式）」→ 配额调到 1–2 分钟 | 写 `rule_mode = "block"`、`quota_finder_minutes`；Tunnel 在命中且 `todayMinutes >= quota` 时回 `DNSParser.buildNXDomain`（该域名随后 2 分钟内重复查询直接 NXDOMAIN） | 视频号转圈/加载失败；微信聊天、支付正常 | `NXDOMAIN`、`rule_mode`、`block` |
| 9 | 推送 | 设置页填 Bark Key / ntfy Topic / 企业微信 Key → 「保存推送配置」→ 报表页「发送测试推送」；再到额触发 | `bark_key`、`ntfy_topic`、`wecom_key`、`ntfy_server`；Tunnel 每 30s 处理 `pending_pushes`（成功才删除；失败重试） | 测试推送到达；到额 1 分钟内收到「GuardApp 到额」 | `pending_pushes`、`PushPayload`、`Bark`、`ntfy` |
| 10 | 报表 | 报表 Tab 打开 | 读 `ledger`、`events`（兼容 NDJSON）；`threshold_events` 最近 100 条 | 显示账本与事件；逐 App 精确时长仅系统屏幕使用时间可见（已标注） | `ledger`、`events` |

## 到真机前最常踩的 6 个坑（提前预防）

1. **通知权限**：主 App 首次启动弹通知授权（`GuardIOSApp.swift` 的 `GuardAppDelegate.application(_:didFinishLaunchingWithOptions:)` 调 `UNUserNotificationCenter.current().requestAuthorization`）。**必须允许**，否则 #6/#9 的本地通知不出现（推送仍会走 Tunnel 的 `pending_pushes`）。
2. **DeviceActivity 调度粒度**：`DeviceActivitySchedule` 的 interval 不能短于 15 分钟；`eventDidReachThreshold` 触发有系统延迟，阈值设 2 分钟时可能要等几分钟才到。
3. **授权撤销后 token 失效**：撤销 Family Controls 授权后旧的 `selection` token 全部失效，需要重新授权并重新选择（`AppModel.registerMonitoring` 在未授权时会 `stopMonitoring()`）。
4. **选择集必须包含目标 App**：选择器里勾「抖音/快手」或游戏类别；`selection.applicationTokens` 为空时事件被跳过，不上锁也不预警。
5. **VPN 首次添加**：`TunnelControl.connect` 首次会弹「允许添加 VPN 配置」，允许后才连上；换 `DEVELOPMENT_TEAM` 或重签名后 VPN 配置可能失效，需要重新添加。
6. **`rule_mode` 默认是 `meter`**：要拦截必须手动切「超额丢包」；默认只计量。

## 第二轮审计补充（2026-12-21）

- **主 App 的 Network Extension entitlement**：主 App 会调用 `NETunnelProviderManager`（创建/启动 VPN），Apple 文档要求 host App 也带 `com.apple.developer.networking.networkextension = [packet-tunnel-provider]`。`project.yml` 已补；后台给 `com.sjcj.guard.GuardIOS` 的 App ID 也要勾 **Network Extensions → Packet Tunnel**，否则第一次开隧道会报错（见 `docs/APPLE_DEVELOPER_SETUP.md`）。
- **配额 Stepper**：`step` 已从 5 改为 1（否则从默认 40 只能到 40/35/30…，设不了 2 分钟/8 分钟）。设 2 分钟：拖或点 Stepper 到 2。2026-12-23 起与 Android 版同步：配额行只有「其他共用（短视频 + 视频号）35 分钟」+「游戏 20 分钟」两条；改其他共用会同时写 `quota_other_minutes` / `quota_short_minutes` / `quota_finder_minutes`。
- **日程**：`intervalStart 00:00 / intervalEnd 00:00` + `repeats: true`（全天，Apple 写法）；之前 23:59 会留 23:59:00–23:59:59 空档。
- **通知权限**：主 App 启动时 `requestAuthorization`；通知权限是 App 级（扩展与主 App 属于同一 App，应继承授权），但扩展进程发通知需真机确认；若收不到先看 设置 → 通知 → 使用管控 是否允许。
- **rule_mode 默认 meter**：第 8 项拦截前必须先开「超额丢包（阻断模式）」。
- **额度 1 分钟**：Tunnel 的 `activeMinutesToday()` 含当前 60 秒桶，所以第 1 次命中就可能判超额并 NXDOMAIN（比「满 1 分钟」早）；用 2 分钟测试更接近预期。
- **`finder.bytes`** 实为命中视频号域名的 DNS 查询次数（不是流量字节，README §8 已说明）；报表页标题写成「视频号网络侧字节」时留意别误读。
- **pending_pushes**：Tunnel 只在 VPN 已连接时每 30 秒发送；超过 10 分钟的记录不重试（留在队列）；所以 #9 到额推送要 VPN 开着。
- **ShieldActionExtension.swift** 保留在仓库（含 `import FamilyControls`）、不挂 NSExtension、已从 ShieldExt 的编译源 excludes；将来启用需新建独立 target 并加 family-controls。
- **`tunnel_enabled`** 只是期望值（Tunnel 不读它）；用户手动断开 VPN 后主 App 回前台会尝试重连。

## 真机日志命令（Xcode 装好后）

```bash
# 设备列表
xcrun devicectl list devices

# 实时看日志（<id> 换成 iPhone 的 Identifier）
xcrun devicectl device console --device <id> | grep -E 'Guard|GuardTunnel|DeviceActivity|GuardApp'

# 改完代码重新部署
xcodegen generate && xcodebuild -project GuardIOS.xcodeproj -scheme GuardIOS \
  -destination 'platform=iOS,id=<id>' -configuration Debug build
```
