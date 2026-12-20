# GuardIOS 交接包：Windows → Mac
> **2026-12-20 更新（重要）**：本文件是早期交接草稿；最新状态与 Mac 侧完整操作请看 **`HANDOFF_MAC.md`**。仓库已推送到 https://github.com/sjcjacky1212/GuardIOS（main，最新 ed86b2c），CI run 50602159115 已全绿（Build GuardIOS unsigned ✅ + GuardCore swift test 54 tests ✅）；本文第 0 节中“CI 未运行/未编译”的表述已过时。


> 本文面向拿到这个目录的 Mac 侧同事。Windows 上完成了 W1（工具与初版域名清单）、W2（GuardCore 纯逻辑包 + 单测）、W3（4 个 target 源码盲写 + XcodeGen 工程定义 + CI 配置）；**iOS 侧的 Swift 代码从未在 Xcode 里编译过**，本文的编译、签名、真机联调步骤均尚未执行。请把每一步的结果（尤其是 CI 的编译结果）回填到本文件末尾的「执行记录」。

> 2026-12-16 更新：本机已安装 Git（2.51.0，位于 `C:\Program\cmd\git.exe`），`GuardIOS` 目录已 `git init` 并完成初始提交（分支 `main`）。**尚未添加 remote / 未推送**——本机没有 GitHub 凭据，请在 GitHub 网页新建仓库后执行：`git remote add origin https://github.com/<你>/<仓库>.git && git push -u origin main`。

## 0. 现状摘要

| 阶段 | 状态 | 证据/说明 |
|---|---|---|
| W2 GuardCore | **完成** | Windows 上 `swift test` 54 个测试全绿（Swift 6.4.3 + VS 2022 Build Tools C++ + Windows SDK）。复现命令见第 1 节。 |
| W3 源码 | **盲写完成，未编译** | 4 个 target：主 App（`GuardIOS/App`）、Monitor（`GuardIOS/Monitor`）、Shield（`GuardIOS/Shield`）、Tunnel（`GuardIOS/Tunnel`）；`project.yml` 描述 4 个 target、capability、scheme；`.entitlements` 与各 target 的 `Info.plist` 由 `xcodegen generate` 写出，**不入库**。 |
| CI | **配置就绪，未运行** | `.github/workflows/ios.yml`：`build`（macos-15 + Xcode 16.4 + xcodegen + xcodebuild 无签名编译）与 `core-tests`（`swift test`）。**尚未在 GitHub 实际跑过**——能推送仓库时，请以 CI 结果作为最终编译验收。 |
| W1 域名校准 | **初版就绪，未真机校准** | `config/finder_domains.json`（`config_version: 1`，`wechat_version: "uncalibrated"`，`calibrated_at: "2026-12-16"`，两条域名 `finder.video.qq.com`、`channels.weixin.qq.com`，`ambiguous_domains: mpvideo.qpic.cn`，`byte_threshold_per_min: 204800`）；抓包工具 `tools/w1/*` 就绪（`demo_out/` 为演示样本输出）。需要：(a) 在 iPhone 上用 AdGuard 做 G0 预验证（封候选域名 → 视频号不可用、聊天/朋友圈/公众号正常）；(b) 三段抓包 A/B/C 与 B−A−C 差集，按 `docs/W1_CALIBRATION.md` 定稿。 |
| 真机联调 | **未开始** | 清单见第 4 节（对应技术路线 §6 的 10 项，按本项目实现调整）。 |

### 已知问题（编译前/联调前请先看）

