# iOS 盲写 API 备忘（团队共享，持续更新）

> 目的：W3 盲写的 UIKit/SwiftUI/NetworkExtension/FamilyControls 代码在 Windows 上无法编译，
> 所以所有 Apple API 签名必须以此文件（经官方文档/开源参考核实）为准，避免瞎猜。
> 参考源码已落到 `GuardIOS/references/`（AdGuard TunnelProvider.swift / Info.plist）。

## 0. 通用

- 部署目标：iOS 16.0；Swift 5.9（Xcode 16.4 / iOS 18.5 SDK 编译）。
- Bundle ID 方案（XcodeGen `bundleIdPrefix: com.sjcj.guard`）：
  - 主 App：`com.sjcj.guard.GuardIOS`
  - Monitor 扩展：`com.sjcj.guard.GuardIOS.MonitorExt`
  - Shield 扩展：`com.sjcj.guard.GuardIOS.ShieldExt`
  - Tunnel 扩展：`com.sjcj.guard.GuardIOS.TunnelExt`
  - App Group：`group.com.sjcj.guard`（entitlement key `com.apple.security.application-groups`）
  - 可选：主 App 的 Network Extension entitlement 只给 Tunnel 扩展 `com.apple.developer.networking.networkextension = [packet-tunnel-provider]`；主 App 与 Monitor 用 ENTUNNEL 不需要。
- App Group 读写（主 App 与扩展同一路径）：
  ```swift
  guard let defaults = UserDefaults(suiteName: "group.com.sjcj.guard") else { ... }
  defaults.set(data, forKey: key)   // 写后无需 synchronize()，但扩展可能稍后读到 → 跨进程读可考虑 FileManager 容器 + atomic write
  ```
- 扩展不能用第三方便利库（已在 GuardCore 里自实现所有 JSON/HTTP/Packet 处理）。

## 1. FamilyControls（仅在 App target 与 Monitor target 中 import）

```swift
import FamilyControls
try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
// 或回调式：AuthorizationCenter.shared.requestAuthorization(for: .individual) { result in ... }
let status = AuthorizationCenter.shared.authorizationStatus  // .notDetermined / .denied / .approved
```
- `FamilyActivitySelection` 是 Codable：`applicationTokens: Set<ApplicationToken>`, `categoryTokens: Set<ActivityCategoryToken>`, `webDomainTokens: Set<WebDomainToken>`（公开属性）。
- 选择器：
  ```swift
  FamilyActivityPicker(selection: $selection)   // SwiftUI view, iOS 15+
  ```
- `ApplicationToken` / `ActivityCategoryToken` 是 `Codable`, `Hashable`。

## 2. DeviceActivity（Main App 注册；Monitor 扩展回调）

```swift
import DeviceActivity

extension DeviceActivityName {
    static let daily = DeviceActivityName("daily")
}
extension DeviceActivityEvent.Name {
    static let shortVideo = DeviceActivityEvent.Name("shortVideo")
    static let games = DeviceActivityEvent.Name("games")
}

let schedule = DeviceActivitySchedule(
    intervalStart: DateComponents(hour: 0, minute: 0),
    intervalEnd: DateComponents(hour: 0, minute: 0),
    repeats: true
)
let shortVideoEvent = DeviceActivityEvent(
    applications: selection.applicationTokens,   // Set<ApplicationToken>
    threshold: DateComponents(minute: 40)         // DateComponents
)
let gamesEvent = DeviceActivityEvent(
    categories: categoryTokens,                   // Set<ActivityCategoryToken>
    threshold: DateComponents(minute: 60)
)
try DeviceActivityCenter().startMonitoring(.daily, during: schedule, events: [.shortVideo: shortVideoEvent, .games: gamesEvent])
```
- `DeviceActivityEvent` 还有 init(categories: Set<ActivityCategoryToken>, webDomains: Set<WebDomainToken>, threshold: DateComponents)、只带 applications 的 init，以及可同时带 applications+categories 的版本（iOS 16+）。保险起见用：
  `DeviceActivityEvent(applications: Set<ApplicationToken>, categories: Set<ActivityCategoryToken>, webDomains: Set<WebDomainToken>, threshold: DateComponents)` —— 该初始化器 iOS 16.0+ 可用（旧的是 iOS 15 的 applications/categories 分开版）。若 CI 报错，退回只传 applications 或只传 categories 的最简版本。
