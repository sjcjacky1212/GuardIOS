# GuardIOS 真机测试计划（HANDOFF_MAC §4 十项 → 可执行步骤）

> 版本：2026-12-21。适用：Xcode 16.4 + iPhone（iOS 16+）+ 付费 Apple Developer 账号。
> 每条包含：**操作** → **预期（含 App Group 值）** → **Console 关键字** → **通过判据** → **阻塞标记**。
> 标记：`[X]` = 需要 Xcode / 签名 / 真机（当前 Mac 未装 Xcode，全部 10 项均阻塞于此）；`[ ]` = 本机可预验证的静态项已做。

## 0. 前置条件（没做完不要开始 §1）

- [X] Xcode 16.4 已装（`xcodebuild -version` 输出 Xcode 16.4），`sudo xcodebuild -license accept && sudo xcodebuild -runFirstLaunch && sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`
- [X] 本机一键验证（无签名编译 + 54 单测）：`bash scripts/mac/xcode_ready_check.sh` → 看到 `BUILD SUCCEEDED` 与 `Test Suite 'All tests' passed`。
- [X] Apple Developer 后台：4 个 App ID（`com.sjcj.guard.GuardIOS`、`.MonitorExt`、`.ShieldExt`、`.TunnelExt`）、App Group `group.com.sjcj.guard`、主 App + MonitorExt 的 Family Controls、主 App + TunnelExt 的 Network Extensions → Packet Tunnel（详见 `docs/APPLE_DEVELOPER_SETUP.md`）。
- [X] `project.yml` 填了 `DEVELOPMENT_TEAM` 并 `xcodegen generate`（或 Xcode 里 4 个 target 选 Team 后不再 generate）。
- [X] iPhone：开发者模式已开（iOS 17+：设置→隐私与安全性→开发者模式→重启并确认）；已连接 Mac 并在 Xcode 里信任。
- [X] 设备就绪：`xcrun devicectl list devices` 能看到 iPhone 的 Identifier；<id> 下文均指这个 Identifier。
- [X] 安装：Xcode 选 `GuardIOS` scheme + 你的 iPhone → ⌘R；首次安装后 iPhone 设置→通用→VPN与设备管理→信任开发者。
- [X] 通知权限：首次启动弹「允许通知」→ 允许（设置→通知→使用管控 应显示「允许通知」）。

**前置命令（Mac 终端）**

```bash
xcrun devicectl list devices
ID=<iPhone Identifier>
xcrun devicectl device info --device "$ID" | head -20
# 实时日志（同时看 4 个进程）
xcrun devicectl device console --device "$ID" 2>&1 | tee /tmp/guardios_console.log
# 如果 devicectl console 不可用，改用 Console.app 选 iPhone，搜索 Guard / GuardTunnel / DeviceActivity / ManagedSettings
```

**App Group 容器导出（查看 plist 真实值）**

- 方式一（推荐，命令行）：`xcrun devicectl device info apps --device "$ID" --json-output /tmp/apps.json` 找到 `com.sjcj.guard.GuardIOS` 的 bundle 容器/数据容器路径（`dataContainer`），然后
  `xcrun devicectl device copy from --device "$ID" --domain-type appDataContainer --domain-identifier com.sjcj.guard.GuardIOS --source "Library/Preferences/group.com.sjcj.guard.plist" --destination /tmp/guardios_payload.plist`
  （`devicectl device copy from --help` 确认 domain 参数名；Xcode 16 起支持）。拿到后用 `plutil -p /tmp/guardios_payload.plist`。
- 方式二（Xcode GUI）：

Xcode → Window → Devices and Simulators → 选 iPhone → 选 GuardIOS → **Download Container** → 解压 `.xcappdata` →
`plutil -p extract/AppData/Library/Preferences/group.com.sjcj.guard.plist`
（Data 值显示为 `<…>`；用 `plutil -convert json` 或 `xxd`/`python3 -m json.tool` 看内容。）

> 注意：所有「预期 App Group 值」都是**写入后**值；跨进程 `UserDefaults` 落盘有毫秒级延迟，
> 若刚操作完读不到，等 1–2 秒或杀掉 App 重开再读。