1. **M1 通知授权（已补代码，待真机验证）**：`GuardIOS/App/GuardIOSApp.swift` 中 `GuardAppDelegate.application(_:didFinishLaunchingWithOptions:)` 已调用 `UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])`（首次启动会弹「允许通知」）。该文件在本次交接前刚被并发修改过，请在 Mac 上构建前确认这一行仍在（`grep -n requestAuthorization GuardIOS/App/GuardIOSApp.swift`），并在真机上确认弹窗出现、系统「设置 → 通知 → 使用管控」为允许。未授权时 Monitor/Tunnel 的本地通知会静默失败。
2. **`rule_mode` 语义（已按 UI 文案改代码，待真机验证）**：当前 Tunnel 的 `isFinderBlockedNow()` 要求 `rule_mode == "block"` 且额度 > 0 才在超额时回 NXDOMAIN；`meter` 模式下只计量不拦截（超额仍会记录到额事件/通知/推送）。**默认值是 `meter`**，所以联调第 ⑧ 项前必须在「管控」页打开「超额丢包（阻断模式）」开关。该逻辑在本次交接前刚被并发修改过，请以 Mac 上实际构建的代码为准。
3. **`quota_finder_minutes ≤ 0` = 不限（已修，待真机验证）**：Tunnel 的 `buildConfig` 现在只在键不存在时回退默认 20，显式写入 0 表示不限；Monitor 的 `quota(for:)` 同理。若真机上发现设 0 后仍有 20 分钟额度，先核对构建的是否为最新源码。
4. **`finder_domains_json` 已由主 App 写入**：`AppModel.init` 读取 bundle 的 `finder_domains.json`（`GuardConfig.loadDefault()`）后写入 App Group 的 `finder_domains_json`（若 App Group 中已有同版本或更新版本则保留）；Tunnel 每 10 秒读取重建 DomainMatcher。可选热更新：App Group 写入 `finder_domains_remote_url`（https/http）后 Tunnel 每小时拉取并要求版本号不降级。主 App 暂无该 URL 的设置界面。
5. **ledger 并发写**：Monitor 与 Tunnel 都是「读整对象-改-写回」，同时回调时会互相覆盖 `finder` 子对象/短视频游戏字段。真机上注意观察；可接受则不改。
6. **待 CI 验证的 API 漂移**：代码按 `docs/API_NOTES.md` 盲写（例如 `ShieldConfiguration` 初始化器参数顺序、`NETunnelProviderManager.saveToPreferences` 的 async 形式、`DeviceActivityCenter.stopMonitoring()` 无参形式）。若 CI 报编译错误，按报错对照 `docs/API_NOTES.md` 修。

## 1. 准备工作（可选：先在 Windows 上复现单测）

在 Windows 命令提示符（cmd）：
```bat
cd /d C:\Users\sjc\DSH20261213\GuardIOS\GuardCore
cmd /c "C:\Users\sjc\DSH20261213\GuardIOS\tools\swift.cmd test"
```
期望：`Executed 54 tests, with 0 failures`（实际输出为 SwiftPM 的 `Test Suite 'All tests' passed` 汇总）。给 Mac 的目录请**排除** `GuardCore/.build/`（本机有 `.build/` 残留，Windows 产物，体积大；`.gitignore` 已忽略 `.build`）。

## 2. 必做前提（Mac 侧）

### 2.1 工具链

- **Xcode 16.4**：Intel i5 Mac 的上限版本。App Store 安装后执行 `sudo xcode-select -s /Applications/Xcode.app`，`xcodebuild -version` 应显示 `Xcode 16.4`。
- **XcodeGen**（≥ 2.38.0，`project.yml` 要求）：
  ```bash
  brew install xcodegen
  xcodegen --version
  ```
- 测试真机：iPhone，iOS 16.0 及以上（`IPHONEOS_DEPLOYMENT_TARGET = 16.0`）；设备需要支持屏幕使用时间 / Family Controls（iPhone）。

### 2.2 账号与开发者后台

1. **付费 Apple Developer Program 账号**（个人）。必须付费：Family Controls capability 与 Network Extension（Packet Tunnel）都需要。
2. 在 Xcode 的 Signing & Capabilities 中为 **4 个 target** 登录同一 Team（`DEVELOPMENT_TEAM` 目前为空）——或在 `project.yml` 的 `settings.base.DEVELOPMENT_TEAM` 填 Team ID 后重新 `xcodegen generate`。
3. 在开发者后台（Certificates, Identifiers & Profiles → Identifiers）注册 4 个 App ID 与 1 个 App Group，并给各 App ID 开启 capability：

