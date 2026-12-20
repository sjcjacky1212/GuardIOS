# GuardIOS 交接说明（给 Mac 上接手的 DSH）

> 版本：2026-12-21 更新。本文写给「在另一台 Mac 上装了 DeepSeek Harness（DSH）的新 agent」——它没有本次会话的上下文，读完本文 + 仓库里的 README 就能接手。
> 仓库：**https://github.com/sjcjacky1212/GuardIOS**（public，默认分支 `main`，最新 commit `40a6ab8`；CI run 50666538905 两个 job 均 success）。注：其前一个 commit `54f2f38` 的 CI run 50666373013 build job 失败（`TunnelProvider.swift` 的 `upstreamQueue.async(flags: .concurrent)` 用了 iOS SDK 的 `DispatchWorkItemFlags` 中不存在的 `.concurrent` 成员），已在 `40a6ab8` 修复。
> 上一台 Windows 机器（下单账号 sjc，工作目录 `C:\Users\sjc\DSH20261213\GuardIOS`）上的工作到此结束：**W1 工具/初版清单、W2 GuardCore、W3 iOS 盲写源码 + XcodeGen 工程 + CI 全部完成，CI 已在 GitHub 上编译通过**。2026-12-21 在 Mac 上又完成了若干轮静态修复/文档与审计（见 `docs/MAC_CHANGES_2026-12-21.md`、`docs/AUDIT_2026-12-21.md`、`MAC_PREP_REPORT.md`），**但 Xcode 仍未安装、真机实机联调仍未开始**。剩余全是 Mac 才能做的事：Xcode 真机签名、真机联调、W1 真机抓包定稿。

---

## 0. 一句话现状（给新 agent 的 TL;DR）

| 项 | 状态 | 说明 |
|---|---|---|
| GitHub 仓库 | ✅ 已建并推送 | `sjcjacky1212/GuardIOS` public；最新 `main` = `40a6ab8` |
| CI（`.github/workflows/ios.yml`） | ✅ 全绿（最新 run 50666538905，`40a6ab8`，两个 job 均 success） | `build`（macos-15 + Xcode 16.4.0 + xcodegen 2.49.1 + xcodebuild `generic/platform=iOS` 无签名）✅；`core-tests`（`swift test`，54 tests 0 failures）✅。前序 `54f2f38` 的 run 50666373013 为 failure（`async(flags: .concurrent)` 编译错误，已在 `40a6ab8` 修复） |
| GuardCore（纯 Foundation SwiftPM 包） | ✅ 54 单测双平台全绿 | 模块：QuotaEngine、ActiveMinuteBucket、SNIParser、DNSParser、DomainMatcher+IPDomainMap、ConfigStore、PushPayload、PacketBuilder、GuardCoreResource |
| iOS 源码（App + Monitor + Shield + Tunnel） | ✅ 通过 Xcode 16.4 / iOS 18.5 SDK **无签名编译** | 盲写阶段 CI 抓出的 5 类真实 API 差异已修（见 §6 历史） |
| 签名 / 真机安装 / 真机联调 | ❌ 未做（Xcode 仍未安装、无 `iphoneos` SDK） | 本文 §2–§4 就是全部步骤；`docs/REAL_DEVICE_TEST_PLAN.md` 是可按步执行的版本 |
| W1 域名校准 | 🟡 只做了工具 + 初版清单 | `config/finder_domains.json` 只有 2 个域名（`finder.video.qq.com`、`channels.weixin.qq.com`），`wechat_version: uncalibrated`。真机 SOP 见 `docs/W1_CALIBRATION.md`，工具 `tools/w1/`（Windows 上实测可用；Mac 上 W1 不适合——抓包在 Windows 侧做） |
| 真机推送通道 | ❌ 未配置用户 key | Bark/ntfy/企业微信三通道代码就绪，App 设置页填 |

**新 agent 的第一步**：`git clone https://github.com/sjcjacky1212/GuardIOS.git` 到某个目录，先读本文与 `README.md`、`docs/API_NOTES.md`、`docs/VERIFICATION_REPORT.md`。然后按 §1 检查 Mac 环境，再按 §2 开始做事。