## 初始状态（建议每次测试前重置）

- （可选）删除 App 重装以清空 App Group；或 Xcode → Devices → 选 App → 设置页「会话」无。最干净：卸载 App（会删 App Group 数据）后重装。
- 测试时间用本地时间；改系统时间会影响 DeviceActivity 调度，**仅 §5 需要，测完改回**。

---

## 1. 授权（Family Controls）

**任务**：`两分钟` 内可完成；重点是弹窗与状态变化。

**操作**
1. 打开 App → 「管控」页 → 点 **「授权屏幕使用时间」**。
2. 系统弹窗「使用管控 想要访问屏幕使用时间」（或类似）→ **允许**。
3. 看授权卡片状态。

**预期**
- 按钮下方文案：`授权状态：已授权`；卡片图标变绿（checkmark.shield.fill）。
- `selectionWarning` 消失（或从未出现）。
- App Group **不写授权状态**（授权状态由 `AuthorizationCenter.shared.authorizationStatus` 读；无 key）。
- 退出 App 重进（或切后台再回前台）后仍是「已授权」。

**Console 关键字**
- `FamilyControls`、`AuthorizationCenter`、`ScreenTimeAgent`
- 若失败：`requestAuthorization`、`not authorized`、`FamilyControlsError`

**通过判据**：状态文案 = 已授权；重进 App 仍为已授权；撤销授权后（见下）复现失效提示。
- 撤销测试：iPhone 设置 → 屏幕使用时间 → 应看到「使用管控」相关开关/授权；撤销或关闭后回 App → `授权状态：未授权`，`selectionWarning` 出现「授权未通过：已选的应用凭证可能已失效…」，并且 `monitoringRegistered` 变为 false（`registerMonitoring` 会调 `stopMonitoring()`）。

**阻塞**：`[X]` 需 Xcode 签名安装 + 付费账号（免费账号无 Family Controls）。

---

## 2. 选择器持久化

**操作**
1. 「管控」页 → **打开应用选择器** → 勾选 **抖音**、**快手**（或任意 2 个短视频 App）→ 完成。
2. 看「已选范围」计数。
3. 上滑杀 App → 重新打开。
4. 再进选择器确认勾选还在。

**预期**
- 计数：`应用 2 个 · 类别 0 个 · 域名 0 个`（按实际勾选）。
- App Group `selection` = `Data`（`FamilyActivitySelection` 的 JSON 编码，非空）；`plutil -p` 能看到 `<…>` 非空。
- 杀 App 重启后计数不变；Monitor `loadSelection()` 可解码。

**Console 关键字**
- `[AppModel] decode selection failed`（若有 → 解码失败）、`selection`

**通过判据**：重启后 `selection` 计数不变且「打开应用选择器」里勾选仍选中。
- 失败排查：设置页「App Group 存储状态」若显示「降级到 standard」→ entitlements/App Group 未生效（回 §0 检查 `group.com.sjcj.guard` 与 4 个 target 的 App Groups capability）。

**阻塞**：`[X]`

---

## 3. 阈值上锁（阈值事件触发 Shield）

**操作**
1. 确认已授权 + 已选抖音/快手（见 §1、§2）。
2. 「管控」页 → **其他共用（短视频 + 视频号）**额度 Stepper 调到 **2 分钟**（step=1，可设任意整数；2026-12-23 起与 Android 版对齐：其他共用默认 35 分钟、游戏独立 20 分钟，没有单独的短视频/视频号额度行）。
   - 注意：`quotaEditingEnded` 会同时写 `quota_other_minutes`、`quota_short_minutes`、`quota_finder_minutes` 三把 key 并 `registerMonitoring()`（重新注册日程）。
3. 刷抖音约 2 分钟（或让系统累计到 2 分钟）。
4. 回主屏或重开抖音，看是否出现遮罩。