| App ID (Bundle ID) | target | 需要的 capability |
|---|---|---|
| `com.sjcj.guard.GuardIOS` | GuardIOS（主 App） | **Family Controls**、**App Groups** |
| `com.sjcj.guard.GuardIOS.MonitorExt` | MonitorExt（DeviceActivityMonitor） | **Family Controls**、**App Groups** |
| `com.sjcj.guard.GuardIOS.ShieldExt` | ShieldExt（ShieldConfiguration） | **App Groups**（不需要 Family Controls） |
| `com.sjcj.guard.GuardIOS.TunnelExt` | TunnelExt（Packet Tunnel） | **App Groups**、**Network Extensions** 勾选 **Packet Tunnel** |
| App Group `group.com.sjcj.guard` | — | 关联到以上 4 个 App ID |

  注意：Network Extensions capability 能否在后台勾选，以开发者后台实际显示为准；若后台不提供 Packet Tunnel 选项，请截图记录并反馈（可能与账号类型有关）。
  后台 capability 与 `project.yml` 中 entitlements 的对应关系：`com.apple.developer.family-controls`（主 App、MonitorExt）、`com.apple.security.application-groups = [group.com.sjcj.guard]`（4 个 target）、`com.apple.developer.networking.networkextension = [packet-tunnel-provider]`（TunnelExt）。

### 2.3 检查 `project.yml`

```bash
grep -n 'DEVELOPMENT_TEAM\|PRODUCT_BUNDLE_IDENTIFIER\|group.com.sjcj.guard' project.yml
```
- `DEVELOPMENT_TEAM: ""` 为空：在 Xcode 里逐个 target 选择 Team（改动只保存在 `*.xcodeproj`，会被再次生成覆盖），或把 Team ID 填进 `project.yml` 的 `settings.base.DEVELOPMENT_TEAM`。
- 4 个 Bundle ID 与 `group.com.sjcj.guard` 要与后台完全一致；如需改前缀，同时改 `project.yml`、`FinderModels.swift` 的 `SharedKeys.appGroup`、Monitor 的 `appGroup`、`TunnelProvider.swift` 的 `AppGroupKeys.appGroup`、`TunnelControl.providerBundleIdentifier`（代码中多处硬编码）。

## 3. Mac 侧步骤（按顺序）

### 3.1 获取目录（二选一）

```bash
# 方式 A：git 仓库（如果已推送 GitHub）
mkdir -p ~/Projects && cd ~/Projects
git clone https://github.com/<owner>/<repo>.git GuardIOS

# 方式 B：从 Windows 拷贝整个 GuardIOS 目录（共享/隔空投送/U 盘均可）
#   拷贝后删除 GuardCore/.build/ 与任何 *.xcodeproj/ 旧产物
cd ~/Projects/GuardIOS
rm -rf GuardCore/.build GuardIOS.xcodeproj build
```

### 3.2 生成工程并打开

```bash
cd ~/Projects/GuardIOS
xcodegen generate
ls GuardIOS.xcodeproj
open GuardIOS.xcodeproj
```
`xcodegen generate` 会按 `project.yml` 写出 `GuardIOS.xcodeproj`，以及各 target 的 Info.plist 与 entitlements（路径即 `project.yml` 中的 `info.path` / `entitlements.path`：`GuardIOS/App/Info.plist`、`GuardIOS/App/GuardIOS.entitlements`、`GuardIOS/Monitor/Info.plist`、`GuardIOS/Monitor/MonitorExt.entitlements`、`GuardIOS/Shield/Info.plist`、`GuardIOS/Shield/ShieldExt.entitlements`、`GuardIOS/Tunnel/Info.plist`、`GuardIOS/Tunnel/TunnelExt.entitlements`）。这些都是生成物，不需要手写，也不要提交。

### 3.3 签名与运行

1. Xcode 中选择 project `GuardIOS` → 依次选中 4 个 target → Signing & Capabilities：勾选 Automatically manage signing，Team 选你的 Team；确认 Bundle Identifier 与后台一致。
2. 确认每个 target 的 Capabilities 列表里有对应项（Family Controls / App Groups / Network Extensions）。若看不到某项：到开发者后台检查该 App ID 是否已开启 capability，再回 Xcode 重新勾选或删掉旧描述文件后重试。
3. iPhone 用数据线连接 Mac，首次需要在 iPhone 上「信任此电脑」；Xcode 顶部 destination 选你的 iPhone → Run（⌘R）。
   - 若提示设备未在开发者后台注册：用 Xcode 的自动签名即可自动注册（免费/付费账号均可）；若报 Provisioning profile doesn't include device，删掉重来。
   - 首次安装后 iPhone 可能提示「不受信任的开发者」：设置 → 通用 → VPN与设备管理 → 信任该开发者。