- `DeviceActivityCenter.startMonitoring(_ activity: DeviceActivityName, during schedule: DeviceActivitySchedule, events: [DeviceActivityEvent.Name: DeviceActivityEvent])` throws。
- `DeviceActivityCenter().stopMonitoring(_ activities: [DeviceActivityName])`，`stopMonitoring()`（停止全部）。
- `DeviceActivityMonitor` 子类回调（扩展 target，import DeviceActivity）：
  ```swift
  class DeviceActivityMonitorExtension: DeviceActivityMonitor {
      override func intervalDidStart(for activity: DeviceActivityName) {}
      override func intervalDidEnd(for activity: DeviceActivityName) {}
      override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {}
      override func eventWillReachThresholdWarning(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {}
  }
  ```
- 注意：Monitor 扩展里**不能**使用 SwiftUI 弹窗类 API；本地通知用 `UNUserNotificationCenter.current().add(UNNotificationRequest(...))`（需要主 App 里先 requestAuthorization）。

## 3. ManagedSettings（Monitor 扩展里上锁）

```swift
import ManagedSettings

let store = ManagedSettingsStore()          // 或 ManagedSettingsStore(named: .init("guard"))
store.shield.applications = selection.applicationTokens            // Set<ApplicationToken>?
store.shield.applicationCategories = .specific(selection.categoryTokens)  // ShieldSettings.ActivityCategoryPolicy<Application>.specific(Set<ActivityCategoryToken>) (.all 也是该枚举成员)
store.shield.webDomains = selection.webDomainTokens
store.clearAllSettings()                     // 清除该 store 的全部限制
```
- `ShieldSettings.applicationCategories` 类型是 `ShieldSettings.ActivityCategoryPolicy<Application>?`（枚举：`.none`, `.all(except:)`, `.specific(_:)`）。

## 4. ShieldConfiguration / ShieldAction 扩展（ManagedSettingsUI）

```swift
import ManagedSettingsUI
import ManagedSettings

class ShieldConfigurationExtension: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration { ... }
    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration { ... }
    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration { ... }
    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration { ... }
}

class ShieldActionExtension: ShieldActionDelegate {
    // 注意：handle 的 for: 参数类型是 ApplicationToken / ActivityCategoryToken / WebDomainToken（不是 Application/ActivityCategory/WebDomain）。
    // ShieldActionDelegate 在 ManagedSettings；ApplicationToken/ActivityCategoryToken/WebDomainToken 也在 ManagedSettings
    // （developer.apple.com/documentation/managedsettings/applicationtoken），不在 FamilyControls。
    // ShieldExt 无 family-controls entitlement → 不应 import FamilyControls。
    override func handle(action: ShieldAction, for application: ApplicationToken, completionHandler: @escaping (ShieldActionResponse) -> Void) { ... }
    override func handle(action: ShieldAction, for category: ActivityCategoryToken, completionHandler: @escaping (ShieldActionResponse) -> Void) { ... }
    override func handle(action: ShieldAction, for webDomain: WebDomainToken, completionHandler: @escaping (ShieldActionResponse) -> Void) { ... }
}
```
- `ShieldConfiguration` 初始化器：
  ```swift
  ShieldConfiguration(
      backgroundBlurStyle: UIBlurEffect.Style,
      backgroundColor: UIColor?,
      icon: UIImage?,
      title: ShieldConfiguration.Label,
      subtitle: ShieldConfiguration.Label,
      primaryButtonLabel: ShieldConfiguration.Label?,
      primaryButtonBackgroundColor: UIColor?,
      secondaryButtonLabel: ShieldConfiguration.Label?
  )
  ```
  `ShieldConfiguration.Label(text: String, color: UIColor)`。
- `ShieldAction`：`.primaryButtonPressed`, `.secondaryButtonPressed`（还有 `.close` 等 iOS 17 的新成员；只用前两个最保险）。
- `ShieldActionResponse`：`.close`, `.defer`, `.none`（`.defer` 让系统稍后处理）。
- Shield 扩展 Info.plist：
  - `NSExtensionPointIdentifier` = `com.apple.ManagedSettingsUI.shield-configuration-service`（ShieldConfiguration）；
  - `NSExtensionPrincipalClass` = `$(PRODUCT_MODULE_NAME).ShieldConfigurationExtension`；
  - ShieldAction 扩展的 point identifier = `com.apple.ManagedSettings.shield-action-service`。
  - 两个放在同一个 target 也可（同一 extension 进程里两个 principal class 不行 → 需要两个 target 或在一个 target 里两个类但 NSExtension 只能一个 principal）。**方案 A（推荐）**：ShieldExt 只做 ShieldConfiguration；ShieldAction 若需要独立 target 就再加（见 §6 决策）。