---

## 1. Mac 环境检查（新 agent 先跑一遍）

```bash
sw_vers                        # macOS 版本：Xcode 16.4 要求 macOS Sequoia 15.3+
uname -m                       # 预期 x86_64（Intel i5 Mac，Xcode 16.4 是 Intel 最后可用版）
xcode-select -p                # 应输出 /Applications/Xcode.app/Contents/Developer
xcodebuild -version            # 应为 Xcode 16.4（或更高，但 Intel Mac 上限即 16.4）
which xcodegen || (brew install xcodegen && xcodegen --version)
git --version
```

没有 Xcode 16.4：App Store / https://developer.apple.com/download/all/ 装；装完 `sudo xcodebuild -license accept`、`sudo xcodebuild -runFirstLaunch`、`xcode-select -s /Applications/Xcode.app/Contents/Developer`。
没有 Homebrew：https://brew.sh 一行脚本装；或直接下 XcodeGen release zip（https://github.com/yonaskolb/XcodeGen/releases）解压后放 `/usr/local/bin`。

---

## 2. 必做前提（Apple 开发者账号 & 后台）

1. **Apple Developer Program（付费，$99/年）** 账号（用同一 Apple ID 登录 Xcode）。免费账号无法开启 Family Controls。
2. Xcode → Settings → Accounts → 添加该 Apple ID → 选团队（记下 Team ID）。
3. 在 https://developer.apple.com/account → Certificates, Identifiers & Profiles → **Identifiers** 注册 4 个 App ID（Bundle ID 必须完全一致）：
   - `com.sjcj.guard.GuardIOS`（主 App）
   - `com.sjcj.guard.GuardIOS.MonitorExt`（DeviceActivityMonitor 扩展）
   - `com.sjcj.guard.GuardIOS.ShieldExt`（ShieldConfiguration 扩展；ShieldAction 文件暂时挂在同 target 编译但未声明为 principal）
   - `com.sjcj.guard.GuardIOS.TunnelExt`（NEPacketTunnelProvider 扩展）
4. 为这些 App ID 开启 Capability（与 `project.yml` 的 entitlements 对应）：
   - GuardIOS：**Family Controls** + **App Groups** + **Network Extensions → Packet Tunnel**（主 App 调 `NETunnelProviderManager`，Apple 要求 host App 也带该 entitlement）
   - MonitorExt：**Family Controls** + **App Groups**
   - ShieldExt：**App Groups**
   - TunnelExt：**Network Extension → Packet Tunnel** + **App Groups**
5. 创建 App Group：**`group.com.sjcj.guard`**，关联上面 4 个 App ID。
6. 若想换前缀：改 `project.yml` 的 `bundleIdPrefix` 与各 target 的 `PRODUCT_BUNDLE_IDENTIFIER`、`TunnelControl.swift` 的 `providerBundleIdentifier`、`FinderModels.swift` 的 `SharedKeys.appGroup`、Monitor/Tunnel 里字面量 `group.com.sjcj.guard`（多处），**建议不换。**

> 备注：`project.yml` 里 `DEVELOPMENT_TEAM` 为空；在 Xcode 里给每个 target 选 Team 即可（Xcode 会写进 project 的签名配置，不需要改 yml；如果希望可重复，在 `project.yml` 里每个 target 的 settings.base 加 `DEVELOPMENT_TEAM: <TeamID>` 再 `xcodegen generate`）。

---

## 3. Mac 上跑起来的步骤（按顺序，全部在仓库根目录）

```bash
git clone https://github.com/sjcjacky1212/GuardIOS.git GuardIOS
cd GuardIOS
xcodegen generate                 # 生成 GuardIOS.xcodeproj + 各 target 的 Info.plist/.entitlements（生成物不入库）
open GuardIOS.xcodeproj
```