4. 安装成功后，主 App 名称「使用管控」。

### 3.4 首次部署后的 App 内操作

1. 「管控」页 → **屏幕使用时间授权** → 弹窗「允许」→ 状态变为已授权（`.individual` 自管模式）。
2. 「打开应用选择器」→ 在 FamilyActivityPicker 中勾选：应用里的抖音、快手（或你要管的短视频 App）与游戏类别 →「完成」。App 保存选择集并重新注册监控。
3. **每日额度**：按需调整短视频/游戏/视频号分钟数（Stepper 编辑结束后自动重新注册监控）。
4. **通知授权**：首次启动时 `GuardIOSApp.swift` 的 `didFinishLaunching` 会弹「允许通知」（请选择允许）。若没有弹窗：到 设置 → 通知 →「使用管控」确认已允许（可能之前被拒绝过）。
5. **视频号隧道**：打开「视频号隧道」开关 → 系统弹「允许添加 VPN 配置」→ 允许 → 状态变为已连接；系统「设置 → 通用 → VPN 与设备管理」可见 `视频号计量隧道`。
6. （可选）「设置」页填 Bark Key / ntfy 主题 / 企业微信 Key →「保存推送配置」→「报表」页「发送测试推送」验证。Key 只存本机 App Group，不要提交到仓库。

### 3.5 签名/安装错误速查

| 现象 | 原因与处理 |
|---|---|
| `Provisioning profile ... doesn't include the com.apple.developer.family-controls entitlement` / `... networkextension ...` | 后台对应 App ID 未开 capability，或 Xcode 缓存了旧描述文件。到后台开 capability → Xcode → Settings → Accounts → Download Manual Profiles；或删除 `~/Library/MobileDevice/Provisioning Profiles/` 下相关描述文件后重试。 |
| `App Group "group.com.sjcj.guard" is not listed in the Provisioning Profile` | App Group 没在后台创建，或没关联到这个 App ID。创建并关联后重新下载描述文件。 |
| `The bundle identifier cannot be registered to your development team` | Bundle ID 已被别人/别的 Team 注册；换前缀（见 2.3 的说明）或确认 Team 是否正确。 |
| `No such module 'GuardCore'`（已按本地包方案修复） | `project.yml` 顶层声明 `packages: GuardCore: { path: GuardCore }`，4 个 target 的 `dependencies` 均含 `- package: GuardCore` + `- product: GuardCore`（不再把 GuardCore 源文件直接塞进 target）。若 CI 仍报此错：确认 `GuardCore/Package.swift` 存在且 `library product GuardCore` 未被改名，然后删除 DerivedData 重新 `xcodegen generate`。 |
| `Signing for "MonitorExt" requires a development team` | `project.yml` 的 `DEVELOPMENT_TEAM` 为空且该 target 未选 Team。 |
| 安装后扩展不工作/App Group 降级 | 主 App「设置」页的「存储状态」会显示是否用了 App Group；若降级提示，说明 App Group entitlement 未生效。 |
| 无限 / 共享证书错误 / 「无法安装描述文件」 | 删除旧 App、清理 Derived Data（Xcode → Product → Clean Build Folder，或在终端 `rm -rf ~/Library/Developer/Xcode/DerivedData/GuardIOS-*`）后重跑。 |

## 4. 真机联调清单（技术路线 §6 的 10 项，按本项目实现调整）

> 通用：真机连 Mac → 打开 **Console.app** → 左侧选你的 iPhone → 右上搜索框输入 `Guard` 或 `DeviceActivity`（也过滤 subsystem `com.apple.DeviceActivity` / `com.apple.ManagedSettings`）。Tunnel 的调试日志是 `NSLog("[GuardTunnel] ...")`，仅在 Debug 构建（本工程默认 Debug）输出。主 App 内 `AppModel` 自身没有 NSLog 日志，靠 UI 状态判断。