- Monitor 扩展 Info.plist：`NSExtensionPointIdentifier` = `com.apple.deviceactivity.monitor-extension`；`NSExtensionPrincipalClass` = `$(PRODUCT_MODULE_NAME).DeviceActivityMonitorExtension`。

## 5. NetworkExtension（Tunnel 扩展）

```swift
import NetworkExtension

class PacketTunnelProvider: NEPacketTunnelProvider {
    override func startTunnel(options: [String : NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        // 注意：接口地址与虚拟 DNS 地址要分开（如接口 10.8.0.1、DNS 10.8.0.2），并把 DNS 地址路由进隧道；
        // 若 DNS 服务器地址 == 接口自身地址，系统可能把包当作本地交付而不进入 packetFlow。
        let ipv4 = NEIPv4Settings(addresses: ["10.8.0.1"], subnetMasks: ["255.255.255.255"])
        ipv4.includedRoutes = [NEIPv4Route(destinationAddress: "10.8.0.2", subnetMask: "255.255.255.255")]
        ipv4.excludedRoutes = []
        settings.ipv4Settings = ipv4
        settings.mtu = 1500
        let dns = NEDNSSettings(servers: ["10.8.0.2"])
        dns.matchDomains = [""]                                 // 全部域名走隧道内 DNS
        settings.dnsSettings = dns
        setTunnelNetworkSettings(settings) { error in
            if let error = error { completionHandler(error); return }
            // 读包
            self.packetFlow.readPackets { packets, protocols in ... }
            completionHandler(nil)
        }
    }
    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) { ... completionHandler() }
    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) { ... }
}
```
- `packetFlow.readPackets(completionHandler: @escaping ([Data], [NSNumber]) -> Void)`：协程按包返回，protocol 号 2=IPv4, 10=IPv6（AF_INET=2, AF_INET6=30 on Apple；实际 NetworkExtension 传 `NSNumber`（AF_INET=2 / AF_INET6=30））。
- `packetFlow.writePackets(_ packets: [Data], withProtocols protocols: [NSNumber])`。
- **路由自环（重要，已由 Apple 论坛确认）**：provider 进程自己发起的连接（URLSession / NWConnection / BSD socket）由 NECP 策略强制**越过隧道**走物理网卡（Apple DTS：packet tunnel provider 自身的流量不会回到自己的隧道）。所以：
  - Tunnel 扩展内直接用 `URLSession` 做 HTTP 推送、用 BSD UDP socket（或 `NWConnection`）转发 DNS 上游即可，**不会形成环路**；
  - **不要用** `NEProvider.createTCPConnection` / `createUDPSession`（iOS 18 起废弃，且是 NWTCPConnection 老 API）；一律用 Network.framework（`import Network`）或 POSIX socket。
  - 转发 DNS 用 BSD UDP socket 最简单（`socket(AF_INET, SOCK_DGRAM, 0)` → `sendto`；`recvfrom` 带超时用 `poll`），也可靠。
  - HTTP 推送用 `URLSession.shared.dataTask(with:)` 即可（在扩展里 URLSession 是非阻塞回调）。
- Tunnel 扩展 Info.plist：
  - `NSExtensionPointIdentifier` = `com.apple.networkextension.packet-tunnel`
  - `NSExtensionPrincipalClass` = `$(PRODUCT_MODULE_NAME).PacketTunnelProvider`
  - `NSExtensionAttributes` 里放 `NEProviderClasses` = `{"com.apple.networkextension.packet-tunnel": "$(PRODUCT_MODULE_NAME).PacketTunnelProvider"}`。
