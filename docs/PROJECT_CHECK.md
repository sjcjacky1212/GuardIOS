# GuardIOS — XcodeGen 工程描述校验报告

- 校验脚本：tools/check_project.py（Windows 上运行；只做文本/结构解析，不调用 xcodegen 本体）
- 校验对象：project.yml、GuardCore/Package.swift、config/finder_domains.json、.github/workflows/ios.yml、GuardIOS/{App,Monitor,Shield,Tunnel}/*.swift
- 生成方式：python tools/check_project.py --report docs/PROJECT_CHECK.md

**汇总：PASS 94 / FAIL 0 / WARN 5**

| 编号 | 分组 | 检查项 | 结论 |
|---|---|---|---|
| 1 | A | project.yml YAML 可解析 | **PASS** |
| 2 | A | targets 集合 = {GuardIOS, MonitorExt, ShieldExt, TunnelExt} | **PASS** |
| 3 | A | GuardIOS.type == application | **PASS** |
| 4 | A | MonitorExt.type == app-extension | **PASS** |
| 5 | A | ShieldExt.type == app-extension | **PASS** |
| 6 | A | TunnelExt.type == app-extension | **PASS** |
| 7 | A | project name 存在 | **PASS** |
| 8 | B | GuardIOS.sources 路径存在且非空（.swift 清单） | **PASS** |
| 9 | B | MonitorExt.sources 路径存在且非空（.swift 清单） | **PASS** |
| 10 | B | ShieldExt.sources 路径存在且非空（.swift 清单） | **PASS** |
| 11 | B | TunnelExt.sources 路径存在且非空（.swift 清单） | **PASS** |
| 12 | B | GuardIOS.resources 路径存在（config/finder_domains.json） | **PASS** |
| 13 | B | MonitorExt.resources 路径存在 | **WARN** |
| 14 | B | ShieldExt.resources 路径存在 | **WARN** |
| 15 | B | TunnelExt.resources 路径存在 | **WARN** |
| 16 | B | config/finder_domains.json 合法 JSON 且含 channels_domains 等键 | **PASS** |
| 17 | C | packages.GuardCore 本地路径存在且含 Package.swift | **PASS** |
| 18 | C | SwiftPM library product GuardCore 存在（文本解析 Package.swift） | **PASS** |
| 19 | C | GuardIOS 依赖 package GuardCore / product GuardCore | **PASS** |
| 20 | C | MonitorExt 依赖 package GuardCore / product GuardCore | **PASS** |
| 21 | C | ShieldExt 依赖 package GuardCore / product GuardCore | **PASS** |
| 22 | C | TunnelExt 依赖 package GuardCore / product GuardCore | **PASS** |
| 23 | C | GuardIOS 依赖 MonitorExt / ShieldExt / TunnelExt | **PASS** |
| 24 | C | GuardIOS 源码 import GuardCore ↔ package 依赖一致 | **PASS** |
| 25 | C | MonitorExt 源码 import GuardCore ↔ package 依赖一致 | **PASS** |
| 26 | C | ShieldExt 源码 import GuardCore ↔ package 依赖一致 | **PASS** |
| 27 | C | TunnelExt 源码 import GuardCore ↔ package 依赖一致 | **PASS** |
| 28 | D | 每个 target 显式声明 PRODUCT_BUNDLE_IDENTIFIER | **PASS** |
| 29 | D | PRODUCT_BUNDLE_IDENTIFIER 两两唯一 | **PASS** |
| 30 | D | MonitorExt bundle id 前缀 == com.sjcj.guard.GuardIOS.* | **PASS** |
| 31 | D | ShieldExt bundle id 前缀 == com.sjcj.guard.GuardIOS.* | **PASS** |
| 32 | D | TunnelExt bundle id 前缀 == com.sjcj.guard.GuardIOS.* | **PASS** |
| 33 | D | GuardIOS INFOPLIST_FILE/CODE_SIGN_ENTITLEMENTS 与 info/entitlements.path 一致（生成物路径自洽） | **PASS** |
| 34 | D | MonitorExt INFOPLIST_FILE/CODE_SIGN_ENTITLEMENTS 与 info/entitlements.path 一致（生成物路径自洽） | **PASS** |
| 35 | D | ShieldExt INFOPLIST_FILE/CODE_SIGN_ENTITLEMENTS 与 info/entitlements.path 一致（生成物路径自洽） | **PASS** |
| 36 | D | TunnelExt INFOPLIST_FILE/CODE_SIGN_ENTITLEMENTS 与 info/entitlements.path 一致（生成物路径自洽） | **PASS** |
| 37 | D | TunnelControl.providerBundleIdentifier 字面量 == TunnelExt bundle id | **PASS** |
| 38 | D | App Group 字符串 group.com.sjcj.guard 在 entitlements / FinderModels / Monitor / Tunnel 一致 | **PASS** |
| 39 | D | GuardIOS entitlements 属性 | **PASS** |
| 40 | D | MonitorExt entitlements 属性 | **PASS** |
| 41 | D | TunnelExt entitlements 属性 | **PASS** |
| 42 | D | ShieldExt entitlements 属性 | **PASS** |
| 43 | D | GuardIOS NetworkExtension 使用 ↔ entitlement 一致 | **WARN** |
| 44 | D | MonitorExt NetworkExtension 使用 ↔ entitlement 一致 | **PASS** |
| 45 | D | ShieldExt NetworkExtension 使用 ↔ entitlement 一致 | **PASS** |
| 46 | D | TunnelExt NetworkExtension 使用 ↔ entitlement 一致 | **PASS** |
| 47 | E | MonitorExt.info NSExtensionPointIdentifier == com.apple.deviceactivity.monitor-extension | **PASS** |
| 48 | E | MonitorExt NSExtensionPrincipalClass == $(PRODUCT_MODULE_NAME).DeviceActivityMonitorExtension 且源码存在 class DeviceActivityMonitorExtension | **PASS** |
| 49 | E | ShieldExt.info NSExtensionPointIdentifier == com.apple.ManagedSettingsUI.shield-configuration-service | **PASS** |
| 50 | E | ShieldExt NSExtensionPrincipalClass == $(PRODUCT_MODULE_NAME).ShieldConfigurationExtension 且源码存在 class ShieldConfigurationExtension | **PASS** |
| 51 | E | TunnelExt.info NSExtensionPointIdentifier == com.apple.networkextension.packet-tunnel | **PASS** |
| 52 | E | TunnelExt NSExtensionPrincipalClass == $(PRODUCT_MODULE_NAME).PacketTunnelProvider 且源码存在 class PacketTunnelProvider | **PASS** |
| 53 | E | TunnelExt NSExtensionAttributes.NEProviderClasses 键存在 | **PASS** |
| 54 | E | TunnelExt NEProviderClasses[com.apple.networkextension.packet-tunnel] == $(PRODUCT_MODULE_NAME).PacketTunnelProvider | **PASS** |
| 55 | E | GuardIOS Info.plist 有 UILaunchScreen | **PASS** |
| 56 | E | GuardIOS UIRequiresFullScreen 存在 | **PASS** |
| 57 | E | GuardIOS 无 NSExtension 键 | **PASS** |
| 58 | E | MonitorExt 有 CFBundleDisplayName/CFBundleName | **PASS** |
| 59 | E | ShieldExt 有 CFBundleDisplayName/CFBundleName | **PASS** |
| 60 | E | TunnelExt 有 CFBundleDisplayName/CFBundleName | **PASS** |
| 61 | E | Info.plist 由 XcodeGen 生成（无手写冲突文件） | **PASS** |
| 62 | E | entitlements 由 XcodeGen 生成（无手写冲突文件） | **PASS** |
| 63 | F | ios.yml YAML 合法 | **PASS** |
| 64 | F | project.yml schemes 中存在 GuardIOS | **PASS** |
| 65 | F | xcodebuild -project 与 project.yml name 一致 | **PASS** |
| 66 | F | xcodebuild -scheme 存在于 project.yml schemes | **PASS** |
| 67 | F | xcodebuild -destination generic/platform=iOS 且无签名构建 | **PASS** |
| 68 | F | core-tests working-directory GuardCore 存在 | **PASS** |
| 69 | F | core-tests 可运行 swift test（Package.swift 中存在 test target） | **PASS** |
| 70 | G | GuardIOS 内顶层类型名无重复 | **PASS** |
| 71 | G | MonitorExt 内顶层类型名无重复 | **PASS** |
| 72 | G | ShieldExt 内顶层类型名无重复 | **PASS** |
| 73 | G | TunnelExt 内顶层类型名无重复 | **PASS** |
| 74 | G | GuardIOS 内 .swift 文件名不重复（同 target 编译时文件级符号易冲突） | **PASS** |
| 75 | G | MonitorExt 内 .swift 文件名不重复（同 target 编译时文件级符号易冲突） | **PASS** |
| 76 | G | ShieldExt 内 .swift 文件名不重复（同 target 编译时文件级符号易冲突） | **PASS** |
| 77 | G | TunnelExt 内 .swift 文件名不重复（同 target 编译时文件级符号易冲突） | **PASS** |
| 78 | G | ShieldExt 多个类：仅 Info 指定的 principal class 生效；其余类不参与 NSExtension 挂载 | **WARN** |
| 79 | G | ShieldExt 未 import FamilyControls | **PASS** |
| 80 | G | TunnelExt 未 import FamilyControls | **PASS** |
| 81 | G | GuardIOS import FamilyControls ↔ family-controls entitlement 一致 | **PASS** |
| 82 | G | MonitorExt import FamilyControls ↔ family-controls entitlement 一致 | **PASS** |
| 83 | G | GuardIOS Info.plist 含 NSLocalNetworkUsageDescription | **PASS** |
| 84 | G | 主 App 源码未用到 Bonjour/NWBrowser 等本地网络 API | **PASS** |
| 85 | G | MonitorExt principal class 带 $(PRODUCT_MODULE_NAME) 前缀 | **PASS** |
| 86 | G | ShieldExt principal class 带 $(PRODUCT_MODULE_NAME) 前缀 | **PASS** |
| 87 | G | TunnelExt principal class 带 $(PRODUCT_MODULE_NAME) 前缀 | **PASS** |
| 88 | G | GuardIOS.sources 目录内文件后缀均为源码/资源类型 | **PASS** |
| 89 | G | MonitorExt.sources 目录内文件后缀均为源码/资源类型 | **PASS** |
| 90 | G | ShieldExt.sources 目录内文件后缀均为源码/资源类型 | **PASS** |
| 91 | G | TunnelExt.sources 目录内文件后缀均为源码/资源类型 | **PASS** |
| 92 | G | GuardIOS 有 SwiftUI/UIApplicationDelegate 入口 | **PASS** |
| 93 | G | MonitorExt 不应有 @main（扩展入口由 NSExtension 提供） | **PASS** |
| 94 | G | ShieldExt 不应有 @main（扩展入口由 NSExtension 提供） | **PASS** |
| 95 | G | TunnelExt 不应有 @main（扩展入口由 NSExtension 提供） | **PASS** |
| 96 | G | project settings.base 含 SWIFT_VERSION | **PASS** |
| 97 | G | project settings.base 含 IPHONEOS_DEPLOYMENT_TARGET | **PASS** |
| 98 | G | project settings.base 含 TARGETED_DEVICE_FAMILY | **PASS** |
| 99 | G | Package.swift target GuardCore path Sources/GuardCore 存在 | **PASS** |

## FAIL 项

无。

## WARN 项

- (B) MonitorExt.resources 路径存在
  - 未声明 resources（若该 target 不需要资源可忽略）
- (B) ShieldExt.resources 路径存在
  - 未声明 resources（若该 target 不需要资源可忽略）
- (B) TunnelExt.resources 路径存在
  - 未声明 resources（若该 target 不需要资源可忽略）
- (D) GuardIOS NetworkExtension 使用 ↔ entitlement 一致
  - 源码 import NetworkExtension，但 entitlements 无 com.apple.developer.networking.networkextension（如只用 NETunnelProviderManager 类 API 则不需要）
- (G) ShieldExt 多个类：仅 Info 指定的 principal class 生效；其余类不参与 NSExtension 挂载
  - ShieldExt 源码中的类：
  - GuardIOS/Shield/ShieldActionExtension.swift :: class ShieldActionExtension
  - GuardIOS/Shield/ShieldConfigurationExtension.swift :: class ShieldConfigurationExtension
  - Info 指定 principal class: ShieldConfigurationExtension
  - 未挂载的类：
  - - GuardIOS/Shield/ShieldActionExtension.swift :: class ShieldActionExtension
  - 结论：ShieldActionExtension 会作为普通类型编进 target（能编译），但不会被系统当 principal 调用；
  - 其唯一作用被浪费，且若日后误改 Info 为它会导致 ShieldConfiguration 失效。
  - 若要启用 ShieldAction 需新建独立 app-extension target（point: com.apple.ManagedSettings.shield-action-service）；
  - 否则建议在 ShieldExt.sources 中对 ShieldActionExtension.swift 加 excludes，减少无效编译单元。

## 详细证据（逐条）

### 1. [PASS] (A) project.yml YAML 可解析

  - PyYAML SafeLoader 解析成功；顶层键：['name', 'options', 'packages', 'settings', 'targets', 'schemes']

### 2. [PASS] (A) targets 集合 = {GuardIOS, MonitorExt, ShieldExt, TunnelExt}

  - 实际 targets 键：['GuardIOS', 'MonitorExt', 'ShieldExt', 'TunnelExt']

### 3. [PASS] (A) GuardIOS.type == application

  - type: application (期望 application)
  - platform: iOS

### 4. [PASS] (A) MonitorExt.type == app-extension

  - type: app-extension (期望 app-extension)
  - platform: iOS

### 5. [PASS] (A) ShieldExt.type == app-extension

  - type: app-extension (期望 app-extension)
  - platform: iOS

### 6. [PASS] (A) TunnelExt.type == app-extension

  - type: app-extension (期望 app-extension)
  - platform: iOS

### 7. [PASS] (A) project name 存在

  - name: 'GuardIOS'

### 8. [PASS] (B) GuardIOS.sources 路径存在且非空（.swift 清单）

  - sources 路径 GuardIOS/App 存在；.swift 7 个
    - GuardIOS/App/AppGroupStore.swift
    - GuardIOS/App/AppModel.swift
    - GuardIOS/App/ContentView.swift
    - GuardIOS/App/FinderModels.swift
    - GuardIOS/App/GuardIOSApp.swift
    - GuardIOS/App/LedgerStore.swift
    - GuardIOS/App/TunnelControl.swift

### 9. [PASS] (B) MonitorExt.sources 路径存在且非空（.swift 清单）

  - sources 路径 GuardIOS/Monitor 存在；.swift 1 个
    - GuardIOS/Monitor/DeviceActivityMonitorExtension.swift

### 10. [PASS] (B) ShieldExt.sources 路径存在且非空（.swift 清单）

  - sources 路径 GuardIOS/Shield 存在；.swift 2 个
    - GuardIOS/Shield/ShieldActionExtension.swift
    - GuardIOS/Shield/ShieldConfigurationExtension.swift

### 11. [PASS] (B) TunnelExt.sources 路径存在且非空（.swift 清单）

  - sources 路径 GuardIOS/Tunnel 存在；.swift 1 个
    - GuardIOS/Tunnel/TunnelProvider.swift

### 12. [PASS] (B) GuardIOS.resources 路径存在（config/finder_domains.json）

  - resources 路径 config/finder_domains.json 存在

### 13. [WARN] (B) MonitorExt.resources 路径存在

  - 未声明 resources（若该 target 不需要资源可忽略）

### 14. [WARN] (B) ShieldExt.resources 路径存在

  - 未声明 resources（若该 target 不需要资源可忽略）

### 15. [WARN] (B) TunnelExt.resources 路径存在

  - 未声明 resources（若该 target 不需要资源可忽略）

### 16. [PASS] (B) config/finder_domains.json 合法 JSON 且含 channels_domains 等键

  - 合法 JSON；顶层键：['config_version', 'calibrated_at', 'wechat_version', 'channels_domains', 'ambiguous_domains', 'byte_threshold_per_min']
  - channels_domains: ['finder.video.qq.com', 'channels.weixin.qq.com']（非空: True）

### 17. [PASS] (C) packages.GuardCore 本地路径存在且含 Package.swift

  - path: GuardCore
  - 目录存在: True
  - Package.swift 存在: True

### 18. [PASS] (C) SwiftPM library product GuardCore 存在（文本解析 Package.swift）

  - package name: GuardCore
  - products: {'GuardCore': ['GuardCore']}

### 19. [PASS] (C) GuardIOS 依赖 package GuardCore / product GuardCore

  - dependencies: [{'target': 'MonitorExt', 'embed': True}, {'target': 'ShieldExt', 'embed': True}, {'target': 'TunnelExt', 'embed': True}, {'package': 'GuardCore', 'product': 'GuardCore'}]

### 20. [PASS] (C) MonitorExt 依赖 package GuardCore / product GuardCore

  - dependencies: [{'package': 'GuardCore', 'product': 'GuardCore'}]

### 21. [PASS] (C) ShieldExt 依赖 package GuardCore / product GuardCore

  - dependencies: [{'package': 'GuardCore', 'product': 'GuardCore'}]

### 22. [PASS] (C) TunnelExt 依赖 package GuardCore / product GuardCore

  - dependencies: [{'package': 'GuardCore', 'product': 'GuardCore'}]

### 23. [PASS] (C) GuardIOS 依赖 MonitorExt / ShieldExt / TunnelExt

  - GuardIOS 的 target 依赖: [{'target': 'MonitorExt', 'embed': True}, {'target': 'ShieldExt', 'embed': True}, {'target': 'TunnelExt', 'embed': True}]

### 24. [PASS] (C) GuardIOS 源码 import GuardCore ↔ package 依赖一致

  - import GuardCore 的文件: ['GuardIOS/App/AppModel.swift', 'GuardIOS/App/ContentView.swift']；已声明: True

### 25. [PASS] (C) MonitorExt 源码 import GuardCore ↔ package 依赖一致

  - import GuardCore 的文件: ['GuardIOS/Monitor/DeviceActivityMonitorExtension.swift']；已声明: True

### 26. [PASS] (C) ShieldExt 源码 import GuardCore ↔ package 依赖一致

  - import GuardCore 的文件: 无；已声明: True

### 27. [PASS] (C) TunnelExt 源码 import GuardCore ↔ package 依赖一致

  - import GuardCore 的文件: ['GuardIOS/Tunnel/TunnelProvider.swift']；已声明: True

### 28. [PASS] (D) 每个 target 显式声明 PRODUCT_BUNDLE_IDENTIFIER

  - GuardIOS: com.sjcj.guard.GuardIOS
  - MonitorExt: com.sjcj.guard.GuardIOS.MonitorExt
  - ShieldExt: com.sjcj.guard.GuardIOS.ShieldExt
  - TunnelExt: com.sjcj.guard.GuardIOS.TunnelExt

### 29. [PASS] (D) PRODUCT_BUNDLE_IDENTIFIER 两两唯一

  - bundle ids: {'GuardIOS': 'com.sjcj.guard.GuardIOS', 'MonitorExt': 'com.sjcj.guard.GuardIOS.MonitorExt', 'ShieldExt': 'com.sjcj.guard.GuardIOS.ShieldExt', 'TunnelExt': 'com.sjcj.guard.GuardIOS.TunnelExt'}

### 30. [PASS] (D) MonitorExt bundle id 前缀 == com.sjcj.guard.GuardIOS.*

  - com.sjcj.guard.GuardIOS.MonitorExt

### 31. [PASS] (D) ShieldExt bundle id 前缀 == com.sjcj.guard.GuardIOS.*

  - com.sjcj.guard.GuardIOS.ShieldExt

### 32. [PASS] (D) TunnelExt bundle id 前缀 == com.sjcj.guard.GuardIOS.*

  - com.sjcj.guard.GuardIOS.TunnelExt

### 33. [PASS] (D) GuardIOS INFOPLIST_FILE/CODE_SIGN_ENTITLEMENTS 与 info/entitlements.path 一致（生成物路径自洽）

  - INFOPLIST_FILE=GuardIOS/App/Info.plist（由 XcodeGen 生成，仓库中无此文件属正常）
  - CODE_SIGN_ENTITLEMENTS=GuardIOS/App/GuardIOS.entitlements（由 XcodeGen 生成，仓库中无此文件属正常）
  - info.path=GuardIOS/App/Info.plist；entitlements.path=GuardIOS/App/GuardIOS.entitlements（由 XcodeGen 生成）

### 34. [PASS] (D) MonitorExt INFOPLIST_FILE/CODE_SIGN_ENTITLEMENTS 与 info/entitlements.path 一致（生成物路径自洽）

  - INFOPLIST_FILE=GuardIOS/Monitor/Info.plist（由 XcodeGen 生成，仓库中无此文件属正常）
  - CODE_SIGN_ENTITLEMENTS=GuardIOS/Monitor/MonitorExt.entitlements（由 XcodeGen 生成，仓库中无此文件属正常）
  - info.path=GuardIOS/Monitor/Info.plist；entitlements.path=GuardIOS/Monitor/MonitorExt.entitlements（由 XcodeGen 生成）

### 35. [PASS] (D) ShieldExt INFOPLIST_FILE/CODE_SIGN_ENTITLEMENTS 与 info/entitlements.path 一致（生成物路径自洽）

  - INFOPLIST_FILE=GuardIOS/Shield/Info.plist（由 XcodeGen 生成，仓库中无此文件属正常）
  - CODE_SIGN_ENTITLEMENTS=GuardIOS/Shield/ShieldExt.entitlements（由 XcodeGen 生成，仓库中无此文件属正常）
  - info.path=GuardIOS/Shield/Info.plist；entitlements.path=GuardIOS/Shield/ShieldExt.entitlements（由 XcodeGen 生成）

### 36. [PASS] (D) TunnelExt INFOPLIST_FILE/CODE_SIGN_ENTITLEMENTS 与 info/entitlements.path 一致（生成物路径自洽）

  - INFOPLIST_FILE=GuardIOS/Tunnel/Info.plist（由 XcodeGen 生成，仓库中无此文件属正常）
  - CODE_SIGN_ENTITLEMENTS=GuardIOS/Tunnel/TunnelExt.entitlements（由 XcodeGen 生成，仓库中无此文件属正常）
  - info.path=GuardIOS/Tunnel/Info.plist；entitlements.path=GuardIOS/Tunnel/TunnelExt.entitlements（由 XcodeGen 生成）

### 37. [PASS] (D) TunnelControl.providerBundleIdentifier 字面量 == TunnelExt bundle id

  - TunnelControl.swift 字面量: 'com.sjcj.guard.GuardIOS.TunnelExt'
  - TunnelExt bundle id: 'com.sjcj.guard.GuardIOS.TunnelExt'
  - providerBundleIdentifier 其他出现位置:
  - L28: static let providerBundleIdentifier = "com.sjcj.guard.GuardIOS.TunnelExt"
  - L54: if let existing = managers.first(where: { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == TunnelControl.providerBundleIdentifier }) {
  - L82: proto.providerBundleIdentifier = TunnelControl.providerBundleIdentifier

### 38. [PASS] (D) App Group 字符串 group.com.sjcj.guard 在 entitlements / FinderModels / Monitor / Tunnel 一致

  - project.yml entitlements (GuardIOS/MonitorExt/ShieldExt/TunnelExt): ['group.com.sjcj.guard', 'group.com.sjcj.guard', 'group.com.sjcj.guard', 'group.com.sjcj.guard']
  - FinderModels/SharedKeys.appGroup: ['group.com.sjcj.guard']
  - Monitor Keys appGroup: ['group.com.sjcj.guard']
  - Tunnel AppGroupKeys appGroup: ['group.com.sjcj.guard']

### 39. [PASS] (D) GuardIOS entitlements 属性

  - entitlements: {'com.apple.developer.family-controls': True, 'com.apple.security.application-groups': ['group.com.sjcj.guard']}

### 40. [PASS] (D) MonitorExt entitlements 属性

  - entitlements: {'com.apple.developer.family-controls': True, 'com.apple.security.application-groups': ['group.com.sjcj.guard']}

### 41. [PASS] (D) TunnelExt entitlements 属性

  - entitlements: {'com.apple.developer.networking.networkextension': ['packet-tunnel-provider'], 'com.apple.security.application-groups': ['group.com.sjcj.guard']}

### 42. [PASS] (D) ShieldExt entitlements 属性

  - entitlements: {'com.apple.security.application-groups': ['group.com.sjcj.guard']}

### 43. [WARN] (D) GuardIOS NetworkExtension 使用 ↔ entitlement 一致

  - 源码 import NetworkExtension，但 entitlements 无 com.apple.developer.networking.networkextension（如只用 NETunnelProviderManager 类 API 则不需要）

### 44. [PASS] (D) MonitorExt NetworkExtension 使用 ↔ entitlement 一致

  - import NetworkExtension: False；有网络扩展 entitlement: False

### 45. [PASS] (D) ShieldExt NetworkExtension 使用 ↔ entitlement 一致

  - import NetworkExtension: False；有网络扩展 entitlement: False

### 46. [PASS] (D) TunnelExt NetworkExtension 使用 ↔ entitlement 一致

  - import NetworkExtension: True；有网络扩展 entitlement: True

### 47. [PASS] (E) MonitorExt.info NSExtensionPointIdentifier == com.apple.deviceactivity.monitor-extension

  - 实际: 'com.apple.deviceactivity.monitor-extension'

### 48. [PASS] (E) MonitorExt NSExtensionPrincipalClass == $(PRODUCT_MODULE_NAME).DeviceActivityMonitorExtension 且源码存在 class DeviceActivityMonitorExtension

  - 实际 NSExtensionPrincipalClass: '$(PRODUCT_MODULE_NAME).DeviceActivityMonitorExtension'
  - GuardIOS/Monitor/DeviceActivityMonitorExtension.swift:L24: final class DeviceActivityMonitorExtension: DeviceActivityMonitor {

### 49. [PASS] (E) ShieldExt.info NSExtensionPointIdentifier == com.apple.ManagedSettingsUI.shield-configuration-service

  - 实际: 'com.apple.ManagedSettingsUI.shield-configuration-service'

### 50. [PASS] (E) ShieldExt NSExtensionPrincipalClass == $(PRODUCT_MODULE_NAME).ShieldConfigurationExtension 且源码存在 class ShieldConfigurationExtension

  - 实际 NSExtensionPrincipalClass: '$(PRODUCT_MODULE_NAME).ShieldConfigurationExtension'
  - GuardIOS/Shield/ShieldConfigurationExtension.swift:L15: final class ShieldConfigurationExtension: ShieldConfigurationDataSource {

### 51. [PASS] (E) TunnelExt.info NSExtensionPointIdentifier == com.apple.networkextension.packet-tunnel

  - 实际: 'com.apple.networkextension.packet-tunnel'

### 52. [PASS] (E) TunnelExt NSExtensionPrincipalClass == $(PRODUCT_MODULE_NAME).PacketTunnelProvider 且源码存在 class PacketTunnelProvider

  - 实际 NSExtensionPrincipalClass: '$(PRODUCT_MODULE_NAME).PacketTunnelProvider'
  - GuardIOS/Tunnel/TunnelProvider.swift:L322: final class PacketTunnelProvider: NEPacketTunnelProvider {

### 53. [PASS] (E) TunnelExt NSExtensionAttributes.NEProviderClasses 键存在

  - NEProviderClasses: {'com.apple.networkextension.packet-tunnel': '$(PRODUCT_MODULE_NAME).PacketTunnelProvider'}

### 54. [PASS] (E) TunnelExt NEProviderClasses[com.apple.networkextension.packet-tunnel] == $(PRODUCT_MODULE_NAME).PacketTunnelProvider

  - 实际: '$(PRODUCT_MODULE_NAME).PacketTunnelProvider'

### 55. [PASS] (E) GuardIOS Info.plist 有 UILaunchScreen

  - UILaunchScreen: {}

### 56. [PASS] (E) GuardIOS UIRequiresFullScreen 存在

  - True

### 57. [PASS] (E) GuardIOS 无 NSExtension 键

  - NSExtension in info: False

### 58. [PASS] (E) MonitorExt 有 CFBundleDisplayName/CFBundleName

  - '使用管控监控' / '$(PRODUCT_NAME)'

### 59. [PASS] (E) ShieldExt 有 CFBundleDisplayName/CFBundleName

  - '使用管控提示' / '$(PRODUCT_NAME)'

### 60. [PASS] (E) TunnelExt 有 CFBundleDisplayName/CFBundleName

  - '使用管控隧道' / '$(PRODUCT_NAME)'

### 61. [PASS] (E) Info.plist 由 XcodeGen 生成（无手写冲突文件）

  - 未找到 GuardIOS/**/Info.plist；全部来自 info.properties