| # | 检查项 | 操作 | 判据 | 现状 |
|---|---|---|---|---|
| ① | `.individual` 授权 | 「管控」页点授权 → 系统弹窗允许；再到「设置 → 屏幕使用时间」查看。 | 授权状态显示「已授权」；`AuthorizationCenter.shared.authorizationStatus == .approved`（Monitor 回调能触发的前提）。 | 待测 |
| ② | 选择集与 App Group 持久化 | FamilyActivityPicker 勾选抖音、快手及游戏类别 →「完成」；然后**上滑杀掉主 App 再重启**。 | 重启后「已选范围」仍显示同样的应用/类别数量；选择集存在 App Group 的 `selection` 键（JSON `FamilyActivitySelection`），`xcodegen` 生成的 entitlement 生效（「设置」页存储状态 = App Group）。 | 待测 |
| ③ | 阈值事件 `shortVideo` | 把短视频额度临时调到 2 分钟（Stepper 改为 2，自动重新注册监控）→ 刷抖音约 2 分钟。 | Console.app 过滤 `DeviceActivity` 可见 Monitor 回调（`eventWillReachThresholdWarning` 在 80% 约 1.6 分钟、`eventDidReachThreshold` 在 2 分钟）；或检查 App Group：`threshold_events` 出现 `shortVideo.warning` / `shortVideo`，`events` 出现两条记录。 | 待测 |
| ④ | Shield 遮罩文案 | 到额后重新打开抖音（或刚被锁的 App）。 | 显示自定义 Shield：标题「今日额度已用完」，副标题「明天 0 点自动解锁，或联系管理员」，主按钮「知道了」；点「知道了」关闭。 | 待测 |
| ⑤ | 日重置 | 次日 0 点后打开 App。日程 `intervalDidStart` 在 00:00 触发 → 清空 Shield 与所有 store 设置、写新账本。**临时验证技巧**：日程下限 15 分钟——把系统时间调到 23:50 前后（设置 → 通用 → 日期与时间 → 关闭自动设置）观察 00:00 回调；或把额度调大后等自然跨日。 | 0 点后 App 可正常打开；App Group `last_interval_start` 为今日 00:00 附近；账本短视频/游戏清零、`finder.date` 仍为今日。 | 待测 |
| ⑥ | 80% 预警通知 | 确认通知权限已允许（M1：首次启动弹窗，或 设置 → 通知 →「使用管控」）。把额度调小（如 2 分钟）刷到 80%（约 1.6 分钟）。 | 锁屏/横幅收到「GuardApp 预警：已用 80%」本地通知；`events` 出现 `level: "warning"`。 | 待测 |
| ⑦ | 隧道连接与视频号计量 | 打开隧道开关 → 系统「允许添加 VPN 配置」→ 允许 → 状态已连接；切到**蜂窝数据**再刷视频号 3–5 分钟（期间不要打开其他视频 App 以免干扰）。 | ① VPN 弹窗出现一次并连接成功；② Console 可见 `[GuardTunnel] tunnel started` / `config reloaded`；③ 视频号能正常播放；④ 刷完后「报表」页视频号活跃分钟 > 0 且每分钟内至少一次 DNS 查询（命中 `finder.video.qq.com` / `channels.weixin.qq.com` 或其 CNAME）。**误差判据**：本项目是 DNS-only 隧道，分钟账是近似值（有命中查询的分钟即记 1 分钟）；路线原文「误差 < 3 分钟」的字节级判据在 M2 重新评估——当前以「与肉眼统计的分钟数大致一致（误差 < 3 分钟）」作参考判据，并记录 DNS 缓存导致的低估/高估情况。 | 待测 |
| ⑧ | 超额拦截（NXDOMAIN） | **先在「管控」页打开「超额丢包（阻断模式）」开关**（默认是只计量，只计量不会拦截）；把视频号额度调到 1 分钟 → 刷视频号超过 1 分钟；到额后退出并重新进入视频号，触发新的域名解析。 | 视频号转圈/加载失败（新域名 NXDOMAIN），微信聊天、支付、朋友圈正常；Console 可见 `GuardApp 到额` 相关通知发送；`events` 出现 `category: "finder"`、`level: "exceeded"`。注意：已缓存 IP/已建立连接/DoH 可能漏网，属已知限制。 | 待测 |
| ⑨ | 推送到达 | 配置 Bark/ntfy/企业微信任一通道 → 把短视频额度设为 2 分钟刷到额（或视频号设 1 分钟超额）。 | 到额后 **1 分钟内**对应通道收到「GuardApp 到额」/「GuardApp 预警：已用 80%」推送。链路：Monitor 直接发（`pending_pushes` 由 Tunnel 每 30 秒轮询补发；Monitor 的本地通知 + 入队推送文案相同，推送可能比本地通知慢 ≤30 s）。**注意**：VPN 未开启时 Tunnel 不轮询，Monitor 入队的推送会一直留在队列里，直到隧道连接后最多 30 秒才发出（VPN 关闭期间主 App 回到前台时，若有今日到额事件，会经 `sendCatchUpPushIfNeeded` 发一条「GuardIOS 今日到额补报」降级推送）；主 App 的「发送测试推送」可单独验证通道，但必须保持 VPN 开启才能测到「到额 1 分钟内」的推送路径。 | 待测 |
| ⑩ | 报表沙箱说明 | 「报表」页查看今日账本与阈值事件。 | 本工程**不做** `DeviceActivityReport` 扩展：逐 App 精确时长无法上报；「报表」页只展示阈值事件账本（短视频/游戏分钟 = 额度或 0）与视频号网络侧账本（活跃分钟 + 命中查询次数）。页面底部有该说明。 | 待测 |