**预期**
- 2 分钟内（DeviceActivity 触发有系统延迟，可能 2–5 分钟）：抖音图标变暗 / 打开显示遮罩。
- App Group `quota_other_minutes` / `quota_short_minutes` / `quota_finder_minutes` = `2`（Int）。
- App Group `threshold_events`（`Data` JSON 数组）含：`{"event":"shortVideo","at":<unix秒>,"date":"yyyy-MM-dd"}`（**追加，最旧在前**——Monitor 用 `list.append`；最多 200 条，超出删最旧）。注意与 `events`（新在前）顺序相反。
- App Group `events`（`Data` JSON 数组）含：`category:"shortVideo", level:"exceeded", message:"其他共用（短视频/视频号）今日额度已用完，已上锁"`。
- App Group `notified_shortVideo_<yyyy-MM-dd>` = `true`（防抖键）。
- App Group `ledger`（`Data` JSON）`shortVideoMinutes` = 2（到额时按额度写入）、`shortVideoLimitMinutes` = 2、`date` = 今天。
- App Group `pending_pushes`（`Data` JSON 数组）含 `{"title":"GuardApp 到额","body":"其他共用（短视频/视频号）今日额度已用完，已上锁",...}`（若 Tunnel 未运行则留在队列）。
- Monitor 用默认 store + named store `guard` 两个 `ManagedSettingsStore` 都写 `shield.applications = selection.applicationTokens`。

**Console 关键字**
- `DeviceActivity`、`eventDidReachThreshold`、`ManagedSettings`、`ShieldConfiguration`、`Shield`
- 也可用 `log stream --device "$ID" --predicate 'subsystem CONTAINS "com.apple.DeviceActivity" OR subsystem CONTAINS "com.apple.ManagedSettings"'`

**通过判据**：打开抖音出现遮罩（文案见 §4）；`threshold_events` 有 `shortVideo`；`events` 有 `exceeded`。
- 失败排查：
  - 没有 `threshold_events` → Monitor 阈值回调没触发：看 §1 授权、`selection` 是否包含抖音、`quota_short_minutes` 是否设对、`registerMonitoring` 是否成功（管控页「重新注册监控」按钮）。**通知权限只影响本地通知是否显示，不影响阈值回调/日志**。
  - 有 `threshold_events` 但没遮罩 → `selection` 解码失败（`lock()` 会 `guard let selection = loadSelection() else { return }`）；或 token 失效。
  - 上锁后**杀 App 或重装**：抹除设置会丢失 `shield` 状态；重新跑 §3。

**阻塞**：`[X]`（需真机 + Family Controls 授权）

---

## 4. 遮罩文案

**操作**
1. 触发 §3 的遮罩。
2. 点被锁 App（抖音）。

**预期**
- 标题：**「今日额度已用完」**
- 副标题：**「明天 0 点自动解锁，或联系管理员」**
- 主按钮：**「知道了」**（蓝色背景白字）；**无次按钮**。
- 图标：沙漏（`hourglass`），背景 `systemMaterial` 模糊。
- 点「知道了」的行为：**待真机验证**——当前 ShieldExt 只声明了 ShieldConfigurationExtension（Info.plist 无 ShieldAction 的 NSExtensionPointIdentifier，`ShieldActionExtension.swift` 只是保留文件、未挂载），按钮点击由系统默认处理；预期关闭遮罩但 App 仍受 Shield 限制。实测后记录。

**Console 关键字**
- `ShieldConfigurationExtension`、`ManagedSettingsUI`、`ShieldConfiguration`
- 若显示的是系统默认文案（「App 已被限制」）→ ShieldConfiguration 扩展没跑起来（检查 Info.plist 的 `NSExtensionPrincipalClass` 与 ShieldExt 是否被 embed）。

**通过判据**：文案/按钮/图标与上面 5 条一致。

**阻塞**：`[X]`

---

## 5. 日重置 + 15 分钟下限

**操作（推荐：改系统时间方式）**
1. iPhone 设置 → 通用 → 日期与时间 → 关闭「自动设置」→ 把日期改到**明天**（或把时间调到次日 00:00–00:05）。
   - 注意：改时间会同时影响 DeviceActivity 的 schedule；本项测完务必改回。
2. 等 1–2 分钟（或回 App 触发前台）。
3. 观察抖音是否解锁、账本是否清零。
4. 恢复时间、重开 App。

