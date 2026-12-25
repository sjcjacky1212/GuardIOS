# Apple Developer 后台配置清单（Mac 侧真机签名前必做）

> **2026-12-21 10:53 实测**：本机 Xcode 已登录的 Apple ID 为免费 **Personal Team**（`WP6MJBR6RP`，`isFreeProvisioningTeam=1`）。
> `xcodebuild -allowProvisioningUpdates` 报：*Personal development teams ... do not support the Family Controls (Development) and Network Extensions capabilities* →
> **免费团队无法为 Family Controls / Network Extensions 生成 profile，真机签名被阻塞**。需加入 **付费 Apple Developer Program**（或登录已有的付费团队账号）+ 连接 iPhone（开发者模式）后再试。
> 详见 `docs/AUDIT_2026-12-21.md`「第七轮审计 · 附：账号/签名状态」。

> 根据 `HANDOFF_MAC.md` §2 整理，附「为什么」与「怎么验证」。
> 目标：让 Xcode 能对 4 个 target 自动签名（Automatic signing）并装到真机。

## 0. 前提

- [ ] 付费 **Apple Developer Program**（$99/年，个人或组织均可）；免费账号无法开启 Family Controls。
- [ ] 在 Mac 上登录 Xcode：**Xcode → Settings → Accounts → + → Apple ID**，选中该账号后记下 **Team ID**（10 位，如 `A1B2C3D4E5`）。
- [ ] 已安装 Xcode 16.4（Intel Mac 上限），并执行过 `sudo xcodebuild -license accept`、`sudo xcodebuild -runFirstLaunch`、`sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`。

## 1. 注册 4 个 App ID（Bundle ID 必须完全一致）

到 https://developer.apple.com/account → **Certificates, Identifiers & Profiles → Identifiers → +（App IDs）→ App**：

| # | Bundle ID | 说明 | 勾选的 Capability |
|---|---|---|---|
| 1 | `com.sjcj.guard.GuardIOS` | 主 App | **Family Controls**、**App Groups**、**Network Extensions → Packet Tunnel**（主 App 调 `NETunnelProviderManager` 创建/启动 VPN，Apple 文档要求该 entitlement） |
| 2 | `com.sjcj.guard.GuardIOS.MonitorExt` | DeviceActivityMonitor 扩展 | **Family Controls**、**App Groups** |
| 3 | `com.sjcj.guard.GuardIOS.ShieldExt` | ShieldConfiguration 扩展 | **App Groups**（不需要 Family Controls） |
| 4 | `com.sjcj.guard.GuardIOS.TunnelExt` | NEPacketTunnelProvider 扩展 | **Network Extensions → Packet Tunnel**、**App Groups** |

> 也可以不手工建：Xcode 自动签名会尝试代为创建，但 Family Controls / Network Extension 这类能力通常需要在后台先勾选，否则会报「entitlement not available」。
>
> 对应的 entitlements 文件（`xcodegen generate` 生成，来自 `project.yml`）：
> - `GuardIOS/App/GuardIOS.entitlements`：`com.apple.developer.family-controls = true` + `com.apple.developer.networking.networkextension = [packet-tunnel-provider]` + `group.com.sjcj.guard`
> - `GuardIOS/Monitor/MonitorExt.entitlements`：同上
> - `GuardIOS/Shield/ShieldExt.entitlements`：仅 `group.com.sjcj.guard`
> - `GuardIOS/Tunnel/TunnelExt.entitlements`：`com.apple.developer.networking.networkextension = [packet-tunnel-provider]` + `group.com.sjcj.guard`

## 2. 创建 App Group

https://developer.apple.com/account → Identifiers → **App Groups** → +：

- [ ] Identifier：**`group.com.sjcj.guard`**（与 `SharedKeys.appGroup`、entitlements、`project.yml` 一致，**不要改**）
- [ ] 关联上面 4 个 App ID（在 App Group 的详情页勾选，或在每个 App ID 的 App Groups capability 里勾选）

## 3. Xcode 里配 Team

- [ ] `open GuardIOS.xcodeproj` → 项目导航器选中项目 → 4 个 target 的 **Signing & Capabilities**：Team 选你的团队、勾 **Automatically manage signing**。
- [ ] 核对每个 target 的 Capabilities 列表与上面的表一致。
- [ ] 若某 capability 没显示：多半是后台 App ID 没勾（回 §1），或描述文件缓存旧了 → Xcode → Settings → Accounts → 右侧 **Download Manual Profiles**。

> 可重复做法：把 Team ID 写进 `project.yml` 的 `settings.base.DEVELOPMENT_TEAM`，再 `xcodegen generate`。
> 已有脚本：`bash scripts/mac/xcode_setup_after_install.sh --with-team <TeamID>`。