### 62. [PASS] (E) entitlements 由 XcodeGen 生成（无手写冲突文件）

  - 未找到 GuardIOS/**/*.entitlements

### 63. [PASS] (F) ios.yml YAML 合法

  - jobs: ['build', 'core-tests']

### 64. [PASS] (F) project.yml schemes 中存在 GuardIOS

  - schemes: ['GuardIOS', 'MonitorExt', 'ShieldExt', 'TunnelExt']

### 65. [PASS] (F) xcodebuild -project 与 project.yml name 一致

  - CI -project: 'GuardIOS.xcodeproj'；期望 GuardIOS.xcodeproj

### 66. [PASS] (F) xcodebuild -scheme 存在于 project.yml schemes

  - CI -scheme: 'GuardIOS'；schemes: ['GuardIOS', 'MonitorExt', 'ShieldExt', 'TunnelExt']

### 67. [PASS] (F) xcodebuild -destination generic/platform=iOS 且无签名构建

  - -destination generic/platform=iOS: True；CODE_SIGNING_ALLOWED=NO: True

### 68. [PASS] (F) core-tests working-directory GuardCore 存在

  - working-directory: 'GuardCore'
  - GuardCore/ 目录存在: True

### 69. [PASS] (F) core-tests 可运行 swift test（Package.swift 中存在 test target）

  - CI 含 swift test: True
  - Package.swift testTarget: ['GuardCoreTests']
  - Tests/GuardCoreTests/ 存在: True；测试 .swift 8 个