**预期**
- 次日 00:00 后（或改时间后）遮罩消失：Monitor 的 `intervalDidStart` 清空默认 store + `guard` store 的全部设置（`clearAllSettings()`）。
- App Group `last_interval_start`（Date）≈ 今日 00:00；`last_interval_end`（Date）≈ 结束时刻（如出现）。
- App Group `ledger`：`date` = 今天、`shortVideoMinutes` = 0、`gamesMinutes` = 0；`shortVideoLimitMinutes`/`gamesLimitMinutes`/`finderLimitMinutes` 保持当前配置；`finder` 子对象仅在 `finder.date` 是今天时保留。
- App Group `notified_*` 中非今日日期的旧键被清掉（只保留 `_<today>` 结尾的）。
- 日程：`DeviceActivitySchedule(intervalStart 00:00, intervalEnd 00:00, repeats: true)`（全天）——见 `AppModel.registerMonitoring`。

**Console 关键字**
- `intervalDidStart`、`intervalDidEnd`、`DeviceActivity`、`clearAllSettings`
- 观察 `last_interval_start` 是否更新（App Group）；若没更新：schedule 没注册成功或系统没触发。

**通过判据**：次日 0 点后遮罩消失、`last_interval_start` ≈ 今日 00:00、`ledger.shortVideoMinutes` = 0。

**说明 / 已知边界**：`DeviceActivitySchedule` 最小间隔 15 分钟（Apple 约束）——本项目用全天 00:00–00:00 日程，本身就满足；「15 分钟下限」指不要尝试注册短于 15 分钟的窗口。

**阻塞**：`[X]`；改系统时间方式**不能保证**触发 `intervalDidStart`（Apple 调度按日匹配），如不触发就等到真实的次日 0 点验证。

---

## 6. 80% 预警

**操作**
1. 其他共用（短视频 + 视频号）额度设 **10 分钟**（或更小，如 10→80% = 8 分钟）。
2. 刷抖音到 8 分钟附近。
3. 看通知中心 / 锁屏通知。

**预期**
- 本地通知：短视频阈值事件的标题仍是 **「GuardApp 预警：短视频已用 80%」**（游戏为「GuardApp 预警：游戏已用 80%」；共用池在 Tunnel 侧的预警标题为「GuardApp 预警：其他共用已用 80%」），正文形如「短视频今日额度已用 80%，即将上锁」。**App 在前台也会弹出横幅**（主 App 已设 `UNUserNotificationCenterDelegate` 的 `willPresent` → `.banner/.list/.sound/.badge`，2026-12-21 第 6 轮修）。
- App Group `threshold_events` 含 `{"event":"shortVideo.warning",...}`。
- App Group `events` 含 `category:"shortVideo", level:"warning", message:"短视频已用 80%（约 8/10 分钟）"`（`QuotaEngine.warningMinutes = limit*4/5`）。
- App Group `notified_shortVideo.warning_<today>` = `true`。
- `pending_pushes` 含对应条目。
- **不上锁**（只有 `eventDidReachThreshold` 才上锁）。

**Console 关键字**
- `eventWillReachThresholdWarning`、`UNUserNotificationCenter`、`GuardApp 预警`、`UserNotifications`

**通过判据**：通知出现；`events` 有 `warning`；此时 App 未被锁。

**失败排查**：没有通知 → 看 设置→通知→使用管控 是否允许（通知权限只影响通知显示，不影响 `events`/`threshold_events` 写入）；App 在前台仍不显示 → 确认 `GuardAppDelegate` 设了 `UNUserNotificationCenter.current().delegate`（第 6 轮修）；先看 `events` 里是否有 `level:"warning"`、`notified_shortVideo.warning_<today>` 是否已为 true（当天发过则不再发）。专注模式/静音只影响响铃方式，不阻止通知写入通知中心（可在通知中心查看）。

**阻塞**：`[X]`

---

## 7. 隧道计量（视频号）

**操作**
1. 「管控」页 → **打开「视频号计量隧道」开关** → 首次会弹「允许添加 VPN 配置」→ 允许。
2. 确认 VPN 状态显示「已连接」。
3. 关闭 Wi-Fi（用蜂窝）→ 微信 → 视频号 → 刷 3–5 分钟。
4. 回 App → 「报表」页看「视频号」分钟与「视频号网络侧字节」。