- 主 App 创建/启动 VPN 配置（NETunnelProviderManager）：
  ```swift
  let proto = NETunnelProviderProtocol()
  proto.providerBundleIdentifier = "com.sjcj.guard.GuardIOS.TunnelExt"
  proto.serverAddress = "GuardApp"           // 显示用
  let mgr = NETunnelProviderManager()
  mgr.protocolConfiguration = proto
  mgr.localizedDescription = "GuardApp 视频号隧道"
  mgr.isEnabled = true
  try await mgr.saveToPreferences()          // 或 saveToPreferences(completionHandler:)
  try await mgr.loadFromPreferences()
  try await mgr.connection.startVPNTunnel()  // 第一次会弹「允许添加 VPN 配置」
  ```
  - `manager.connection.status` 观察用 `NotificationCenter` 的 `.NEVPNStatusDidChange` + `sessionDidStop` / KVO 不必须。
  - iOS 16+ async API：`loadFromPreferences()` / `saveToPreferences()` 在 Swift 里以 `try await manager.loadFromPreferences()` 暴露（如果 CI 报没有 async 版本，用带 completionHandler 的回调版本）。
- 注意：扩展 target 的 `NSExtension` 如果主 App 同时用 SwiftUI，二者不共享代码（各自编译进各自 target）→ GuardCore 源文件要同时加入 App、Monitor、Shield、Tunnel 四个 target 的 `sources`。

## 6. 目标与文件布局（XcodeGen）

```
GuardIOS/
  project.yml
  GuardCore/                  # SwiftPM 包（W2）：Package.swift Sources/GuardCore Tests/GuardCoreTests
  GuardIOS/App/               # 主 App（SwiftUI）
    GuardIOSApp.swift
    AppState.swift            # 共享状态（配额配置/选择集/推送配置/隧道状态）
    ContentView.swift         # 主界面（TabView: 管控/设置/报表）
    SelectionPickerView.swift
    QuotaSettingsView.swift
    TunnelControlView.swift   # 启停 VPN、状态
    ReportView.swift          # DeviceActivityReport（或简化报表）
    PushSettingsView.swift
    Store/AppGroupStore.swift # App Group UserDefaults 读写（选择集、配额、状态、配置）
    Store/LocalNotifier.swift
    Resources/Assets.xcassets/ (AppIcon 可选, AccentColor)
    Info.plist
  GuardIOS/Monitor/           # DeviceActivityMonitor 扩展
    DeviceActivityMonitorExtension.swift
    Info.plist
  GuardIOS/Shield/            # ShieldConfiguration + (可选 ShieldAction)
    ShieldConfigurationExtension.swift
    ShieldActionExtension.swift
    Info.plist
  GuardIOS/Tunnel/            # NEPacketTunnelProvider
    TunnelProvider.swift
    Info.plist
  config/finder_domains.json  # 与 GuardCore/tests 使用的同一份；构建时作为 App 资源 bundle 拷贝
  .github/workflows/ios.yml
  HANDOFF.md
```
- XcodeGen 通过顶层 `packages: GuardCore: { path: GuardCore }` 引用本地 SwiftPM 包（GuardCore/Package.swift），每个 target 的 dependencies 里加 `- package: GuardCore` + `- product: GuardCore`；源码里 `import GuardCore` 可用。**不要**再把 GuardCore 源文件目录直接写进 target sources（那样 `import GuardCore` 会报 No such module）。Monitor/Shield 只要用得到 GuardCore 的类型才加；Tunnel 一定要（QuotaEngine/DNSParser/SNIParser/DomainMatcher/ConfigStore/PushPayload/ActiveMinuteBucket）。
- 每个 target 的 `info.plist` 由 XcodeGen 生成或手写，二选一，确保 `NSExtensionPointIdentifier` 等字段存在。

## 7. SwiftUI 可用控件（iOS 16）

- `NavigationStack`（iOS 16+ 可用）、`TabView`、`Form`、`Section`、`Toggle`、`Stepper`、`Picker`、`List`、`Button`、`Text`、`Gauge`、`ProgressView`、`Label`、`NavigationLink`、`@State`/`@Published`/`@ObservedObject`/`@EnvironmentObject`、`@AppStorage`。
- `FamilyActivityPicker` 需要 import FamilyControls，仅主 App target 可用。
- 不要用 iOS 17+ 才有的 API：`@Observable`、`ContentUnavailableView`、`SwiftData`、`TipKit`、`.onChange(of:) { old, new in }` 双参数新签名（iOS 17，需显式写 `{ old, new in }`）— 用旧版单参 `.onChange(of: value) { newValue in }`（iOS 14+ 可用，iOS 17 SDK 下仅弃用警告）。
- 不要用 `UIImage` 之外的 UIKit 复杂 API；需要图标用 SF Symbols 字符串名。