### 70. [PASS] (G) GuardIOS 内顶层类型名无重复

  - 顶层类型 21 个，未发现重名

### 71. [PASS] (G) MonitorExt 内顶层类型名无重复

  - 顶层类型 2 个，未发现重名

### 72. [PASS] (G) ShieldExt 内顶层类型名无重复

  - 顶层类型 2 个，未发现重名

### 73. [PASS] (G) TunnelExt 内顶层类型名无重复

  - 顶层类型 9 个，未发现重名

### 74. [PASS] (G) GuardIOS 内 .swift 文件名不重复（同 target 编译时文件级符号易冲突）

  - 文件名均唯一

### 75. [PASS] (G) MonitorExt 内 .swift 文件名不重复（同 target 编译时文件级符号易冲突）

  - 文件名均唯一

### 76. [PASS] (G) ShieldExt 内 .swift 文件名不重复（同 target 编译时文件级符号易冲突）

  - 文件名均唯一

### 77. [PASS] (G) TunnelExt 内 .swift 文件名不重复（同 target 编译时文件级符号易冲突）

  - 文件名均唯一

### 78. [WARN] (G) ShieldExt 多个类：仅 Info 指定的 principal class 生效；其余类不参与 NSExtension 挂载

  - ShieldExt 源码中的类：
  - GuardIOS/Shield/ShieldActionExtension.swift :: class ShieldActionExtension
  - GuardIOS/Shield/ShieldConfigurationExtension.swift :: class ShieldConfigurationExtension
  - Info 指定 principal class: ShieldConfigurationExtension
  - 未挂载的类：
    - GuardIOS/Shield/ShieldActionExtension.swift :: class ShieldActionExtension
  - 结论：ShieldActionExtension 会作为普通类型编进 target（能编译），但不会被系统当 principal 调用；
  - 其唯一作用被浪费，且若日后误改 Info 为它会导致 ShieldConfiguration 失效。
  - 若要启用 ShieldAction 需新建独立 app-extension target（point: com.apple.ManagedSettings.shield-action-service）；
  - 否则建议在 ShieldExt.sources 中对 ShieldActionExtension.swift 加 excludes，减少无效编译单元。