**隧道参数（代码 `makeNetworkSettings`，2026-12-21 第 7 轮起）**
- 接口地址 `NEIPv4Settings(addresses: ["10.8.0.1"], subnetMasks: ["255.255.255.255"])`
- 虚拟 DNS `10.8.0.2`；`includedRoutes = [10.8.0.2/32]`；`NEDNSSettings(servers: ["10.8.0.2"])` + `matchDomains = [""]`（所有域名交给隧道内 DNS）
- 接口地址与 DNS 地址**分开**：发往 `10.8.0.2` 的 UDP 53 应进入 `packetFlow`（`handleInbound` 只接受 `dstIP == 10.8.0.2 && dstPort == 53 && proto == UDP`）。

**验证「DNS 真的走隧道」**（VPN 已连接时）
- 用 `nslookup`（App Store 的 Network Analyzer 等 DNS 工具）查询 `finder.video.qq.com` 或 `channels.weixin.qq.com`：应返回解析结果（说明查询经 `10.8.0.2` 隧道内 DNS 转发到了上游），同时 App Group `finder_bytes_today` / `ledger.finder.bytes` +1、`finder_active_minutes_today` 的当前分钟桶被计入。
- 也可以在浏览器访问任一网站：能打开说明 DNS 正常（但这一条**不能单独证明**走的是隧道，需配合 `finder_bytes_today` 增加或 Console `GuardTunnel` 日志）。
- 若 `finder_bytes_today` 恒为 0：先确认 VPN 已连接；再看 Console `GuardTunnel` 有无 `tunnel started` / `DNS upstream failed`；再检查域名是否命中（`finder_domains_json`），最后检查 `makeNetworkSettings` 的 `includedRoutes` 是否仍为 `10.8.0.2/32`。

**预期**
- VPN 状态：`已连接`（`NEVPNStatus.connected`）。
- App Group `tunnel_enabled` = `true`；`rule_mode` = 当前模式（默认 `meter`）。
- App Group `finder_domains_json` = `Data`（`GuardConfig` JSON，`config_version` 1，两个域名）。
- App Group `finder_active_minutes_today` / `finder_bytes_today` / `video_date`（今天）/ `finder_ledger`（Data JSON）随时间增长。
- App Group `ledger.finder`：`minutes` 增长（≈ 刷视频号的分钟数，DNS 级近似）、`bytes` = 命中视频号域名的 DNS 查询次数、`thresholdMode` = `meter`。
- 报表页：视频号分钟 > 0；「视频号网络侧字节」> 0；规则模式 = 只计量。
- 与人工记录的分钟误差 < 3 分钟（DNS 缓存会低估；已知局限见 README §8）。
- （可选）域名清单热更新：设置页「视频号域名配置（可选远程更新）」填入 URL 并保存 → `finder_domains_remote_url` 写入 App Group；Tunnel 每 1 小时拉取，`ConfigStore.validate` 通过且版本号不降级才更新 `finder_domains_json`（Console 搜 `config reloaded vN`）。留空保存 = 移除该 key。

**Console 关键字**
- `GuardTunnel`（`tunnel started`、`config reloaded v1 quota=… mode=…`、`DNS upstream failed`、`stopTunnel reason`）
- `log stream --device "$ID" --predicate 'process == "TunnelExt"'`
- 设置 → 通用 → VPN与设备管理 应能看到「视频号计量隧道」。

**通过判据**：VPN 已连接；`finder_active_minutes_today` 增长；`finder_bytes_today` 增长。
- 失败排查：`finder_bytes_today` = 0 → 域名未命中（`config/finder_domains.json` 只有 2 个域名，未校准）；先做 G0 单独验证（AdGuard 规则 `||finder.video.qq.com^` + `||channels.weixin.qq.com^`，看视频号是否打不开）；`启动隧道失败：…` → 主 App 的 Network Extension entitlement（project.yml 已加，后台 App ID 要勾）；`setTunnelNetworkSettings failed` → 见 Console。