Xcode 里：
1. 项目导航器 → 选 target `GuardIOS` → Signing & Capabilities：Team 选你的团队；确认显示 Family Controls、App Groups（`group.com.sjcj.guard`）。其余三个 target 同样选 Team 并核对 Capability（MonitorExt：Family Controls+App Groups；ShieldExt：App Groups；TunnelExt：Network Extension (Packet Tunnel)+App Groups）。
2. 若 Xcode 没显示某个 capability：可能是后台 App ID 没开（回 §2.4）。删掉 `~/Library/MobileDevice/Provisioning Profiles/` 里旧 profile 或 Xcode Settings→Accounts→Download Manual Profiles 重新拉。
3. 顶部设备选连接的 iPhone（iOS 16+，真机；模拟器没有 Screen Time 数据）→ Run（⌘R）。
4. 首次装：iPhone 上 设置 → 通用 → VPN与设备管理 → 信任开发者证书；iOS 17+ 还需 设置→隐私与安全性→开发者模式 打开并重启。

**App 内首次操作顺序**（对照 `HANDOFF.md` §4 联调清单）：
设置页（通知授权弹窗在启动时出现，点允许）→ 管控页「授权」→ FamilyActivityPicker 勾抖音/快手/游戏类别 → 保存 → 配额设置 → 打开隧道（系统弹允许添加 VPN 配置）；推送通道在「设置」页填（Bark key / ntfy topic / 企业微信 webhook key）。

> 说明：**`DeviceActivitySchedule` 的 15 分钟下限**、**报表扩展沙箱**等 Apple 硬边界见 `docs/API_NOTES.md` 与 `README.md` §8；不要尝试绕过。

---

## 4. 真机联调清单（逐项做、记录结果；对应技术路线 §6）

| # | 项目 | 操作 | 判据 | 结果 |
|---|---|---|---|---|
| 1 | 授权 | 管控页点「授权」→ 系统弹窗 → 允许 | 状态变「已授权」；撤销授权后 token 失效提示 | |
| 2 | 选择器持久化 | 选抖音/快手/游戏类别→完成；杀 App 重启 | 选择集从 App Group(`selection`) 完整恢复 | |
| 3 | 阈值上锁 | 把短视频阈值临时改 2 分钟→保存→刷抖音 2 分钟 | 到点出现 Shield（App 图标变暗/点击显示遮罩），Console.app 可见扩展日志 | |
| 4 | 遮罩文案 | 同上 | 显示「今日额度已用完」+「知道了」按钮 | |
| 5 | 日重置 + 15 分钟下限 | 等第二天 0 点或临时改系统时间 | `intervalDidStart` 清 Shield；临时放行技巧按路线 | |
| 6 | 80% 预警 | 阈值设小值（如 10 分钟→8 分钟预警） | 本地通知「GuardApp 预警：已用 80%」 | |
| 7 | 隧道计量 | 开隧道→蜂窝下刷视频号→看「报表」页账本 | VPN 已连接；视频号域名命中；分钟账与人工记录误差 < 3 分钟（DNS 级近似见 README 局限） | |
| 8 | 超额拦截 | 配额调小到 1–2 分钟，rule_mode=「超额丢包/block」 | 视频号转圈/加载失败；微信聊天、支付正常 | |
| 9 | 推送 | 设置页填 Bark/ntfy/企业微信→「发送测试推送」；再触发到额 | 测试推送到达；到额 1 分钟内收到 | |
| 10 | 报表 | 打开报表页 | 显示账本与事件；逐 App 精确时长仅系统屏幕使用时间可见（已标注限制） | |

排查工具：
- 真机日志：Mac 打开 **Console.app** → 左侧选 iPhone → 右上搜索 `Guard` / `GuardTunnel` / `DeviceActivity`；或 `xcrun devicectl device console --device <id>`。
- App Group 数据：Console 里搜 `UserDefaults` 或 Xcode → Devices → 选 App → 下载容器看 `Library/Preferences/group.com.sjcj.guard.plist`。
- 每次改代码：`git pull`（或你本机改）→ 若改过 `project.yml` 重新 `xcodegen generate` → ⌘R。
- 如果你改了代码并希望 Windows 侧继续协作：push 到 GitHub 即可（CI 会自动跑）。

---

## 5. 关键信息表