### 79. [PASS] (G) ShieldExt 未 import FamilyControls

  - 无文件 import FamilyControls

### 80. [PASS] (G) TunnelExt 未 import FamilyControls

  - 无文件 import FamilyControls

### 81. [PASS] (G) GuardIOS import FamilyControls ↔ family-controls entitlement 一致

  - import FamilyControls: ['GuardIOS/App/AppModel.swift', 'GuardIOS/App/ContentView.swift']；entitlement family-controls: True

### 82. [PASS] (G) MonitorExt import FamilyControls ↔ family-controls entitlement 一致

  - import FamilyControls: ['GuardIOS/Monitor/DeviceActivityMonitorExtension.swift']；entitlement family-controls: True

### 83. [PASS] (G) GuardIOS Info.plist 含 NSLocalNetworkUsageDescription

  - 值: '用于局域网调试与配置同步（可选）。'

### 84. [PASS] (G) 主 App 源码未用到 Bonjour/NWBrowser 等本地网络 API

  - NSLocalNetworkUsageDescription 未被实际需要（现有值是可选说明）

### 85. [PASS] (G) MonitorExt principal class 带 $(PRODUCT_MODULE_NAME) 前缀

  - $(PRODUCT_MODULE_NAME).DeviceActivityMonitorExtension