**阻塞**：`[X]`

---

## 8. 超额拦截（NXDOMAIN）

**操作**
1. 「管控」页 → **打开「超额丢包（阻断模式）」开关**（`rule_mode = block`）。
2. 视频号额度调到 **2 分钟**（配额 > 0 才会拦）。
3. 若隧道已连接，切换模式会断开再重连（等 1–2 秒）。
4. 蜂窝下刷视频号超过 2 分钟。
5. 同时验证：微信聊天/支付正常。

**预期**
- 隧道 `rule_mode` = `block`。
- 视频号加载失败/转圈（NXDOMAIN）；微信聊天、支付正常。
- App Group `events` 出现：`category:"finder", level:"exceeded", message:"其他共用（短视频/视频号）今日已用 N/2 分钟，已超额（视频号活跃 N 分钟）"`。
- `pending_pushes` 有「GuardApp 到额」→ 由 Tunnel 发（VPN 已连接时）。
- 同一域名 2 分钟内的重复查询直接 NXDOMAIN（`blockedUntil` 记录）。
- 说明：`activeMinutesToday()` 含当前桶，所以额度 2 分钟时，第 2 个分钟桶内的第 1 次命中就会判超额（比「满 2 分钟整」略早；符合「超额」语义）。

**Console 关键字**
- `GuardApp 到额`、`blocked`、`NXDOMAIN`、`finder`、`rule_mode`
- `log stream --device "$ID" --predicate 'process == "TunnelExt"'`

**通过判据**：视频号打不开；微信正常；`events` 出现 finder exceeded。

**失败排查**：没拦 → `rule_mode` 是不是 `block`；额度是否 > 0；域名是否命中（回到 §7）；已缓存 IP / QUIC / DoH 漏网属已知限制（README §8）。

**阻塞**：`[X]`

---

## 9. 推送

**操作**
1. 「设置」页填：Bark Key（`bark_key`）、ntfy 主题（`ntfy_topic`）、企业微信 Key（`wecom_key`）任选其一或全部；ntfy 服务器按需（`ntfy_server`，默认 `https://ntfy.sh`）。
2. 点 **「保存推送配置」**。
3. 「报表」页点 **「发送测试推送」**。
4. 再触发一个到额（§3 或 §8），等 1 分钟内看推送。

**预期**
- 测试推送：Bark / ntfy / 企业微信收到「GuardApp 测试推送」类消息（见 `AppModel.sendTestPush` 文案）。
- `pending_pushes` 条目由 Tunnel 每 30 秒消费并删除；全部通道成功才删除（失败会重试，12 秒超时）。
- 到额 1 分钟内收到「GuardApp 到额」。
- 无 VPN 时：`pending_pushes` 留在队列（Tunnel 不轮询）；主 App 回前台时 `sendCatchUpPushIfNeeded` 仅在「今日有 exceeded 事件且当天未补报」时发一条「GuardIOS 今日到额补报」。

**Console 关键字**
- `pumpPendingPushes started`、`push failed for`、`PushPayload`、`Bark`、`ntfy`、`wecom`、`pending_pushes`
- 测试推送结果文案里会显示成功/失败通道数。

**通过判据**：测试推送到达；到额 1 分钟内到达。
- 排查：`pending_pushes` 不清空 → 通道失败（key 错/网络）；Tunnel 没运行（VPN 未开）→ 等 VPN 或主 App 前台补报；`pumpPendingPushes` 只发 10 分钟内的条目（更早的过期不重试，24 小时后丢弃）。

**阻塞**：`[X]`

---

## 10. 报表

**操作**
1. 打开 App → 「报表」Tab。
2. 查看今日账本（短视频 / 游戏 / 视频号）、阈值事件（最近 100 条，新的在前）、规则模式。
3. 点「刷新」按钮再读一次。

**预期**
- 今日账本：短视频/游戏分钟 = 阈值事件时的额度（或 0）；视频号分钟 = 隧道活跃分钟；视频号网络侧字节 = 命中查询数；规则模式 = `meter`/`block`。
- 事件列表：显示 `shortVideo`/`games`/`finder` 的 warning/exceeded 记录（共用池的 80%/100% 事件在 Tunnel 侧以 `finder` 分类写入）。
- 页面说明「精确时长仅系统屏幕使用时间可见」。
- App Group `ledger` / `events` 与 UI 一致（App 在前台时 Darwin 通知会实时刷新）。