## 4. 装到 iPhone

1. 顶部设备选择器选已连接的 iPhone（iOS 16+；**模拟器没有 Screen Time 数据**）→ Run（⌘R）。
2. iPhone 上：**设置 → 通用 → VPN与设备管理 → 信任开发者证书**。
3. iOS 17+：**设置 → 隐私与安全性 → 开发者模式 → 打开并重启**。
4. 首启允许通知；管控页点「授权」→ 系统弹窗 → 允许。

## 5. 验证签名是否成功（命令行）

```bash
# 查看自动签名是否成功（看 "Signed" 字样与 Team ID）
xcodebuild -project GuardIOS.xcodeproj -scheme GuardIOS -configuration Debug \
  -destination 'platform=iOS,id=<device-id>' build 2>&1 | tail -30

# 设备列表
xcrun devicectl list devices
```

## 常见错误对照

| 报错 | 原因 | 处理 |
|---|---|---|
| `The NetworkExtension entitlement is missing` / `saveToPreferences` 报 NEVPNError | 主 App App ID 没勾 Network Extensions→Packet Tunnel，或 entitlement 未进描述文件 | 回 §1 给主 App 勾选，重拉描述文件 |
| `Provisioning profile ... doesn't include the com.apple.developer.family-controls entitlement` | 后台 App ID 没勾 Family Controls | 回 §1 勾选，重新生成 profile |
| `A valid provisioning profile for this executable was not found` | Team / 设备 UDID 未注册 | 在 Signing & Capabilities 重选 Team；设备需在后台 Devices 注册 |
| `You don't have permission to access ... family-controls` | 免费账号 / 未加入付费计划 | 用已付费的 Team |
| `No signing certificate "iOS Development" found` | 登录 Xcode → Settings → Accounts → Manage Certificates → + iOS Development | 创建开发证书 |
| `The provisioning profile ... doesn't include application-groups` | App Group 未关联 App ID | 回 §2 关联 |

## 备注

- 不要改 bundle ID 前缀（`com.sjcj.guard`）与 App Group（`group.com.sjcj.guard`）；要改的话按 `HANDOFF_MAC.md` §2 第 6 条同步 4 个 target、`TunnelControl.swift`、`FinderModels.swift` 与 Monitor/Tunnel 中的字面量。
- 推送 Key（Bark/ntfy/企业微信）只填在 App 设置页，**不要写进仓库或文档**。
## FAQ：免费账号 / 7 天临时授权能绕过吗？（2026-12-21 实测）

- 免费 Apple ID 在 Xcode 里登录后会得到 **Personal Team** 的「7 天有效」Development 描述文件（`isFreeProvisioningTeam=1`，Team ID `WP6MJBR6RP`）。这是 Apple 给免费账号的标准做法，不需要付费。
- **但是**：用该 Team 执行 `xcodebuild -allowProvisioningUpdates` 时 Xcode 明确报：
  `Personal development teams ... do not support the Family Controls (Development) and Network Extensions capabilities`（GuardIOS 同时报 Family Controls + Network Extensions；MonitorExt 报 Family Controls；TunnelExt 报 Network Extensions）。
  → 这 2 个 capability 只对付费 **Apple Developer Program**（$99/年）开放，免费 Personal Team 无法为它们生成 profile。ShieldExt 只需要 App Groups（免费团队允许），但它是扩展、依赖主 App 的签名，主 App 签不了它也无法单独上真机。
- 「去掉这两个 entitlement 再用 7 天免费 profile 装真机」技术上能凑合装上去，但 `AuthorizationCenter.requestAuthorization` 会直接失败、Shield 不会出现、`NETunnelProviderManager.saveToPreferences` 会失败 → 空壳，不建议。
- 目前真机还可行的「过渡」：**模拟器**（iPhone 16 / iOS 18.6）里 Family Controls 可用，已端到端跑通（见 `docs/AUDIT_2026-12-21.md` 第八轮）；Packet Tunnel / Shield / 真实阈值事件仍需真机。
- 要上真机：① 在该 Apple ID 上加入付费 Apple Developer Program（升级后 Team ID 通常仍是 `WP6MJBR6RP`），或 ② 在 Xcode Settings → Accounts 登录另一个已有付费团队的 Apple ID；③ 连上 iPhone（打开 设置 → 隐私与安全性 → 开发者模式）。之后 `bash scripts/mac/xcode_setup_after_install.sh --with-team <TeamID>`。
- 另：免费团队创建 profile 还要求「已连接一台 iPhone」（`Your team has no devices from which to generate a provisioning profile`）——当前本机 `xcrun devicectl list devices` = No devices found，连手机之前连免费 profile 都建不了。