### 86. [PASS] (G) ShieldExt principal class 带 $(PRODUCT_MODULE_NAME) 前缀

  - $(PRODUCT_MODULE_NAME).ShieldConfigurationExtension

### 87. [PASS] (G) TunnelExt principal class 带 $(PRODUCT_MODULE_NAME) 前缀

  - $(PRODUCT_MODULE_NAME).PacketTunnelProvider

### 88. [PASS] (G) GuardIOS.sources 目录内文件后缀均为源码/资源类型


### 89. [PASS] (G) MonitorExt.sources 目录内文件后缀均为源码/资源类型


### 90. [PASS] (G) ShieldExt.sources 目录内文件后缀均为源码/资源类型


### 91. [PASS] (G) TunnelExt.sources 目录内文件后缀均为源码/资源类型


### 92. [PASS] (G) GuardIOS 有 SwiftUI/UIApplicationDelegate 入口

  - @main: True
  - SwiftUI/AppDelegate: True
  - GuardIOS/App/GuardIOSApp.swift imports ['SwiftUI', 'UIKit', 'UserNotifications']

### 93. [PASS] (G) MonitorExt 不应有 @main（扩展入口由 NSExtension 提供）

  - 无 @main

### 94. [PASS] (G) ShieldExt 不应有 @main（扩展入口由 NSExtension 提供）

  - 无 @main