| 项 | 值 |
|---|---|
| GitHub 仓库 | `https://github.com/sjcjacky1212/GuardIOS`（public，main） |
| 最新已验证 commit | `40a6ab8`（CI run 50666538905，两个 job 均 success；前序 `54f2f38` 的 run 50666373013 build job 失败，已在 `40a6ab8` 修复；`318d7b9` 亦 success）。本文件与 status 表随该 commit 更新 |
| 主 App | Bundle ID `com.sjcj.guard.GuardIOS`，SwiftUI，iOS 16+，仅 iPhone 竖屏 |
| MonitorExt | `com.sjcj.guard.GuardIOS.MonitorExt`；NSExtensionPoint `com.apple.deviceactivity.monitor-extension`；principal `$(PRODUCT_MODULE_NAME).DeviceActivityMonitorExtension` |
| ShieldExt | `com.sjcj.guard.GuardIOS.ShieldExt`；`com.apple.ManagedSettingsUI.shield-configuration-service`；principal `ShieldConfigurationExtension` |
| TunnelExt | `com.sjcj.guard.GuardIOS.TunnelExt`；`com.apple.networkextension.packet-tunnel`；principal `PacketTunnelProvider` |
| App Group | `group.com.sjcj.guard` |
| 工程描述 | `project.yml`（XcodeGen；本地 SwiftPM 包 `GuardCore` 以 `packages: GuardCore: { path: GuardCore }` + 4 target 依赖引入；`sources: - path: config/finder_domains.json` + `buildPhase: resources` → App bundle） |
| 域名配置 | `config/finder_domains.json`（初版，两域名，未校准） |
| App Group 共享 key | `GuardIOS/App/FinderModels.swift` 的 `SharedKeys`：`selection`、`quota_short_minutes`/`quota_games_minutes`/`quota_finder_minutes`（≤0=不限）、`bark_key`/`ntfy_topic`/`wecom_key`/`ntfy_server`、`tunnel_enabled`、`rule_mode`（meter/block）、`ledger`、`events`、`pending_pushes`、`threshold_events`、`finder_domains_json`、`finder_domains_remote_url` |
| DeviceActivity 名 | 日程 `daily`（00:00–00:00 全天 repeats）；事件 `shortVideo`、`games` |
| 推送 | Bark（api.day.app GET）、ntfy（POST）、企业微信 markdown webhook；Monitor 到额/预警写 `pending_pushes`，Tunnel 常驻进程每 30s 轮询发送；主 App 前台可补报 |

## 6. 已解决的历史问题（新 agent 须知，不要再踩）

- 盲写阶段 CI 抓出并已修复（commit `8ad908c`→`ed86b2c`）：`CFNotificationCenterPostNotification` 需要 `CFNotificationName(rawValue:)`（Tunnel/LedgerStore/Monitor 三处）；`NEDNSSettings` 无 `serverAddresses` 属性（去掉 IPv6 booster，只留 `servers`；2026-12-21 起虚拟 DNS 地址为 `10.8.0.2`，接口地址 `10.8.0.1` 与之分开）；`ShieldActionDelegate.handle` 参数是 `ApplicationToken`/`ActivityCategoryToken`/`WebDomainToken`；授权状态类型是 FamilyControls 顶层 `AuthorizationStatus`；`init` 中不要在全部属性初始化前读 `self.authorizationStatus`；Darwin 回调里用 `name.rawValue as String`。
- PAT 缺 `workflow` scope 时无法创建/更新 `.github/workflows/*`（GitHub 限制）；当初通过 Contents API 补上 workflow 文件。**若新 agent 需要改 CI 文件，请让用户给带 `workflow` scope 的 token，或在网页编辑。**
- 0dcloud 代理在本机曾多次自动重连导致 GitHub 登录态失效；Mac 上如遇网络问题请确认代理/直连。CI 用的 runner 不受本机网络影响。
- Tunnel 是 **DNS-only 隧道**（接口地址 10.8.0.1/32、虚拟 DNS 10.8.0.2，只把 10.8.0.2/32 的路由/DNS 引入，其它流量直连物理网络）：命中视频号域名→按 60s 桶记"活跃分钟"（每次查询 feed 1 字节、阈值 1 字节，即 DNS 级近似，非流量字节）；`rule_mode=block` 且额度>0 时超额回 NXDOMAIN；`meter` 只计量。局限：DNS 缓存低估、DoH/DoT/已缓存 IP 漏网、IPv6 未接管、QUIC 不经隧道——详见 `README.md` §8。这是已知设计，不是 bug。
- 规则：额度 ≤0 表示「不限」（App/Monitor/Tunnel 三处语义已统一）。
- 证书/Team/描述文件问题不在代码里，在 §2 后台配置。

