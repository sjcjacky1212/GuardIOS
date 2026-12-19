# GuardIOS Windows 侧验证报告（自动化作业产物，2026-12-16）

> 本报告由 lead 汇总：W2 单测在 Windows 实跑通过；W3 通过 `swiftc -parse` + 手写 iOS 框架桩的 `swiftc -typecheck` 验证；W1 工具在 Windows 上用合成 pcap / mitmproxy / tshark 实测跑通。**iOS 工程尚未在 Xcode 编译、CI 尚未运行**——最终编译验收以 GitHub Actions 或 Mac 上 xcodegen + xcodebuild 为准。

## 1. 环境（本机实际安装）

- Windows 11 Pro 26300；Intel i9-12900K / 24 线程 / 64 GB
- Swift 6.4.3 toolchain（`C:\Users\sjc\AppData\Local\Programs\Swift`；官方安装器从 download.swift.org 下载）
- Visual Studio 2022 Build Tools 17.14（VCTools + Windows 11 SDK 22621）——Swift 在 Windows 编译需要 MSVC/SDK
- `GuardIOS/tools/swift.cmd`：加载 VsDevCmd 与 Swift 环境后执行 `swift` 子命令
- tshark 4.6.10（Wireshark）、mitmproxy 12.3.1（python 包安装到 `tools\mitmproxy_py`，`tools\mitmproxy_py\bin\mitmdump.exe`）
- GuardCore 的 `.build/` 为 Windows 产物，已删除（交接时重新在 Mac `swift test`）

## 2. W2 GuardCore 单测（实跑）

命令：`cmd /c "C:\Users\sjc\DSH20261213\GuardIOS\tools\swift.cmd swift test"`（工作目录 `GuardIOS\GuardCore`）

结果：`Executed 54 tests, with 0 failures (0 unexpected)`。覆盖：

- QuotaEngineTests（6）：80%/100% 状态机、limit=0 不限、秒粒度与 Android 一致、账本升级/日重置、DayKey 时区与 DST；
- ActiveMinuteBucketTests（9）：满桶计数、半桶不计、聊天型小流量 0 分钟、视频型 10 分钟、息屏不桥接、乱序累加、非正长度、reset、负时间戳；
- SNIParserTests（7）：合成 ClientHello、大小写/尾点规范化、padding+ECH、非 TLS/ServerHello/截断、夹具 hello_finder/hello_wechat；
- DNSParserTests（7）：查询解析、压缩指针 A 记录、夹具 answer.bin、NXDOMAIN 构造（保留 RD、RCODE=3、QD=1）、拒绝应答当作查询、buildAnswer、损坏报文；
- DomainMatcherTests（6）：精确/后缀/通配、ambiguous 默认不计、默认配置不误伤聊天域名、IPDomainMap TTL 过期与重映射；
- ConfigStoreTests（6）：规格示例解码、缺省回退、bundle JSON、热更新版本拒绝/回滚、非法配置拒绝、持久化重启；
- PushPayloadTests（6）：Bark/ntfy/企业微信请求体、路径段转义、只发已配置通道、日报文案。

## 3. W3 iOS 盲写静态验证

### 3.1 语法（swiftc -parse，Windows 实跑）

对 `GuardCore/Sources`、`GuardIOS/App|Monitor|Shield|Tunnel` 共 19 个 Swift 文件执行 `swiftc -parse`：全部通过（0 错误）。

### 3.2 桩类型检查（swiftc -typecheck，Windows 实跑）

在 `tools\tmp\typecheck` 用手写桩模块（SwiftUI/UIKit/FamilyControls/DeviceActivity/ManagedSettings/ManagedSettingsUI/NetworkExtension/Network/Darwin/UserNotifications/CoreFoundation/Combine/FoundationNetworking）+ 真实编译的 GuardCore.swiftmodule 对每个 target 做类型检查，结果：

| Target | 结果 |
|---|---|
| AppGroupStore / FinderModels / LedgerStore / TunnelControl | rc=0，0 诊断 |
| AppModel / ContentView / GuardIOSApp | rc=0，仅 `var r`→`let` 警告（+ SwiftUI 桩限制项） |
| Monitor | rc=0，0 诊断 |
| ShieldConfiguration / ShieldAction | rc=0，0 诊断 |
| TunnelProvider | rc=0，9 警告 0 错误（`Sendable` 捕获警告在 Swift 5 模式可接受） |

评审中修复的真实问题：TunnelProvider 曾是重复 class/调用 `self.tunnelLog` 与 `Data`/`[UInt8]` 类型不匹配 → 已修；Monitor 80% 预警误上锁、quota=0 语义、Tunnel 同步阻塞 netQueue、allOK 数据竞争、TunnelControl 加锁 → 已修；`project.yml` 改为本地 SwiftPM 包 `GuardCore` 依赖（解决 `import GuardCore` no such module）。