## 设备信息（2026-12-21 19:47 已连接）

- iPhone 12 Pro（`iPhone13,3`，UDID `00008101-001528303AB9001E`，identifier `89EAFFC3-9C14-5A60-8D50-3A736DDED78F`）
- iOS **26.6.2**（build `23G90`）— 工程最低部署目标 iOS 16.0，兼容
- USB 已连接、已配对（`devicectl manage pair`）；**Developer Mode 关闭**（`devicectl device info` 报 `Developer Mode is disabled`）→ 需在 iPhone 上 设置 → 隐私与安全性 → 开发者模式 → 打开 → 重启
- 连上设备后重新尝试免费团队签名仍失败：`Personal development teams ... do not support the Family Controls (Development) and Network Extensions capabilities` → 免费 Personal Team 确实签不了本工程，与设备是否连接无关

## 账号状态复查（2026-12-21 21:17）

- 设备：iPhone 12 Pro 已连接、已配对，**开发者模式已开启**（`developerModeStatus: enabled`）、DDI 服务可用（`ddiServicesAvailable: true`）、iOS 26.6.2。
- Xcode 账号：仍显示为免费 **Personal Team**（`isFreeProvisioningTeam = 1`、`teamID = WP6MJBR6RP`、`teamName = 杰聪 孙 (Personal Team)`）；Xcode 21:17 刷新的能力缓存 `~/Library/Developer/Xcode/UserData/Capabilities/capabilities-16.4-WP6MJBR6RP-bundle.json` 只有 11 项免费团队能力（AutoFill / Game Center / Data Protection / Increased Memory Limit / HealthKit …），**不含 Family Controls、Network Extensions**。
- 重试 `xcodebuild -allowProvisioningUpdates`（`DEVELOPMENT_TEAM=WP6MJBR6RP`）仍报：GuardIOS —— Family Controls (Development) + Network Extensions 不支持；MonitorExt —— Family Controls 不支持；TunnelExt —— Network Extensions 不支持；ShieldExt —— Your team has no devices…
- → 付费 Apple Developer Program 未生效（或 Xcode 账号缓存未刷新）。处理：在 developer.apple.com/account 确认会员状态（Enrollment 已批准、订阅已支付），然后在 Xcode → Settings → Accounts 里重新登录/刷新该账号（或退出重启 Xcode）后再试。

## 自动签名实测（2026-12-21 21:30，免费团队 + iPhone 12 Pro 已连接）

`xcodebuild ... -destination 'id=00008101-001528303AB9001E' -allowProvisioningUpdates`（`DEVELOPMENT_TEAM=WP6MJBR6RP`）的结果：
- Xcode **自动创建了 App ID**（ShieldExt 的 `XC com sjcj guard GuardIOS ShieldExt`）并生成了 `iOS Team Provisioning Profile: com.sjcj.guard.GuardIOS.ShieldExt`（`~/Library/Developer/Xcode/UserData/Provisioning Profiles/*.mobileprovision`）。
- 但该 profile 的 `com.apple.security.application-groups` 是**空数组** → 报 `doesn't match the entitlements file's value for the com.apple.security.application-groups entitlement`：**App Group `group.com.sjcj.guard` 尚未在开发者后台创建**（Xcode 命令行自动签名不会创建 App Group）。
- GuardIOS / MonitorExt / TunnelExt 仍被拒：`Personal development teams ... do not support the Family Controls (Development) and Network Extensions capabilities`。
- `project.yml` 的 `DEVELOPMENT_TEAM` 已还原为空。
- → 后台配置（创建 App Group、为 App ID 勾选 Family Controls / Network Extensions）需要**付费团队生效后**在 https://developer.apple.com/account 操作（本机没有开发者网站登录凭据，无法代做）。付费审核通过后：在后台注册 App Group `group.com.sjcj.guard` 并关联 4 个 App ID、给 GuardIOS/MonitorExt 勾 Family Controls、给 GuardIOS/TunnelExt 勾 Network Extensions→Packet Tunnel，然后 `bash scripts/mac/xcode_setup_after_install.sh --with-team WP6MJBR6RP`。

## 账号仍是「待处理」（2026-12-21 22:00，通过已登录的 Safari 查看）

- developer.apple.com/account 顶部显示 **「杰聪 孙 (待处理)」**；账户页提示过「购买会员资格。要继续注册，请立即完成购买」（购买处理可能需要最多 48 小时）。
- 访问 https://developer.apple.com/account/resources/identifiers/list 报错：
  `Unable to find a team with the given Team ID '9D6NB296CY' to which you belong. Please contact Apple Developer Program Support.`
  → 新团队 `9D6NB296CY`（pending）尚未激活；Xcode 侧仍是 Personal Team `WP6MJBR6RP`（isFreeProvisioningTeam=1）。