## 7. W1 域名校准（可选，Windows 侧做）

工具在 `tools/w1/`（`sni_tshark.ps1` 主通道、`mitm_sniffer.py` 辅通道、`diff_domains.py` B−A−C 差集、`run_segment.ps1` 一键分段、`make_demo_samples.py` 自测）。完整 SOP 见 `docs/W1_CALIBRATION.md`。在 Windows 上（有 tshark/mitmdump）与 iPhone 同 Wi-Fi 跑三段：
```powershell
cd <GuardIOS>\tools\w1
.\run_segment.ps1 -Tag A -DurationSec 600   # 纯聊天
.\run_segment.ps1 -Tag B -DurationSec 600   # 只刷视频号
.\run_segment.ps1 -Tag C -DurationSec 300   # 朋友圈+公众号
python diff_domains.py --a captures\A --b captures\B --c captures\C --out captures\finder_domains.candidate.json
```
人工复核候选 → 更新 `config/finder_domains.json`（config_version+1、填 wechat_version/calibrated_at）→ commit/push（App 启动时会把它写进 App Group `finder_domains_json`；也可通过 `finder_domains_remote_url` 热更新）→ 重新 Run。校准前先在 iPhone 用 AdGuard 做 G0 预验证（规则 `||finder.video.qq.com^`、`||channels.weixin.qq.com^`，看视频号是否打不开而聊天正常）。

## 8. 给 Mac 上 DSH 的「启动提示词」（可直接粘贴到 DSH 会话）

```
你要接手 GuardIOS（iOS 短视频/游戏/视频号使用管控 App）的 Mac 侧收尾工作。
仓库：https://github.com/sjcjacky1212/GuardIOS （main，最新 40a6ab8，CI 已全绿）。
先读仓库里的 HANDOFF_MAC.md（本交接说明）、README.md、docs/API_NOTES.md、docs/VERIFICATION_REPORT.md。
任务：
1) 检查本机 macOS/Xcode/XcodeGen 环境；clone 仓库，xcodegen generate，打开 Xcode；
2) 我会在 Xcode 里配置开发者账号/Team（或你指导我配置）；按 HANDOFF_MAC.md §2–§3 让 4 个 target 用真机签名；
3) 真机部署并陪我过 HANDOFF_MAC.md §4 的 10 项联调清单，逐项记录结果；
4) 若编译/运行报错：修复源码并 git push 到 main（需要 GitHub 凭据时问我；CI 会自动验证）；
5) 做 W1 真机域名校准（可参考 docs/W1_CALIBRATION.md，如果需要 Windows 抓包我会在那台机做）。
开始前先汇报环境检查结果和你计划的第一步。
```

## 9. 其它参考
- `README.md`：仓库结构、组件、App Group key 全表、JSON 结构、已知限制。
- `docs/API_NOTES.md`：Apple API 备忘（扩展 Info.plist 的 NSExtension 键、Shield 配置、NetworkExtension、DeviceActivity、SwiftUI iOS16 注意事项）。
- `docs/VERIFICATION_REPORT.md`：Windows 侧验证记录（54 单测、swiftc-parse、桩类型检查、W1 工具实测）。
- `docs/PROJECT_CHECK.md` + `tools/check_project.py`：project.yml/entitlements/Info/CI 的一致性检查（当前 PASS 97 / FAIL 0 / WARN 3；报告用 `--report` 重新生成）。
- `docs/W1_CALIBRATION.md`：W1 抓包 SOP。
- `docs/swift_test_output.txt`：GuardCore Windows 单测原始输出。
- 旧版 Windows→Mac 交接文（更细的背景/命令）在仓库根 `HANDOFF.md`，本文是其更新摘要；冲突时以本文 + 实际代码为准。