判定为通过时把「现状」改为「✅ 待填日期」并记录设备型号、iOS 版本、微信版本（影响 W1 校准）。

### 日志查看方法

1. iPhone 用数据线连接 Mac，打开「Console.app」。
2. 左侧边栏选择设备（你的 iPhone）；搜索框输入 `Guard`（能看到 `[GuardTunnel]` 日志）、`DeviceActivity`、`ManagedSettings`；日期/时间范围选中复现操作的时间段。
3. Xcode 的 Window → Devices and Simulators 窗口中也有 Open Console 按钮，可看到同一设备的日志流。
4. 注意 Monitor 扩展的日志默认较少：若什么都没看到，先把 Console 的「Action」设为 Include Info/Debug Messages，确认手机时间与 Mac 时间可比。

### 调试时如何查看 App Group 内容（可选）

App Group 的 UserDefaults 存在设备上的 `group.com.sjcj.guard` 容器中。最直接的办法是在主 App / Console 输出里看，或临时加一行日志打印 `UserDefaults(suiteName: "group.com.sjcj.guard")?.dictionaryRepresentation()` 的键（不要打印推送 Key）。也可用 Xcode 下载容器（Window → Devices and Simulators → 选择 App → 齿轮 → Download Container）后在 `AppData/Library/Preferences/group.com.sjcj.guard.plist` 中查看。

## 5. GitHub CI 步骤

1. 在 GitHub 创建**私有**仓库（建议 Private；`finder_domains.json` 可公开，但推送 Key 永远不进仓库）。本机（Windows）未安装 git，可在 Mac 侧提交推送，或用 GitHub Desktop 上传，或把目录打成 zip 后在 GitHub 网页上传。
2. Mac 上（如未 clone）：
   ```bash
   cd ~/Projects/GuardIOS
   git init
   git add -A
   git commit -m "GuardIOS W1-W3 initial import"
   git branch -M main
   git remote add origin https://github.com/<owner>/<repo>.git
   git push -u origin main
   ```
   提交前确认没有 `GuardCore/.build/`、`GuardIOS.xcodeproj/`、`*.entitlements` 生成物、任何 `bark_key`/`wecom_key`/`ntfy_topic` 的真实值（`.gitignore` 已覆盖构建产物，但不覆盖你的本地配置）。
3. 打开仓库 → Actions → 运行 `iOS Build`（push 触发，或 Actions → iOS Build → Run workflow）。等待两个 job：
   - `Build GuardIOS (unsigned)`：`xcodegen generate` + `xcodebuild ... CODE_SIGNING_ALLOWED=NO build`
   - `GuardCore swift test`：`swift test`（应与 Windows 一样 54 tests passed）
