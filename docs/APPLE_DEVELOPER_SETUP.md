# Apple Developer 后台配置清单（Mac 侧真机签名前必做）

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