**桩无法覆盖、需 Mac/CI 首轮重点核对**：SwiftUI 真实签名（`$model.pushConfig.*` 绑定、Section/ForEach/onChange/`@main`）；DeviceActivity 的 `DeviceActivityEvent` 初始化器与 `startMonitoring(_:during:events:)`；ShieldConfiguration 初始化器参数顺序；NetworkExtension 方法签名；Darwin POSIX 类型（`sockaddr_in`/`pollfd`/`timeval`/`withMemoryRebound`）；`import CoreFoundation` 是否需显式（Windows 桩已加，源文件未加，Apple 平台通常经 Foundation 传递可见）。

## 4. W1 工具实测（Windows 实跑）

- `python make_demo_samples.py --out demo_out` + `python diff_domains.py --a demo_out\A --b demo_out\B --c demo_out\C --out ...`：B−A−C 正确筛出 4 个视频号候选域名；
- `sni_tshark.ps1 -PcapFile test_sni.pcap`：用合成 ClientHello pcap 跑通，输出 `domains.json`（finder.video.qq.com，168 字节）、`domains.txt`、`sni.jsonl`（1 条）；
- `mitmdump -p 18082 -s mitm_sniffer.py`（`MITM_W1_OUT` 指定 JSONL）+ `curl -x`：捕获 `connect`/`sni`/`request` 三类事件（www.baidu.com）；
- 修复：PowerShell 5.1 需 UTF-8 BOM 且分隔符用真实 TAB；mitmproxy 12 起 `-l` 为流文件，addon 写 JSONL 需 `MITM_W1_OUT`（文档已同步）。

## 4.5 第二轮深度评审（iOS 16 SwiftUI 真实 API 面 + XcodeGen 规格）与修复

- ios-ui-review（只读评审）发现的必须修复项已处理：
  - `DeviceActivityEvent` 改用全参初始化器 `(applications:categories:webDomains:threshold:)`（iOS 15+ 确定可用，避免单参重载在某些 SDK 上不存在）；
  - 授权撤销后 `registerMonitoring` 现在先 `stopMonitoring()` 再返回，避免旧日程继续锁 App；
  - `TunnelControl.connect` 把 `rule_mode` 写入 App Group 提前到 saveToPreferences 之前；切换模式时断开后等待 `disconnected` 再重连；
  - 主 App 增加 Darwin 跨进程通知监听（CFNotificationCenterAddObserver），Monitor/Tunnel 写的 ledger/events 在主 App 前台时实时刷新；LedgerStore/AppModel 显式 `import CoreFoundation`；
  - 通知授权回调检查授权结果（打印未授予）。
- 评审建议中未采纳/留待以后：Stepper 允许负数显示「不限」的文案（功能正确）、SettingsTab onClick 保存 pushConfig 会改 lastPushResult（小瑕疵）。
- xcodegen-check（tools/check_project.py）：project.yml/target/sources/packages/entitlements/Info/CI 交叉校验 94 项 PASS 0 FAIL 5 WARN（WARN 均非阻塞：扩展未声明 resources、主 App 无 networkextension entitlement、ShieldAction 文件未挂 Info、project.yml 注释等），报告见 docs/PROJECT_CHECK.md；已顺手修复 ios.yml 残留空 `env:` 与 project.yml 旧注释。
- 注意：XcodeGen 官方 ProjectSpec（master）中「Local Package」使用 `path:` 字段（本工程当前写法），旧文档写作 `local:` 的说法不适用于当前版本；如 CI 报 package 解析错误再换写法。

## 4.6 隧道报文编解码提取到 GuardCore（2026-12-16 下午）

Tunnel 扩展里风险最高的手写代码（IPv4/UDP 头构造、反码校验和、伪首部、包解析）已提取为 `GuardCore/Sources/GuardCore/PacketBuilder.swift`（`PacketTools` / `PacketParser` / `ParsedPacket`），Tunnel 只保留 socket/隧道 I/O 与 `nextPacketID()`（`buildUDP` 改为显式 `id:` 参数）。新增 `PacketBuilderTests` 7 个测试：
- 校验和测试向量（IPv4 头 f924、UDP 伪首部+段 7e67、奇数长度 feff）由**独立的 Python 实现**交叉验证；
- `buildUDP → parse` 往返（端口/地址/协议/payload/DF/TTL/total length/id）；
- 校验和字段验证（伪首部+段含校验和字段的反码和为 0）；
- 拒绝 IPv6、分片（MF）、截断 UDP、过短包；TCP 头解析。

测试总数 47 → **54，0 失败**。Tunnel/Monitor/Shield 桩类型检查在重建 GuardCore.swiftmodule 后仍全部 rc=0。

## 5. 未完成 / 需人为完成

- G0 AdGuard 零代码预验证、W1 真机三段抓包（需 iPhone 人手操作，见 `docs/W1_CALIBRATION.md`）；
- 在 GitHub 建仓并推送运行 CI（`.github/workflows/ios.yml`；本机 Git 安装器在无交互会话中卡住，未装成功；HANDOFF 已给出 Mac 侧 `git init` 命令）；
- Mac 上 `xcodegen generate` + 真机签名与 `HANDOFF.md` §真机联调清单 10 项；
- 主 App 未实现 `finder_domains_remote_url` 设置界面（Tunnel 已支持该 key 每小时热更新）；
- W1 抓包后替换 `GuardCore/Tests/GuardCoreTests/Fixtures` 合成样本为真实样本并加断言。