**Console 关键字**
- `GuardLedgerDidChange`、`GuardLedgerEventDidChange`、`loadTodayLedger`、`loadEvents`

**通过判据**：UI 展示与 App Group 的 `ledger`/`events` 一致；能看到事件列表。

**说明**：逐 App 精确时长只有系统「屏幕使用时间」可见（本项目没有 DeviceActivityReport 扩展，报表是账本摘要）；`finder.bytes` 是查询次数而非流量字节（README §8）。

**阻塞**：`[X]`

---


## 附 F. 路由切换 / reasserting（隧道稳定性）验证

适用场景：Wi-Fi ↔ 蜂窝切换、VPN 配置被系统重新评估（`NEVPNStatus.reasserting`）、网络变化触发 `startTunnel` 再次调用。

**操作**
1. 打开视频号隧道（§7），确认状态「已连接」。
2. 开飞行模式 5 秒后关闭 / 切 Wi-Fi ↔ 蜂窝；观察 App 内 VPN 状态文案（`连接中…`/`重新连接中…`/`已连接`）。
3. 再刷 1–2 分钟视频号。
4. 看 `设置 → 通用 → VPN与设备管理` 里隧道状态。

**预期**
- 状态出现 `reasserting`（App 里显示「重新连接中…」）并在网络恢复后回到 `已连接`，无需手动重开。
- **不重复启动 readPackets 循环**：Console 里 `tunnel started` 不会在短时间内刷屏（Tunnel 用 `readLoopActive` 防重复；`teardownLocked` 复位）。
- `finder_active_minutes_today` 继续增长（或跨日归零），不出现分钟暴涨（重复计数）。

**Console 关键字**
- `GuardTunnel`：`tunnel started`、`stopTunnel reason`、`setTunnelNetworkSettings failed`
- `log stream --device "$ID" --predicate 'process == "TunnelExt"'`；同时看 `NEVPNStatusDidChange` 的系统日志。

**通过判据**：网络恢复后自动重连成功；视频号计量不中断；无重复循环导致的异常计数。

**排查**：反复 `tunnel started` → 看是否 `readLoopActive` 逻辑未生效（代码改动点见 `docs/MAC_CHANGES_2026-12-21.md` 第二轮）；一直 `连接中…` → 看 Console `setTunnelNetworkSettings failed` / 主 App 的 NetworkExtension entitlement。

## 附 A. 每项测试的 App Group 键核对表（写完后可直接 `plutil -p` 查）

| 测试项 | 关键 key（App Group `group.com.sjcj.guard`） |
|---|---|
| 1 授权 | （无 key，看 UI + `AuthorizationCenter`） |
| 2 选择集 | `selection` |
| 3 阈值上锁 | `quota_short_minutes`、`threshold_events`、`events`、`notified_shortVideo_<today>`、`ledger`、`pending_pushes` |
| 4 遮罩文案 | （无 key，看遮罩 UI） |
| 5 日重置 | `last_interval_start`、`ledger`、`notified_*`（旧键被清） |
| 6 80% 预警 | `threshold_events`（`shortVideo.warning`）、`events`（warning）、`notified_shortVideo.warning_<today>`、`pending_pushes` |
| 7 隧道计量 | `tunnel_enabled`、`rule_mode`、`finder_domains_json`、`finder_domains_remote_url`（可选，设置页填）、`finder_active_minutes_today`、`finder_bytes_today`、`video_date`、`finder_ledger`、`ledger.finder` |
| 8 超额拦截 | `rule_mode`、`quota_finder_minutes`、`events`（finder exceeded）、`pending_pushes` |
| 9 推送 | `bark_key`、`ntfy_topic`、`wecom_key`、`ntfy_server`、`pending_pushes` |
| 10 报表 | `ledger`、`events`、`threshold_events` |

## 附 B. 一键诊断脚本（真机上手动跑）