### 95. [PASS] (G) TunnelExt 不应有 @main（扩展入口由 NSExtension 提供）

  - 无 @main

### 96. [PASS] (G) project settings.base 含 SWIFT_VERSION

  - 5.9

### 97. [PASS] (G) project settings.base 含 IPHONEOS_DEPLOYMENT_TARGET

  - 16.0

### 98. [PASS] (G) project settings.base 含 TARGETED_DEVICE_FAMILY

  - 1

### 99. [PASS] (G) Package.swift target GuardCore path Sources/GuardCore 存在

  - GuardCore/Sources/GuardCore 存在: True

## 附录 A：每个 target 的 .swift 清单

### GuardIOS
- 路径：GuardIOS/App
  - GuardIOS/App/AppGroupStore.swift（112 行）
  - GuardIOS/App/AppModel.swift（654 行）
  - GuardIOS/App/ContentView.swift（574 行）
  - GuardIOS/App/FinderModels.swift（63 行）
  - GuardIOS/App/GuardIOSApp.swift（48 行）
  - GuardIOS/App/LedgerStore.swift（276 行）
  - GuardIOS/App/TunnelControl.swift（165 行）

### MonitorExt
- 路径：GuardIOS/Monitor
  - GuardIOS/Monitor/DeviceActivityMonitorExtension.swift（384 行）