- 因此现在**无法**在后台创建 App Group / 勾选 Family Controls、Network Extensions：等 Apple 审核/激活（最多约 48h）。
- 激活后（账户页不再是「待处理」、Identifiers 页面能打开）：在 Identifiers 注册 4 个 App ID 并按 `docs/APPLE_DEVELOPER_SETUP.md` §1 勾能力、创建 App Group `group.com.sjcj.guard`，或直接 `xcodebuild -allowProvisioningUpdates` 让 Xcode 自动建 App Group + 描述文件。

## 账号复查（2026-12-22 14:00）

- developer.apple.com/account 仍显示 **「杰聪 孙 (待处理)」**，并提示「**购买会员资格。要继续注册，请立即完成购买**」（购买处理可能需要最多 48 小时）。
- `https://developer.apple.com/account/resources/identifiers/list` 仍报：`Unable to find a team with the given Team ID '9D6NB296CY'`。
- Xcode 侧仍是 Personal Team `WP6MJBR6RP`（isFreeProvisioningTeam=1）。
- → 付费注册尚未完成/生效（卡在「立即完成购买」）。需要用户在浏览器登录状态下点击「购买会员资格」完成付款；之后等 Apple 激活（届时账户页不再显示「待处理」，Identifiers 页面可打开），再注册 App ID/App Group/能力并签名。

## 账号复查（2026-12-23 16:45）

- developer.apple.com/account 仍显示 **「杰聪 孙 (待处理)」** 与「购买会员资格。要继续注册，请立即完成购买」（购买处理最多 48 小时）。
- `identifiers/list` 仍报 `Unable to find a team with the given Team ID '9D6NB296CY'`。
- Xcode 仍只有 Personal Team `WP6MJBR6RP`（isFreeProvisioningTeam=1）。
- → 注册仍停在「待付款/待处理」，没有通过。需要在该 Apple ID 登录状态下完成「购买会员资格」付款；之后等 Apple 激活。


---

## 2026-12-23 同步 Windows 侧 f436ac8（Android 版新功能移植 iOS）

- Windows 侧已把 Android 版 GuardApp 2026-12-22 新增内容同步进 iOS 并推到 GitHub main：commit f436ac8（共享额度「其他共用 35 分钟 + 游戏 20 分钟」；WeCom 推送 msgtype text；GuardCore QuotaCategory.sharedOther；Monitor/Tunnel 文案与共用池判定；docs 更新；GuardCore 测试 54→55）。
- Mac 本地 ~/GuardIOS 已 `git fetch` 并 `git checkout origin/main --` 相关文件（以 origin/main 为准）；Mac-only 文件（APPLE_DEVELOPER_SETUP.md / AUDIT / MAC_CHANGES / MAC_PREP_REPORT 等）保留。
- 同步后本机验证：xcodegen generate、无签名编译 BUILD SUCCEEDED、`swift test` 55 tests 0 failures、`scripts/mac/verify_all.sh` 全绿；模拟器（iPhone 16 / iOS 18.6）端到端：管控页两行 Stepper「其他共用（短视频 + 视频号）35 分钟 + 游戏 20 分钟」、报表页「其他共用（短视频+视频号）」合计 + 其中短视频 / 其中视频号 明细；共用池 Stepper 改一次 → App Group 三把 key（quota_other_minutes / quota_short_minutes / quota_finder_minutes）同时写（实测 19→21→36 三把同步；游戏 Stepper 只写 quota_games_minutes）。详见 `docs/MAC_CHANGES_2026-12-21.md`「2026-12-23 同步 Android 版 f436ac8/831f43e」一节。
- Apple 账号（2026-12-23 18:30 复查）：Xcode 侧仍为 Personal Team `WP6MJBR6RP`（isFreeProvisioningTeam=1）；Safari 读取 developer.apple.com 时 AppleEvent 超时（Safari 未响应），未能重新读取页面文本；16:45 时页面仍为「杰聪 孙 (待处理) / 立即完成购买」。账号未激活，**未重试 free team 签名**。

- 2026-12-25 复查：Xcode 侧仍为 Personal Team `WP6MJBR6RP`（isFreeProvisioningTeam=1），账号未激活/未付款；Safari 查 developer.apple.com 时 AppleEvent 超时（Mac 锁屏，无法重读页面）；iPhone 12 Pro 已连接但 devicectl 报 unavailable（锁屏）。未重试 free team 签名。本轮 Mac 工作以模拟器/Xcode 无签名构建为主。