4. **绿色 = 编译验收通过**。若 `build` 红：
   - 在 job 页面展开 `Show errors` 步骤看 `error:` 行；
   - 下载该 run 的 artifact **`xcodebuild-log`**（含 `xcodebuild.log` 与 `build/Logs/Build/*.xcactivitylog`，保留 14 天）；`xcodebuild.log` 可在 Xcode 中打开（.xcactivitylog 由 Xcode 直接打开）。
   - 把报错行与 `xcodebuild -version` 一起回填到本文「执行记录」；常见为 API 签名与 iOS 18.5 SDK 不一致，按 `docs/API_NOTES.md` 修正后重新推送。
5. `core-tests` 红：查看该 job 的 `swift test` 输出；包本身仅依赖 Foundation，Windows 上已通过，如 CI 上失败多半是 Xcode 16.4 的 Swift 版本告警被当作错误（检查 `Package.swift` 的 `swiftLanguageVersions` 是否要显式写 5）。

### 敏感数据说明

- 可以进仓库：`config/finder_domains.json`（只是域名清单）、`docs/` 下文档、`tools/` 脚本、`GuardCore/Tests/.../Fixtures/finder_domains.json`。
- 不进仓库：任何推送 Key（Bark Key、企业微信机器人 Key、ntfy 私有主题）、Apple 证书与描述文件、`DEVELOPMENT_TEAM` 若不想公开可留空由本机 Xcode 选 Team。推送配置只在手机上通过 UI 输入，存本机 App Group。
- 不要提交 `GuardCore/.build/`、`build/`、`DerivedData/`、`*.entitlements`（生成物，`.gitignore` 已忽略；entitlements 由 `project.yml` 生成，不冲突）。

## 6. 账号 / Bundle ID / App Group 信息表

| 项 | 值 | 备注 |
|---|---|---|
| Apple Developer Team | 待填 Team ID | 付费个人账号；`project.yml` 的 `DEVELOPMENT_TEAM` 留空 |
| 主 App Bundle ID | `com.sjcj.guard.GuardIOS` | target `GuardIOS`，显示名「使用管控」 |
| Monitor 扩展 | `com.sjcj.guard.GuardIOS.MonitorExt` | `com.apple.deviceactivity.monitor-extension`，显示名「使用管控监控」 |
| Shield 扩展 | `com.sjcj.guard.GuardIOS.ShieldExt` | `com.apple.ManagedSettingsUI.shield-configuration-service`，显示名「使用管控提示」 |
| Tunnel 扩展 | `com.sjcj.guard.GuardIOS.TunnelExt` | `com.apple.networkextension.packet-tunnel`，显示名「使用管控隧道」；VPN 显示名「视频号计量隧道」 |
| App Group | `group.com.sjcj.guard` | 4 个 target 共用；代码硬编码于 `FinderModels.swift`、Monitor、Tunnel 三处 |
| Signing | Automatic，`CODE_SIGN_STYLE = Automatic` | 证书与描述文件由 Xcode 管理 |
| Bundle ID 前缀 | `com.sjcj.guard` | XcodeGen `bundleIdPrefix`；`project.yml` 里每个 target 又显式写了 `PRODUCT_BUNDLE_IDENTIFIER` |
| 部署目标 | iOS 16.0，Swift 5.9，Xcode 16.4（iOS 18.5 SDK） | `project.yml` 的 `deploymentTarget.iOS: "16.0"` |
| CI runner | `macos-15` + Xcode 16.4 | `.github/workflows/ios.yml` |

## 7. 已知风险与后续待办