### ShieldExt
- 路径：GuardIOS/Shield
  - GuardIOS/Shield/ShieldActionExtension.swift（36 行）
  - GuardIOS/Shield/ShieldConfigurationExtension.swift（55 行）

### TunnelExt
- 路径：GuardIOS/Tunnel
  - GuardIOS/Tunnel/TunnelProvider.swift（1149 行）

## 附录 B：Info.plist / entitlements 生成属性快照（来自 project.yml）

### GuardIOS（application）

Info.plist properties（XcodeGen 生成 GuardIOS/App/Info.plist）：
```json
{
  "CFBundleDisplayName": "使用管控",
  "CFBundleName": "$(PRODUCT_NAME)",
  "CFBundleShortVersionString": "$(MARKETING_VERSION)",
  "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
  "CFBundleDevelopmentRegion": "$(DEVELOPMENT_LANGUAGE)",
  "UILaunchScreen": {},
  "UIRequiresFullScreen": true,
  "UISupportedInterfaceOrientations": [
    "UIInterfaceOrientationPortrait"
  ],
  "UIApplicationSupportsIndirectInputEvents": true,
  "ITSAppUsesNonExemptEncryption": false,
  "NSLocalNetworkUsageDescription": "用于局域网调试与配置同步（可选）。"
}
```

