# Mac / CI 上生成工程（参考）

- 依赖：Xcode 16.4、XcodeGen（`brew install xcodegen`，>= 2.38.0）。
- 生成：在 `GuardIOS/` 目录执行 `xcodegen generate`（读取 `project.yml`，输出 `GuardIOS.xcodeproj`；该文件不入库）。
- 本地运行：打开生成的工程，在 4 个 target 的 Signing & Capabilities 里选择你的 Team（`DEVELOPMENT_TEAM` 目前为空），
  App Group `group.com.sjcj.guard` 需在开发者后台创建并勾选到主 App + MonitorExt + ShieldExt + TunnelExt；
  TunnelExt 需要 Network Extensions entitlement（packet-tunnel-provider）；主 App / MonitorExt 需要 Family Controls capability。
- CI：`.github/workflows/ios.yml` 中 `build` job 做无签名编译（CODE_SIGNING_ALLOWED=NO），`core-tests` job 在 `GuardCore/` 执行 `swift test`。
- entitlements 文件（*.entitlements）和 4 个 Info.plist 由 `xcodegen generate` 根据 `project.yml` 的 `entitlements:` / `info:` 块自动写出，不需要手写。