| 优先级 | 事项 | 说明 |
|---|---|---|
| P0 | M1 通知授权 | `GuardIOSApp.swift` 的 `didFinishLaunching` 已调用 `requestAuthorization(options: [.alert, .sound, .badge])`；构建前确认该行仍在（并发修改过），真机上确认授权弹窗出现（见「已知问题 1」）。 |
| P0 | 首次 CI 编译 | W3 是 Windows 盲写，API 签名以 `docs/API_NOTES.md` 为准；iOS 18.5 SDK 下若 API 漂移（`ShieldConfiguration` 初始化器、`DeviceActivityCenter` async 方法等），按 CI 报错修。`import GuardCore` 在「同 target 直接编译源码」模式下可能报 `No such module 'GuardCore'`，删掉各文件的 `import GuardCore` 即可。 |
| P1 | Tunnel 近似计量的局限 | DNS 缓存（TTL 内不重复查询）低估活跃分钟；后台静默刷新高估；NXDOMAIN 拦截只覆盖新域名解析，已缓存 IP/已建连接/DoH/DoT 漏网；QUIC 流量不经隧道；IPv6 未接管。M2 阶段再评估是否改为全流量隧道 + 字节计量（`ActiveMinuteBucket` 的字节阈值版本已就绪）。 |
| P2 | `rule_mode` 默认值 | 默认 `meter`（只计量），超额拦截需用户在「管控」页打开「超额丢包（阻断模式）」；是否把默认改为 `block` 请在真机确认体验后决定。 |
| P3 | 视频号额度 ≤ 0 | 已修（键不存在才回退默认，显式 0 = 不限），真机验证。 |
| P1 | 域名热更新为半自动 | 主 App 启动时把 bundle 的 `finder_domains.json` 写入 App Group（版本不旧于现有值时不覆盖）；Tunnel 支持 `finder_domains_remote_url` 每小时拉取（版本不降级）。主 App 暂无该 URL 的设置界面，需要时可在 App Group 手写该 key 或后续加设置项。 |
| P2 | 真实抓包样本替换测试夹具 | W1 完成后，把 A/B/C 抓到的真实 DNS 应答/ClientHello 放进 `GuardCore/Tests/GuardCoreTests/Fixtures/`（替换合成样本 `hello_finder.bin`、`hello_wechat.bin`、`answer.bin`），并在 `DNSParserTests` / `SNIParserTests` / `DomainMatcherTests` 中加断言（例如「真实视频号 DNS 应答解析出 A 记录且被 `DomainMatcher` 命中」「真实聊天应答不被命中」）。 |
| P2 | `config/finder_domains.json` 定稿 | 用 W1 SOP 输出（G0 预验证 + A/B/C + 人工复核）更新：`config_version` +1、`wechat_version`、`calibrated_at`；同步更新 `GuardCore` 的 `GuardConfig.defaultConfig`（当前硬编码两条域名，与 JSON 同值）。 |
| P2 | 微信版本跟踪 | 微信大版本更新后重跑 W1 的 B/C 段，必要时发新版本配置。 |
| P2 | 扩展内存/性能 | Tunnel 为常驻扩展：`readPackets` 循环 + 1 秒定时器；上游 DNS 查询在独立 `upstreamQueue` 异步执行（不阻塞 netQueue），结果回到 netQueue 回注。若真机下 DNS 明显变慢，再评估。`dns.serverAddresses` 追加了 `fe80::1`（IPv6 booster：让系统在 AAAA 查询时仍走 IPv4 DNS），属盲写，需真机确认。 |
| P3 | `guard` 命名 store | Monitor 同时写默认 store 与 `guard` store；`clearAllSettings()` 两个都清。可在联调时确认是否有副作用（例如其他 App 的 Shield 设置）。 |
| P3 | 隐私/合规 | 个人自用开发签名，不做分发；推送 Key 不进仓库；隧道 DNS 上游为公共 DNS；AdGuard 参考源码的许可证需再发布前核对。 |

## 8. 参考文档

- `README.md`：项目结构、组件说明、共享 key 表、JSON 结构、本地构建、CI、已知限制。
- `setup-xcodegen-on-mac.md`：Mac/CI 生成工程步骤（简版）。
- `docs/API_NOTES.md`：Apple API 签名备忘（盲写依据）。
- `docs/W1_CALIBRATION.md`：W1 域名校准 SOP。
- `tools/w1/README.md`：抓包工具说明。
- 技术路线原文（工作区根目录）：`iOS管控Windows先行开发技术路线.md`、`短视频管控iOS技术路线.md`。

## 9. 执行记录（Mac 侧回填）

| 日期 | 事项 | 结果 |
|---|---|---|
| 待填 | `xcodegen generate` | |
| 待填 | Xcode 16.4 真机构建/安装 | |
| 待填 | CI `build` job | |
| 待填 | CI `core-tests` job | |
| 待填 | 真机联调 ①–⑩ | |