entitlements properties（XcodeGen 生成 GuardIOS/App/GuardIOS.entitlements）：
```json
{
  "com.apple.developer.family-controls": true,
  "com.apple.security.application-groups": [
    "group.com.sjcj.guard"
  ]
}
```

### MonitorExt（app-extension）

Info.plist properties（XcodeGen 生成 GuardIOS/Monitor/Info.plist）：
```json
{
  "CFBundleDisplayName": "使用管控监控",
  "CFBundleName": "$(PRODUCT_NAME)",
  "CFBundleShortVersionString": "$(MARKETING_VERSION)",
  "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
  "NSExtension": {
    "NSExtensionPointIdentifier": "com.apple.deviceactivity.monitor-extension",
    "NSExtensionPrincipalClass": "$(PRODUCT_MODULE_NAME).DeviceActivityMonitorExtension"
  }
}
```

entitlements properties（XcodeGen 生成 GuardIOS/Monitor/MonitorExt.entitlements）：
```json
{
  "com.apple.developer.family-controls": true,
  "com.apple.security.application-groups": [
    "group.com.sjcj.guard"
  ]
}
```

### ShieldExt（app-extension）

Info.plist properties（XcodeGen 生成 GuardIOS/Shield/Info.plist）：
```json
{
  "CFBundleDisplayName": "使用管控提示",
  "CFBundleName": "$(PRODUCT_NAME)",
  "CFBundleShortVersionString": "$(MARKETING_VERSION)",
  "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
  "NSExtension": {
    "NSExtensionPointIdentifier": "com.apple.ManagedSettingsUI.shield-configuration-service",
    "NSExtensionPrincipalClass": "$(PRODUCT_MODULE_NAME).ShieldConfigurationExtension"
  }
}
```

entitlements properties（XcodeGen 生成 GuardIOS/Shield/ShieldExt.entitlements）：
```json
{
  "com.apple.security.application-groups": [
    "group.com.sjcj.guard"
  ]
}
```

### TunnelExt（app-extension）

Info.plist properties（XcodeGen 生成 GuardIOS/Tunnel/Info.plist）：
```json
{
  "CFBundleDisplayName": "使用管控隧道",
  "CFBundleName": "$(PRODUCT_NAME)",
  "CFBundleShortVersionString": "$(MARKETING_VERSION)",
  "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
  "NSExtension": {
    "NSExtensionPointIdentifier": "com.apple.networkextension.packet-tunnel",
    "NSExtensionPrincipalClass": "$(PRODUCT_MODULE_NAME).PacketTunnelProvider",
    "NSExtensionAttributes": {
      "NEProviderClasses": {
        "com.apple.networkextension.packet-tunnel": "$(PRODUCT_MODULE_NAME).PacketTunnelProvider"
      }
    }
  }
}
```

entitlements properties（XcodeGen 生成 GuardIOS/Tunnel/TunnelExt.entitlements）：
```json
{
  "com.apple.developer.networking.networkextension": [
    "packet-tunnel-provider"
  ],
  "com.apple.security.application-groups": [
    "group.com.sjcj.guard"
  ]
}
```