```bash
ID=<iPhone Identifier>
# 实时日志（后台）：
xcrun devicectl device console --device "$ID" > /tmp/guardios_console.log 2>&1 &
# 查看日志里的关键行：
grep -E "Guard|GuardTunnel|DeviceActivity|ManagedSettings|Shield|push|NXDOMAIN|intervalDid" /tmp/guardios_console.log | tail -50
```

## 附 C. 已知限制（测试时不要当成 bug）

- DNS-only 隧道：IPv6 未接管、QUIC/DoH 绕过、DNS 缓存低估、域名清单只有 2 个未校准（README §8）。
- 短视频/游戏只有阈值事件（80%/100%），没有逐 App 精确分钟。
- `rule_mode` 默认 `meter`（只计量）；要拦截必须先切「超额丢包」。
- 额度 ≤ 0 = 不限。
- `ledger` 由 Monitor 与 Tunnel 同时读-改-写存在并发覆盖（已知竞态，README §4.2）。
- 扩展进程的通知权限与主 App 同属一个 App（App 级授权），但需真机确认（见 §6 失败排查）。
- 2026-12-21 第 6–9 轮行为修复（已改，测试时按新行为预期；细节见对应小节）：
  - **Monitor 回调**：`workQueue.sync` 串行执行（回调返回前完成），不再出现扩展被系统提前挂起导致 Shield/日志丢失。
  - **Tunnel 读包循环**：`startPacketLoop()`（启动）+ `readPacketsOnce()`（继续）分离，`readLoopActive` 防止重复启动 —— 不会「只读一次就停」。
  - **Tab 刷新**：从报表/设置切回管控 Tab 会刷新账本/事件（不再只在首次 onAppear 刷新）。
  - **前台通知**与 **DNS 地址（10.8.0.2）**：见 §6 预期 / 失败排查 与 §7「隧道参数 / 验证 DNS 真的走隧道」。
  - **Tunnel ledger 写入节流**：共享 `ledger` 每 30 秒写一次（finder 独立 key 仍 10 秒），与 Monitor 并发覆盖窗口更小；报表可能最多滞后 30 秒，点「刷新」即可。

## 附 D. 阻塞于 Xcode / 签名的项（当前 Mac 环境）

- [X] 全部 10 项都需要先在 Xcode 16.4 里安装到真机。
- 当前本机：无 Xcode、无 `iphoneos` SDK、`xcodebuild` 不可用、`swift test` 无 XCTest → 只能做无签名静态校验（`xcodegen generate`、`check_project.py`、`swiftc -parse`、`GuardCore/Scripts/run_smoke.sh`）。
- Xcode 安装 = 用户登录 Apple ID 从 developer.apple.com/download/all/ 下载 `Xcode_16.4.xip`（详见 `MAC_PREP_REPORT.md` §5）。
- 装好后先跑 `bash scripts/mac/xcode_ready_check.sh`；再 `bash scripts/mac/xcode_setup_after_install.sh --with-team <TeamID>`。
## 附 E. Mac 上可先做的 W1 自测与 G0 预验证

- **工具链自测（已在本机 CLT 实测通过）**：
  ```bash
  cd tools/w1
  python3 make_demo_samples.py --out /tmp/w1_demo_out
  python3 diff_domains.py --a /tmp/w1_demo_out/A --b /tmp/w1_demo_out/B --c /tmp/w1_demo_out/C \
    --out /tmp/w1_demo_out/candidate.json
  # 预期 candidate.channels_domains 含 finder.video.qq.com / wxfinder.qq.com / finder-api.weixin.qq.com / channels.weixin.qq.com
  ```
  （真抓包仍需 Windows 侧的 tshark/mitmproxy；Mac 上这两个工具未装。）
- **G0 预验证（iPhone，约 5 分钟，不依赖 Xcode）**：装 AdGuard → DNS 保护 → 自定义过滤器加
  `||finder.video.qq.com^`、`||channels.weixin.qq.com^` → 确认「视频号打不开、聊天/朋友圈/公众号正常」；这是 §7/§8 域名清单是否命中前提的快速验证（详见 `docs/W1_CALIBRATION.md` §2.4）。
