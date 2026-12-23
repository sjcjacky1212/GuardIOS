// TunnelProvider.swift
// GuardApp-iOS — NEPacketTunnelProvider 扩展（NetworkExtension，iOS 16+，盲写）
//
// 设计：DNS-only 半透明隧道（不接管普通流量、不做用户态 TCP 转发）。
//   • 隧道接口地址 ipv4Settings.addresses = ["10.8.0.1"]（/32）；虚拟 DNS 地址与接口地址分开
//     （10.8.0.2）：includedRoutes = [10.8.0.2/32]。地址分开是为了避免系统把「发往接口自身地址」的包
//     当作本地交付而不进入 packetFlow（那样 readPackets 收不到任何 DNS 查询）。
//     其余流量的默认路由不受影响 → 系统照常走 Wi-Fi/蜂窝物理网络，聊天/支付/其他 App 正常。
//   • dnsSettings = NEDNSSettings(servers: ["10.8.0.2"])，matchDomains = [""]：系统把所有 DNS
//     查询（UDP 53）送到隧道内的 10.8.0.2；readPackets 只处理这类 IPv4/UDP 包，其它包一律忽略。
//   • 每个 DNS 查询：
//       - DNSParser.parse 取问题域名（questions[0].name / questionName）；
//       - 命中 DomainMatcher（App Group "finder_domains_json" → GuardConfig → DomainMatcher）：
//           记一次视频号访问事件（ActiveMinuteBucket(bytesPerBucket: 1).feed(ts: now, len: 1) →
//           任一 60 秒桶内有命中即记 1 活跃分钟）；若 rule_mode == "block" 且额度 > 0 且今日活跃分钟 ≥ 
//           quota_finder_minutes → 直接回 DNSParser.buildNXDomain（DNS 层封禁）；否则照常转发上游；
//       - 未命中：BSD UDP socket 转发上游（223.5.5.5 / 119.29.29.29，poll 1.5s 超时）；成功响应的 A 记录
//         ingest 进 IPDomainMap（按 TTL 过期）；同时检查应答 CNAME 链是否命中视频号域名（CDN 别名场景），
//         命中同样计数并遵守封禁条件；
//       - 回包：构造 IPv4/UDP 写回 packetFlow（AF_INET=2）；IPv6 查询忽略丢弃（DNS-only 隧道不含 IPv6 地址，
//         系统通常只发 IPv4 DNS；若设备 IPv6-only 网络下 DNS 失败，请把系统 DNS 或模式再评估）。
//   • provider 自己发的流量（DNS 上游 UDP socket、URLSession 推送）由 NECP 强制越过隧道走物理网卡，
//     不会回环进本隧道（见 docs/API_NOTES.md §5 路由自环结论）。
//
// 定时任务（DispatchSourceTimer 在 timerQueue 上每秒触发一次 tick，内部按时间戳节流）：
//   • 每 10 秒：热重载 App Group 配置（finder_domains_json、quota_finder_minutes、rule_mode）、IPDomainMap.purgeExpired、
//     落盘 finder_active_minutes_today / finder_bytes_today / video_date / finder_ledger / ledger.finder、23:50 日报判定；
//   • 每 30 秒：处理 pending_pushes（Monitor 或本进程写入的 {title, body, at} 数组），
//     用 PushPayload.requests + URLSession 发送，所有通道成功才从数组删除；
//   • 每分钟：结算当前 ActiveMinuteBucket 桶（flush），QuotaEngine 判定达到 80% → events 预警 + 本地通知 +
//     pending 推送；达到 100% → events 到额 + 本地通知 + pending 推送（每级别每天一次）；
//   • 每 1 小时：可选拉取 finder_domains_remote_url（仅当主 App 写入该 https/http 地址），版本不降级。
//
// 已知限制（诚实边界）：
//   1. 计量是近似的「DNS 查询活跃分钟」而非路线 §4.1 的字节级全流量计量：因为隧道不接管非 DNS 流量，
//      拿不到视频流字节；本实现用「每分钟内是否有命中视频号域名的 DNS 查询」估算活跃分钟
//      （ActiveMinuteBucket(bytesPerBucket: 1)）。DNS 缓存（TTL 内不重复查询）会低估活跃分钟；
//      后台静默刷新会高估。M2 真机阶段再决定是否上全流量隧道 + 字节计量。
//   2. 封禁是 DNS 层拦截（NXDOMAIN）：视频号 App 在额度用完后的新域名解析失败 → 加载失败；
//      已缓存的 IP/已建立连接（或 IP 直连、DoH）无法靠 DNS 拦截 → 存在漏网。
//   3. 隧道只含 IPv4 DNS（NEDNSSettings(servers: ["10.8.0.2"])，matchDomains = [""]；没有 IPv6 DNS/booster）；doH/DoT 的 App
//      （如某些浏览器/系统私有 DNS）不会经过本隧道。
//   4. 子域名/别名：DomainMatcher 覆盖 suffix 形式；CNAME 链命中亦计入。SNI 解析（SNIParser）在 DNS-only
//      设计下没有全流量数据可解析，未接入（GuardCore.SNIParser 留给将来全流量版本）。
//   5. 上游 DNS 查询在独立的 upstreamQueue 上异步完成（每个上游最多 1.5s），不阻塞 netQueue 的读包循环；
//      结果回到 netQueue 记录/回注。
//
import Foundation
import NetworkExtension
import UserNotifications
import CoreFoundation
import GuardCore

// MARK: - 轻量日志（真机联调可接 Console.app / idevicesyslog）

private func tunnelLog(_ message: @autoclosure () -> String) {
    #if DEBUG
    NSLog("[GuardTunnel] %@", message())
    #endif
}

// MARK: - 本地常量（与主 App SharedKeys 保持一致；不依赖 GuardCore 的账本类型）

private enum AppGroupKeys {
    static let appGroup = "group.com.sjcj.guard"
    static let finderDomainsJSON = "finder_domains_json"
    static let finderDomainsRemoteURL = "finder_domains_remote_url"
    static let finderDomainsLastFetch = "finder_domains_last_fetch"
    static let quotaFinderMinutes = "quota_finder_minutes"
    static let quotaOtherMinutes = "quota_other_minutes"
    /// 2026-12-22 与 Android 对齐：其他共用（短视频 + 视频号）35 分钟。
    static let quotaFinderMinutesDefault = 35
    static let quotaShortMinutes = "quota_short_minutes"
    static let quotaShortMinutesDefault = 35
    static let ruleMode = "rule_mode"
    static let ruleModeMeter = "meter"
    static let ruleModeBlock = "block"
    static let tunnelEnabled = "tunnel_enabled"
    static let barkKey = "bark_key"
    static let ntfyTopic = "ntfy_topic"
    static let wecomKey = "wecom_key"
    static let ntfyServer = "ntfy_server"
    static let ntfyServerDefault = "https://ntfy.sh"
    static let ledger = "ledger"
    static let events = "events"
    static let pendingPushes = "pending_pushes"
    static let finderActiveMinutesToday = "finder_active_minutes_today"
    static let finderBytesToday = "finder_bytes_today"
    static let videoDate = "video_date"
    static let finderLedger = "finder_ledger"
    static let lastReportDate = "last_report_date"
    static let lastReportText = "last_report_text"
    static let lastReportPushDate = "last_report_push_date"
}

// MARK: - 日期工具

private enum TunnelDate {
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let minuteFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()
    /// 设备时区 yyyy-MM-dd。
    static func dayString(_ date: Date) -> String { dayFormatter.string(from: date) }
    static func timeString(_ date: Date) -> String { minuteFormatter.string(from: date) }
}

// MARK: - 配置快照（App Group 热加载）

private struct TunnelConfig {
    var guardConfig: GuardConfig
    var matcher: DomainMatcher
    var quotaFinderMinutes: Int
    /// 其他共用池额度（短视频 + 视频号；quota_other_minutes，默认 35）。
    var quotaOtherMinutes: Int = 35
    var ruleMode: String
    var rawDomainData: Data?
}

// MARK: - 跨进程通知（Darwin 通知中心）

private func postDarwin(_ name: String) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFNotificationName(rawValue: name as CFString), nil, nil, true)
}

// MARK: - 包级工具（纯函数已提取到 GuardCore：PacketTools / PacketParser / ParsedPacket，可在 Windows 单测）

/// 回包 IP 标识递增（只在 netQueue 上访问）。
private var ipIDCounter: UInt16 = 0
private func nextPacketID() -> UInt16 {
    ipIDCounter &+= 1
    return ipIDCounter
}
// MARK: - 上游 DNS（BSD UDP socket，同步；provider 自身流量由 NECP 走物理网卡，不回环）

private enum DNSUpstream {
    static let servers: [[UInt8]] = [[223, 5, 5, 5], [119, 29, 29, 29]]
    static let timeoutMs: Int32 = 1500

    /// 转发一个 DNS 查询（UDP 53）到上游，返回响应报文；失败返回 nil。
    static func query(_ packet: [UInt8]) -> [UInt8]? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var tv = timeval(tv_sec: 0, tv_usec: 400_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var buf = [UInt8](repeating: 0, count: 4096)
        for server in servers {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = UInt16(53).bigEndian
            addr.sin_addr = in_addr(s_addr: PacketTools.u32BE(server, 0).bigEndian)
            let sent = packet.withUnsafeBytes { raw -> Int in
                withUnsafePointer(to: &addr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        sendto(fd, raw.baseAddress, packet.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            guard sent == packet.count else { continue }
            // 轮询等待（poll 用毫秒；收到其它响应用事务 ID 校验）。
            // 只累计真正「超时无数据」的时间：poll 返回 > 0 立即有数据，不应计入等待预算。
            var waited: Int32 = 0
            while waited < timeoutMs {
                var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let slice: Int32 = 300
                let pr = poll(&pfd, 1, slice)
                if pr <= 0 { waited += slice; continue }
                let n = recvfrom(fd, &buf, buf.count, 0, nil, nil)
                guard n >= 12 else { continue }
                // 校验 DNS 事务 ID 与查询一致
                if buf[0] == packet[0] && buf[1] == packet[1] {
                    return Array(buf[0..<n])
                }
            }
        }
        return nil
    }
}

// MARK: - 待发送推送

private struct PendingPush {
    let title: String
    let body: String
    let at: Double
}


// MARK: - PacketTunnelProvider

final class PacketTunnelProvider: NEPacketTunnelProvider {

    // MARK: 常量

    /// 虚拟 DNS 地址（与接口地址 10.8.0.1 分开，见 makeNetworkSettings 注释）。
    private static let virtualDNS = [UInt8](arrayLiteral: 10, 8, 0, 2)
    private static let virtualDNSString = "10.8.0.2"
    private static let tunnelInterfaceAddress = "10.8.0.1"
    private static let maxPendingPushes = 50
    private static let maxEvents = 100

    // MARK: 状态（全部在 netQueue 上访问；定时器事件与网络回调都分发到 netQueue）

    private let netQueue = DispatchQueue(label: "com.sjcj.guard.tunnel.net")
    private let upstreamQueue = DispatchQueue(label: "com.sjcj.guard.tunnel.upstream", attributes: .concurrent)
    private let timerQueue = DispatchQueue(label: "com.sjcj.guard.tunnel.timer")

    private lazy var defaults: UserDefaults = {
        UserDefaults(suiteName: AppGroupKeys.appGroup) ?? UserDefaults.standard
    }()

    private var running = false
    /// readPackets 循环是否已启动（startTunnel 可能在 reasserting/路由变化时被再次调用，不能重复启动循环）。
    private var readLoopActive = false

    private var config: TunnelConfig
    private var matcher: DomainMatcher
    private var ipMap = IPDomainMap()

    // 计量（ActiveMinuteBucket 内部状态只通过实例持有；跨日调用 reset()）
    private var bucket: ActiveMinuteBucket
    private var bucketDate: String
    private var queryHitsToday = 0
    private var blockedDomainsToday: [String: Int] = [:]
    private var blockedUntil: [String: TimeInterval] = [:]
    private var lastPersist = Date.distantPast
    /// 与 Monitor 共享的 `ledger` 写入单独按 30 秒节流（其余 finder_* 独立 key 仍 10 秒）：
    /// ledger 是 Monitor（read-modify-write shortVideo/games）与 Tunnel（read-modify-write finder）
    /// 共同写的对象，写越频繁、跨进程互相覆盖的窗口概率越大（README §4.2 已知竞态）。
    private var lastLedgerPersist = Date.distantPast
    private var lastBucketedMinute: Int64 = -1
    private var lastFlushedMinute: Int64 = -1
    private var lastCheckedQuotaMinute: Int64 = -1
    private var warningFiredDate = ""
    private var lastFinderEventDate = ""
    private var lastFinderEventLevel = ""

    // 定时器与节流时间戳
    private var maintenanceTimer: DispatchSourceTimer?
    private var lastMaintenance = Date.distantPast     // 10 秒：配置热加载 / purge / 落盘 / 日报判定
    private var lastPushAttempt = Date.distantPast     // 30 秒：pending_pushes
    private var lastRemoteFetch = Date.distantPast     // 1 小时：远程配置（可选）

    // 推送
    private var session: URLSession?
    private var pushInFlight: Set<String> = []
    private var pushInFlightCount = 0
    private var configFetchInFlight = false
    private var lastReportPushDate = ""

    // MARK: 初始化

    override init() {
        let cfg = PacketTunnelProvider.buildConfigStatic()
        self.config = cfg
        self.matcher = cfg.matcher
        self.bucketDate = TunnelDate.dayString(Date())
        self.bucket = ActiveMinuteBucket(bytesPerBucket: 1)
        super.init()
    }

    // MARK: - 启动 / 停止 / 软重启

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        netQueue.sync {
            running = true
            loadConfigIfChanged(force: true)
            resetDailyStateIfNeeded(now: Date())
        }
        let settings = makeNetworkSettings()
        setTunnelNetworkSettings(settings) { [weak self] error in
            guard let self = self else {
                completionHandler(nil)
                return
            }
            if let error = error {
                tunnelLog("setTunnelNetworkSettings failed: \(error.localizedDescription)")
                completionHandler(error)
                return
            }
            self.netQueue.async {
                guard self.running else { return }
                // 重连/路由变化时 startTunnel 可能被再次调用：已有循环/定时器则不要重启（maintenanceTimer 自身会重建）。
                self.startPacketLoop()
                if self.maintenanceTimer == nil { self.startMaintenanceTimer() }
                self.persistState(now: Date(), force: true)
                tunnelLog("tunnel started")
            }
            completionHandler(nil)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        tunnelLog("stopTunnel reason=\(reason.rawValue)")
        netQueue.sync {
            running = false
            teardownLocked()
        }
        completionHandler()
    }

    /// 系统休眠/唤醒：DNS-only 隧道没有长连接需要重建。
    override func sleep(completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    override func wake() {
        netQueue.async { [weak self] in
            self?.loadConfigIfChanged(force: true)
            self?.persistState(now: Date(), force: true)
        }
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        netQueue.async { [weak self] in
            guard let self = self else {
                completionHandler?(nil)
                return
            }
            if let raw = String(data: messageData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               raw.hasPrefix("reload") {
                self.loadConfigIfChanged(force: true)
                self.lastPushAttempt = Date.distantPast
                self.lastRemoteFetch = Date.distantPast
                self.startMaintenanceTimer()
            }
            completionHandler?(self.statusJSON())
        }
    }

    // MARK: - 隧道参数（DNS-only：只把虚拟 DNS 10.8.0.2/32 路由进隧道）

    private func makeNetworkSettings() -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        // 接口地址（10.8.0.1）与 DNS 服务器地址（10.8.0.2）必须不同：
        // 发往「本机接口自身地址」的包会被网络栈当作本地交付（loopback）而不进入 packetFlow，
        // 若 DNS 服务器地址 == 接口地址，隧道将收不到任何 DNS 查询（整条视频号功能失效）。
        let ipv4 = NEIPv4Settings(addresses: [PacketTunnelProvider.tunnelInterfaceAddress], subnetMasks: ["255.255.255.255"])
        ipv4.includedRoutes = [NEIPv4Route(destinationAddress: PacketTunnelProvider.virtualDNSString, subnetMask: "255.255.255.255")]
        ipv4.excludedRoutes = []
        settings.ipv4Settings = ipv4
        settings.mtu = 1500
        // 只配置 IPv4 虚拟 DNS 服务器（NEDNSSettings(servers:)）。
        // 没有 IPv6 DNS（IPv6 查询不会被路由进本隧道）：若真机在 IPv6-only 网络上 DNS 异常，
        // 需要给隧道补 NEIPv6Settings + IPv6 DNS 地址（M2 真机阶段验证）。
        let dns = NEDNSSettings(servers: [PacketTunnelProvider.virtualDNSString])
        dns.matchDomains = [""]
        settings.dnsSettings = dns
        return settings
    }

    // MARK: - 生命周期：读包循环 / 定时器

    private func startPacketLoop() {
        // 防止重复启动：只有当前没有活跃循环时才读包（重连/路由变化时 startTunnel 会再次调用）。
        guard !readLoopActive else { return }
        readLoopActive = true
        readPacketsOnce()
    }

    /// 发起一次 readPackets 等待；回调里处理完再继续读（循环保持 readLoopActive = true，直到 teardown）。
    private func readPacketsOnce() {
        packetFlow.readPackets { [weak self] packets, protocols in
            guard let self = self else { return }
            self.netQueue.async {
                guard self.running else { return }
                self.handleInbound(packets: packets, protocols: protocols)
                self.readPacketsOnce()
            }
        }
    }

    private func startMaintenanceTimer() {
        maintenanceTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: timerQueue)
        timer.schedule(deadline: .now() + 1.0, repeating: 1.0, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in
            self?.netQueue.async { self?.tick() }
        }
        timer.resume()
        maintenanceTimer = timer
    }

    /// 每秒一次的维护：按时间戳节流触发 10 秒 / 30 秒 / 23:50 / 1 小时任务，以及每分钟的桶结算（minuteRollover）。
    private func tick() {
        guard running else { return }
        let now = Date()
        resetDailyStateIfNeeded(now: now)
        minuteRollover(now: now)
        // 每秒检查一次 80%/100% 事件（幂等：由 warningFiredDate / lastFinderEventDate 防抖；
        // 原来只在分钟切换时检查，事件最多延迟 1 分钟）。
        checkFinderQuotaEvents(now: now)
        if now.timeIntervalSince(lastMaintenance) >= 10 {
            lastMaintenance = now
            loadConfigIfChanged()
            ipMap.purgeExpired(now: Int64(now.timeIntervalSince1970))
            persistState(now: now, force: false)
            maybeSendDailyReport(now: now)
        }
        if now.timeIntervalSince(lastPushAttempt) >= 30 {
            lastPushAttempt = now
            pumpPendingPushes()
        }
        if now.timeIntervalSince(lastRemoteFetch) >= 3600 {
            lastRemoteFetch = now
            fetchRemoteConfigIfConfigured()
        }
    }

    private func teardownLocked() {
        maintenanceTimer?.cancel()
        maintenanceTimer = nil
        readLoopActive = false
        session?.invalidateAndCancel()
        session = nil
        pushInFlight.removeAll()
        pushInFlightCount = 0
        persistState(now: Date(), force: true)
    }

    // MARK: - 入站包（DNS-only 隧道：只处理去往 10.8.0.2:53 的 IPv4/UDP DNS 查询）

    private func handleInbound(packets: [Data], protocols: [NSNumber]) {
        var replies: [Data] = []
        for (i, data) in packets.enumerated() {
            if i < protocols.count {
                let family = Int32(truncating: protocols[i])
                if family != AF_INET { continue }
            }
            guard let parsed = PacketParser.parse(data) else { continue }
            guard parsed.proto == 17, parsed.dstIP == PacketTunnelProvider.virtualDNS, parsed.dstPort == 53 else {
                // 非 DNS 查询（正常不会进来：隧道只包含 10.8.0.2/32 路由）直接丢弃。
                continue
            }
            guard !parsed.payload.isEmpty else { continue }
            if let reply = handleDNSQuery(parsed) {
                replies.append(Data(PacketParser.buildUDP(srcIP: parsed.dstIP,
                                                           srcPort: 53,
                                                           dstIP: parsed.srcIP,
                                                           dstPort: parsed.srcPort,
                                                           payload: reply,
                                                           id: nextPacketID())))
            }
        }
        if !replies.isEmpty {
            writePackets(replies)
        }
    }

    /// 在并发队列上向上游转发查询（阻塞 poll 不占用 netQueue；并发以免慢查询排队），完成后回到 netQueue 记录/回注。
    private func forwardUpstream(_ parsed: ParsedPacket, queryHit: Bool, normalized: String, now: Date) {
        let query = Data(parsed.payload)
        upstreamQueue.async { [weak self] in  // upstreamQueue 本身是 concurrent 队列（Attributes .concurrent），不能用 async(flags:)（DispatchWorkItemFlags 无 .concurrent）
            guard let self = self else { return }
            guard let upstream = DNSUpstream.query(parsed.payload) else {
                tunnelLog("DNS upstream failed for \(normalized)")
                return
            }
            self.netQueue.async { [weak self] in
                guard let self = self, self.running else { return }
                var reply = Data(upstream)
                if let answer = DNSParser.parse(Data(upstream)), answer.isResponse {
                    self.resetDailyStateIfNeeded(now: now)
                    let now64 = Int64(now.timeIntervalSince1970)
                    self.ipMap.ingest(answer: answer, now: now64)
                    if !queryHit {
                        var cnameHit = false
                        for a in answer.answers {
                            if let c = a.cname, !c.isEmpty, self.matcher.matches(c) { cnameHit = true; break }
                            if !a.name.isEmpty, self.matcher.matches(a.name), DomainMatcher.normalize(a.name) != normalized { cnameHit = true; break }
                        }
                        if cnameHit {
                            let wouldExceed = self.isFinderBlockedNow()
                            self.recordHit(now: now)
                            if wouldExceed {
                                self.blockedDomainsToday[normalized] = self.blockedDomainsToday[normalized, default: 0] + 1
                                self.markFinderExceeded(now: now)
                                if let nx = DNSParser.buildNXDomain(for: query) { reply = nx } else { return }
                            }
                        }
                    }
                }
                self.writePackets([Data(PacketParser.buildUDP(srcIP: parsed.dstIP,
                                                               srcPort: 53,
                                                               dstIP: parsed.srcIP,
                                                               dstPort: parsed.srcPort,
                                                               payload: [UInt8](reply),
                                                               id: nextPacketID()))])
            }
        }
    }

    /// 写回 packetFlow（protocol 号 AF_INET = 2）。
    private func writePackets(_ packets: [Data]) {
        var protos: [NSNumber] = []
        protos.reserveCapacity(packets.count)
        for _ in packets { protos.append(NSNumber(value: AF_INET)) }
        packetFlow.writePackets(packets, withProtocols: protos)
    }

    /// 处理一个 DNS 查询，返回要回注的 DNS 应答报文；nil 表示丢弃（查询非法/上游失败）。
    /// 规则：
    ///   1) 命中 DomainMatcher（视频号域名）：计入“视频号访问事件”（feed len=1）；若封禁条件成立 → NXDOMAIN；
    ///      否则照常转发上游并回注，同时把应答 A 记录 ingest 进 IPDomainMap；
    ///   2) 未命中：转发上游并回注；若应答的 CNAME 链包含命中域名（如 cdn.xxx → finder.video.qq.com），
    ///      也记录 +1 事件并 ingest，同样遵守封禁条件；
    ///   3) 转发失败 → 丢弃（客户端会重试）。
    private func handleDNSQuery(_ parsed: ParsedPacket) -> [UInt8]? {
        let query = Data(parsed.payload)
        let question = DNSParser.parse(query)
        if let q = question, q.isResponse {
            return nil
        }
        let rawName = (question?.questionName ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let normalized = DomainMatcher.normalize(rawName)
        let queryHit = !normalized.isEmpty && matcher.matches(rawName)
        let now = Date()

        if queryHit {
            let wouldExceed = isFinderBlockedNow()
            recordHit(now: now)
            if wouldExceed {
                blockedDomainsToday[normalized] = blockedDomainsToday[normalized, default: 0] + 1
                blockedUntil[normalized] = now.timeIntervalSince1970 + 120
                markFinderExceeded(now: now)
                if let nx = DNSParser.buildNXDomain(for: query) {
                    return [UInt8](nx)
                }
                return nil
            }
        } else if let until = blockedUntil[normalized], until > now.timeIntervalSince1970 {
            // 2 分钟内的重复查询直接 NXDOMAIN（避免反复上游查询/计数），到期后恢复转发。
            if let nx = DNSParser.buildNXDomain(for: query) { return [UInt8](nx) }
            return nil
        } else {
            blockedUntil.removeValue(forKey: normalized)
        }

        // 异步转发上游（阻塞 poll 放到 upstreamQueue；provider 自身 socket 走物理网卡，不回环）。
        forwardUpstream(parsed, queryHit: queryHit, normalized: normalized, now: now)
        return nil
    }

    // MARK: - 计量（DNS 级近似：每次命中视频号域名的查询记 1 字节 → 任一分钟桶内有命中即记 1 活跃分钟）

    /// 记一次视频号访问事件：feed 进 ActiveMinuteBucket(bytesPerBucket: 1)。
    private func recordHit(now: Date) {
        resetDailyStateIfNeeded(now: now)
        let ts = Int64(now.timeIntervalSince1970)
        bucket.feed(ts: ts, len: 1)
        queryHitsToday += 1
        let minute = ts / 60
        // 进入新分钟：ActiveMinuteBucket.feed 内部已结算上一分钟并开新桶。
        if minute != lastBucketedMinute {
            lastBucketedMinute = minute
            persistState(now: now, force: false)
        }
        // 分钟变化后检查 80% / 100% 事件（封禁判定本身在 handleDNSQuery 里每次查询都做）。
        if minute != lastCheckedQuotaMinute {
            lastCheckedQuotaMinute = minute
            checkFinderQuotaEvents(now: now)
        }
    }

    /// 每分钟结算当前桶（由 tick 在分钟变化时调用）：flush 后 activeMinutes 立刻计入，并检查事件。
    private func minuteRollover(now: Date) {
        let minute = Int64(now.timeIntervalSince1970) / 60
        guard minute != lastFlushedMinute else { return }
        lastFlushedMinute = minute
        if bucket.currentBucketBytes > 0 {
            bucket.flush()
            persistState(now: now, force: false)
        }
        checkFinderQuotaEvents(now: now)
    }

    /// 今日活跃分钟（quota 语义）：已结算分钟 + 当前桶有命中且未结算时 +1（展示/比较用，不改 bucket 内部状态）。
    private func activeMinutesToday() -> Int {
        var m = bucket.activeMinutes
        if bucket.currentBucketBytes > 0 { m += 1 }
        return m
    }

    /// 只按已结算分钟比较（与 QuotaEngine.state(usedMinutes:) 的语义一致）。
    private func settledFinderMinutes() -> Int { bucket.activeMinutes }

    /// 超额判定：
    ///   • rule_mode == "block" 且额度 > 0：今日活跃分钟（含当前桶）≥ 额度即拦截（DNS 层直接封）；
    ///   • rule_mode == "meter"：只计量不拦截。
    /// 共用池额度（与 Android other_shared 对应）：iOS 可计量部分 = 短视频（阈值事件到额）+ 视频号活跃分钟。
    /// 用 ledger.shortVideoMinutes（仅到额时写入，按额度估算）与当前视频号活跃分钟估算已用。
    private var otherSharedLimitMinutes: Int { config.quotaOtherMinutes }

    private var otherSharedUsedMinutes: Int {
        let shortUsed = (readLedger()["shortVideoMinutes"] as? Int) ?? 0
        return shortUsed + activeMinutesToday()
    }

    private func isFinderBlockedNow() -> Bool {
        guard config.ruleMode == AppGroupKeys.ruleModeBlock, otherSharedLimitMinutes > 0 else { return false }
        return otherSharedUsedMinutes >= otherSharedLimitMinutes
    }

    /// 今日是否已超额（供状态 JSON 使用）。
    private var finderExceededToday: Bool {
        guard config.ruleMode == AppGroupKeys.ruleModeBlock, otherSharedLimitMinutes > 0 else { return false }
        return otherSharedUsedMinutes >= otherSharedLimitMinutes
    }

    /// 用 GuardCore.QuotaEngine 判断当前状态（normal / warning / exceeded）。
    private func finderQuotaState() -> QuotaState {
        let limit = otherSharedLimitMinutes
        guard limit > 0 else { return .normal }
        let shortUsed = (readLedger()["shortVideoMinutes"] as? Int) ?? 0
        return QuotaEngine(limitMinutes: limit).state(usedMinutes: shortUsed + settledFinderMinutes())
    }

    /// 跨日重置（日期变化时）。
    private func resetDailyStateIfNeeded(now: Date) {
        let today = TunnelDate.dayString(now)
        guard today != bucketDate else { return }
        bucket.reset()
        bucketDate = today
        queryHitsToday = 0
        blockedDomainsToday.removeAll()
        blockedUntil.removeAll()
        lastBucketedMinute = -1
        lastFlushedMinute = -1
        lastCheckedQuotaMinute = -1
        warningFiredDate = ""
        lastFinderEventDate = ""
        lastFinderEventLevel = ""
        persistState(now: now, force: true)
    }

    /// 达到 80% → 预警事件 + 本地通知 + pending 推送；达到 100% → 到额事件 + 本地通知 + pending 推送
    /// （同一级别每天各记一次；由 recordHit / tick 在分钟桶变化时调用）。
    private func checkFinderQuotaEvents(now: Date) {
        let quota = otherSharedLimitMinutes
        guard quota > 0 else { return }
        let used = activeMinutesToday()
        let totalUsed = otherSharedUsedMinutes
        guard totalUsed > 0 else { return }
        let today = bucketDate
        if finderQuotaState() == .exceeded {
            markFinderExceeded(now: now)
        } else {
            let warningAt = max(1, Int(Double(quota) * 0.8))
            let reachedWarning = finderQuotaState() == .warning || (totalUsed >= warningAt && warningAt < quota)
            guard reachedWarning, warningAt < quota else { return }
            guard warningFiredDate != today else { return }
            warningFiredDate = today
            recordFinderEvent(level: "warning", date: today, now: now,
                              message: "其他共用（短视频/视频号）今日已用 \(totalUsed)/\(quota) 分钟（80% 预警；视频号活跃 \(used) 分钟）")
            let body = "其他共用（短视频/视频号）今日已用 80%（\(totalUsed)/\(quota) 分钟）"
            // 共用池由 Tunnel 侧检查（短视频 + 视频号）；Monitor 的短视频/游戏阈值事件仍各自命名。
            postLocalNotification(title: "GuardApp 预警：其他共用已用 80%", body: body, identifier: "guard.other.warning." + today)
            enqueuePendingPush(title: "GuardApp 预警：其他共用已用 80%", body: body, at: now)
        }
    }

    /// 到额事件/通知/推送（每天一次，级别 exceeded）。
    private func markFinderExceeded(now: Date) {
        let today = bucketDate
        if lastFinderEventDate == today && lastFinderEventLevel == "exceeded" { return }
        lastFinderEventDate = today
        lastFinderEventLevel = "exceeded"
        let used = activeMinutesToday()
        let totalUsed = otherSharedUsedMinutes
        let limit = otherSharedLimitMinutes
        recordFinderEvent(level: "exceeded", date: today, now: now,
                          message: "其他共用（短视频/视频号）今日已用 \(totalUsed)/\(limit) 分钟，已超额（视频号活跃 \(used) 分钟）")
        let body = config.ruleMode == AppGroupKeys.ruleModeBlock
            ? "其他共用（短视频/视频号）今日额度已用完（\(limit) 分钟），视频号已禁止加载"
            : "其他共用（短视频/视频号）今日额度已用完（\(limit) 分钟）"
        postLocalNotification(title: "GuardApp 到额", body: body, identifier: "guard.other.exceeded." + today)
        enqueuePendingPush(title: "GuardApp 到额", body: body, at: now)
    }

    private func recordFinderEvent(level: String, date: String, now: Date, message: String) {
        appendLedgerEvent(category: "finder", date: date, timestamp: now.timeIntervalSince1970, level: level, message: message)
    }

    // MARK: - 配置（App Group 热加载）

    private static func buildConfigStatic() -> TunnelConfig {
        let d = UserDefaults(suiteName: AppGroupKeys.appGroup) ?? UserDefaults.standard
        return buildConfig(from: d)
    }

    private static func buildConfig(from d: UserDefaults) -> TunnelConfig {
        let raw = d.data(forKey: AppGroupKeys.finderDomainsJSON)
        var cfg = GuardConfig.defaultConfig
        if let raw = raw, let decoded = try? GuardConfig.decode(raw) {
            cfg = decoded
        }
        // 主 App 语义：<= 0 表示「不限」；只有键不存在（从未设置）才回退默认 35。
        let quota: Int
        if d.object(forKey: AppGroupKeys.quotaFinderMinutes) != nil {
            quota = d.integer(forKey: AppGroupKeys.quotaFinderMinutes)
        } else {
            quota = AppGroupKeys.quotaFinderMinutesDefault
        }
        let quotaOther: Int
        if d.object(forKey: AppGroupKeys.quotaOtherMinutes) != nil {
            quotaOther = d.integer(forKey: AppGroupKeys.quotaOtherMinutes)
        } else {
            // 旧数据没有 quota_other_minutes：与 AppModel 迁移一致，取分项额度的较小者（App 显示的「其他共用」）。
            // 显式 0（不限）也参与 min：min 为 0 即视为不限，不再回退默认 35。
            let short: Int
            if d.object(forKey: AppGroupKeys.quotaShortMinutes) != nil {
                short = d.integer(forKey: AppGroupKeys.quotaShortMinutes)
            } else {
                short = AppGroupKeys.quotaShortMinutesDefault
            }
            quotaOther = min(short, quota)
        }
        let mode = d.string(forKey: AppGroupKeys.ruleMode) ?? AppGroupKeys.ruleModeMeter
        return TunnelConfig(guardConfig: cfg,
                            matcher: DomainMatcher(config: cfg, includeAmbiguous: false),
                            quotaFinderMinutes: quota,
                            quotaOtherMinutes: quotaOther,
                            ruleMode: mode,
                            rawDomainData: raw)
    }

    /// 读取 App Group 配置；finder_domains_json 变化或限额/模式变化时重建 DomainMatcher。
    private func loadConfigIfChanged(force: Bool = false) {
        let fresh = PacketTunnelProvider.buildConfig(from: defaults)
        if force || fresh.rawDomainData != config.rawDomainData || fresh.quotaFinderMinutes != config.quotaFinderMinutes || fresh.quotaOtherMinutes != config.quotaOtherMinutes || fresh.ruleMode != config.ruleMode {
            config = fresh
            matcher = fresh.matcher
            tunnelLog("config reloaded v\(fresh.guardConfig.configVersion) quota=\(fresh.quotaFinderMinutes) other=\(fresh.quotaOtherMinutes) mode=\(fresh.ruleMode)")
        }
    }

    // MARK: - 状态持久化（App Group：finder_active_minutes_today / finder_bytes_today / video_date / finder_ledger / ledger.finder）

    /// 写 App Group 状态与账本；force=false 时按 10 秒节流（调用方为每秒 tick）。
    /// - finder_active_minutes_today / finder_bytes_today / video_date / finder_ledger 只由 Tunnel 写 → 10 秒节流。
    /// - `ledger`（与 Monitor 共享，两边都 read-modify-write）→ 另按 30 秒节流，减小跨进程互相覆盖的窗口；
    ///   跨日重置 / startTunnel / teardown 仍用 force:true 立即写。
    private func persistState(now: Date, force: Bool) {
        if !force && now.timeIntervalSince(lastPersist) < 10 { return }
        lastPersist = now
        let minutes = activeMinutesToday()
        let bytes = bucket.totalBytes
        let d = defaults
        d.set(minutes, forKey: AppGroupKeys.finderActiveMinutesToday)
        d.set(bytes, forKey: AppGroupKeys.finderBytesToday)
        d.set(bucketDate, forKey: AppGroupKeys.videoDate)
        let finderLedger: [String: Any] = [
            "date": bucketDate,
            "minutes": minutes,
            "bytes": bytes,
            "thresholdMode": config.ruleMode,
            "lastUpdated": now.timeIntervalSince1970,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: finderLedger, options: []) {
            d.set(data, forKey: AppGroupKeys.finderLedger)
        }
        // 共享 ledger：30 秒节流（force 立即写）。写前才读、只改 finder 子对象与相关字段，其余字段原样保留。
        guard force || now.timeIntervalSince(lastLedgerPersist) >= 30 else { return }
        var ledger = readLedger()
        let ledgerDate = (ledger["date"] as? String) ?? ""
        if ledgerDate.isEmpty { ledger["date"] = bucketDate }
        // 账本日期是今天才覆盖 finder（日期不是今天的旧账本由主 App 展示时按 0 处理；这里仍同步今天的 finder）。
        ledger["finder"] = finderLedger
        ledger["finderLimitMinutes"] = config.quotaFinderMinutes
        ledger["otherSharedLimitMinutes"] = config.quotaOtherMinutes
        ledger["tunnelEnabledForFinder"] = true
        writeLedger(ledger)
        lastLedgerPersist = now
        lastPersist = now
    }

    private func readLedger() -> [String: Any] {
        guard let data = defaults.data(forKey: AppGroupKeys.ledger),
              let obj = (try? JSONSerialization.jsonObject(with: data, options: [])) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    private func writeLedger(_ ledger: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: ledger, options: []) {
            defaults.set(data, forKey: AppGroupKeys.ledger)
            lastPersist = Date()
        }
    }

    /// 追加一条 events 事件（新的在前，最多 100 条），与主 App LedgerStore 结构一致。
    private func appendLedgerEvent(category: String, date: String, timestamp: Double, level: String, message: String) {
        let d = defaults
        var list: [[String: Any]] = []
        if let data = d.data(forKey: AppGroupKeys.events),
           let arr = (try? JSONSerialization.jsonObject(with: data, options: [])) as? [[String: Any]] {
            list = arr
        }
        let item: [String: Any] = [
            "id": UUID().uuidString,
            "date": date,
            "timestamp": timestamp,
            "category": category,
            "level": level,
            "message": message,
        ]
        list.insert(item, at: 0)
        if list.count > PacketTunnelProvider.maxEvents { list = Array(list.prefix(PacketTunnelProvider.maxEvents)) }
        if let data = try? JSONSerialization.data(withJSONObject: list, options: []) {
            d.set(data, forKey: AppGroupKeys.events)
        }
        postDarwin("GuardLedgerEventDidChange")
    }

    /// 读今日 events 里的简短描述（供日报）。
    private func todayEventSummaries(date: String) -> [String] {
        guard let data = defaults.data(forKey: AppGroupKeys.events),
              let arr = (try? JSONSerialization.jsonObject(with: data, options: [])) as? [[String: Any]] else {
            return []
        }
        var out: [String] = []
        for item in arr {
            guard (item["date"] as? String) == date else { continue }
            // JSON 里的数字可能被解析成 NSNumber（整数值如 0 不是 Double），统一走 NSNumber.doubleValue。
            let t = (item["timestamp"] as? NSNumber)?.doubleValue ?? 0
            let ts = Date(timeIntervalSince1970: t)
            let msg = (item["message"] as? String) ?? ""
            if !msg.isEmpty { out.append(TunnelDate.timeString(ts) + " " + msg) }
            if out.count >= 12 { break }
        }
        return out
    }

    // MARK: - 本地通知与 pending_pushes

    private func postLocalNotification(title: String, body: String, identifier: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    /// 写入 pending_pushes（JSON 数组，每项 {title, body, at}），由 pumpPendingPushes 发送。
    private func enqueuePendingPush(title: String, body: String, at: Date) {
        var list = readPendingPushes()
        let key = title + "|" + body
        for item in list {
            if item.title + "|" + item.body == key { return }
        }
        list.append(PendingPush(title: title, body: body, at: at.timeIntervalSince1970))
        if list.count > PacketTunnelProvider.maxPendingPushes {
            list = Array(list.suffix(PacketTunnelProvider.maxPendingPushes))
        }
        writePendingPushes(list)
    }

    private func readPendingPushes() -> [PendingPush] {
        let d = defaults
        var data = d.data(forKey: AppGroupKeys.pendingPushes)
        if data == nil, let text = d.string(forKey: AppGroupKeys.pendingPushes) {
            data = text.data(using: .utf8)
        }
        guard let raw = data, raw.count > 0,
              let arr = (try? JSONSerialization.jsonObject(with: raw, options: [])) as? [[String: Any]] else {
            return []
        }
        var out: [PendingPush] = []
        for item in arr {
            guard let t = item["title"] as? String, let b = item["body"] as? String else { continue }
            let at = (item["at"] as? NSNumber)?.doubleValue ?? 0
            out.append(PendingPush(title: t, body: b, at: at))
        }
        return out
    }

    private func writePendingPushes(_ list: [PendingPush]) {
        let d = defaults
        if list.isEmpty {
            d.removeObject(forKey: AppGroupKeys.pendingPushes)
            return
        }
        var arr: [[String: Any]] = []
        for item in list {
            arr.append(["title": item.title, "body": item.body, "at": item.at])
        }
        if let data = try? JSONSerialization.data(withJSONObject: arr, options: []) {
            d.set(data, forKey: AppGroupKeys.pendingPushes)
        }
    }

    private func pushConfig() -> PushConfig {
        let d = defaults
        let server = d.string(forKey: AppGroupKeys.ntfyServer) ?? ""
        return PushConfig(barkKey: d.string(forKey: AppGroupKeys.barkKey) ?? "",
                          ntfyTopic: d.string(forKey: AppGroupKeys.ntfyTopic) ?? "",
                          wecomKey: d.string(forKey: AppGroupKeys.wecomKey) ?? "",
                          ntfyServer: server.isEmpty ? AppGroupKeys.ntfyServerDefault : server)
    }

    // MARK: - 定时任务：23:50 日报

    private func maybeSendDailyReport(now: Date) {
        let today = TunnelDate.dayString(now)
        let comps = Calendar(identifier: .gregorian).dateComponents([.hour, .minute], from: now)
        let hour = comps.hour ?? 0
        let minute = comps.minute ?? 0
        guard hour == 23 && minute >= 50 else { return }
        let d = defaults
        if d.string(forKey: AppGroupKeys.lastReportDate) == today { return }
        let minutes = activeMinutesToday()
        let bytes = bucket.totalBytes
        let ledger = readLedger()
        let shortUsed = (ledger["shortVideoMinutes"] as? Int) ?? 0
        let otherLimit = (ledger["otherSharedLimitMinutes"] as? Int) ?? (ledger["shortVideoLimitMinutes"] as? Int) ?? 35
        let otherUsed = shortUsed + minutes
        let gamesUsed = (ledger["gamesMinutes"] as? Int) ?? 0
        let gamesLimit = (ledger["gamesLimitMinutes"] as? Int) ?? 20
        let events = todayEventSummaries(date: today)
        let text = PushPayload.dailyReportText(date: today,
                                               finderMinutes: minutes,
                                               finderBytes: bytes,
                                               shortVideoExceeded: otherUsed >= otherLimit,
                                               gamesExceeded: gamesUsed >= gamesLimit,
                                               events: events)
        d.set(today, forKey: AppGroupKeys.lastReportDate)
        d.set(text, forKey: AppGroupKeys.lastReportText)
        let cfg = pushConfig()
        let requests = PushPayload.requests(config: cfg, title: "GuardApp 日报", body: text)
        if !requests.isEmpty && lastReportPushDate != today {
            lastReportPushDate = today
            d.set(today, forKey: AppGroupKeys.lastReportPushDate)
            sendPushRequests(requests, itemKey: "report|" + today, onSuccess: nil, onFailure: nil)
        }
        postDarwin("GuardLedgerDidChange")
    }

    // MARK: - 定时任务：pending_pushes

    /// 发送 pending_pushes 中尚未发送的条目（最多同时 4 条）；全部通道成功才删除该条目。
    private func pumpPendingPushes() {
        let list = readPendingPushes()
        guard !list.isEmpty else { return }
        let cfg = pushConfig()
        guard cfg.hasAnyChannel else { return }
        let maxInFlight = 4
        let now = Date().timeIntervalSince1970
        var started = 0
        for item in list {
            if pushInFlightCount >= maxInFlight { break }
            let key = String(format: "%.3f|", item.at) + item.title + "|" + item.body
            if pushInFlight.contains(key) { continue }
            // 只重试 10 分钟内的条目（更早的视为过期，避免离线期间的旧通知堆积刷屏）；超过 24 小时直接丢弃。
            if now - item.at > 24 * 3600 {
                removePendingPush(item)
                continue
            }
            if now - item.at > 600 { continue }
            let requests = PushPayload.requests(config: cfg, title: item.title, body: item.body)
            guard !requests.isEmpty else { continue }
            pushInFlight.insert(key)
            pushInFlightCount += 1
            started += 1
            let captured = item
            sendPushRequests(requests, itemKey: key, onSuccess: { [weak self] in
                self?.removePendingPush(captured)
            }, onFailure: { [weak self] in
                // pushInFlight/pushInFlightCount 由 sendPushRequests 统一清理；这里只记录日志。
                tunnelLog("push failed for \(key)")
            })
        }
        if started > 0 { tunnelLog("pumpPendingPushes started \(started)") }
    }

    private func removePendingPush(_ item: PendingPush) {
        var list = readPendingPushes()
        if let idx = list.firstIndex(where: { $0.at == item.at && $0.title == item.title && $0.body == item.body }) {
            list.remove(at: idx)
            writePendingPushes(list)
        }
    }

    /// 发送一组 PushRequest；所有请求都成功才回调 onSuccess，任一失败回调 onFailure。
    private func sendPushRequests(_ requests: [PushRequest], itemKey: String,
                                  onSuccess: (() -> Void)?, onFailure: (() -> Void)?) {
        let session = urlSession()
        let group = DispatchGroup()
        // URLSession 的完成回调在任意线程上执行：用锁保护 allOK，避免数据竞争。
        let lock = NSLock()
        var allOK = true
        for req in requests {
            group.enter()
            var r = URLRequest(url: req.url)
            r.httpMethod = req.method
            for (k, v) in req.headers { r.setValue(v, forHTTPHeaderField: k) }
            r.httpBody = req.body
            r.timeoutInterval = 12
            let task = session.dataTask(with: r) { _, response, error in
                lock.lock()
                if error != nil { allOK = false }
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) { allOK = false }
                lock.unlock()
                group.leave()
            }
            task.resume()
        }
        group.notify(queue: upstreamQueue) { [weak self] in
            let ok = allOK
            self?.netQueue.async { [weak self] in
                guard let self = self else { return }
                self.pushInFlight.remove(itemKey)
                self.pushInFlightCount = max(0, self.pushInFlightCount - 1)
                if ok { onSuccess?() } else { onFailure?() }
            }
        }
    }

    private func urlSession() -> URLSession {
        if let s = session { return s }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.waitsForConnectivity = false
        let s = URLSession(configuration: config)
        session = s
        return s
    }

    // MARK: - 定时任务：可选远程配置（仅当主 App 写入 finder_domains_remote_url）

    private func fetchRemoteConfigIfConfigured() {
        guard !configFetchInFlight else { return }
        let raw = (defaults.string(forKey: AppGroupKeys.finderDomainsRemoteURL) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return }
        configFetchInFlight = true
        let session = urlSession()
        var r = URLRequest(url: url)
        r.httpMethod = "GET"
        r.timeoutInterval = 10
        session.dataTask(with: r) { [weak self] data, response, error in
            self?.netQueue.async {
                guard let self = self else { return }
                self.configFetchInFlight = false
                guard error == nil, let data = data, data.count > 0, data.count < 256 * 1024 else { return }
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) { return }
                guard let candidate = try? GuardConfig.decode(data) else { return }
                // 应用前校验：非法配置（空域名/坏域名字符/阈值<=0）不得写入 App Group（ConfigStore.validate）。
                if let reason = ConfigStore.validate(candidate) {
                    tunnelLog("remote config rejected: \(reason)")
                    return
                }
                // 版本不降级：仅当新版本号大于等于当前版本才应用（等于时也允许修复内容）。
                if candidate.configVersion < self.config.guardConfig.configVersion { return }
                self.defaults.set(data, forKey: AppGroupKeys.finderDomainsJSON)
                self.defaults.set(Date().timeIntervalSince1970, forKey: AppGroupKeys.finderDomainsLastFetch)
                self.loadConfigIfChanged(force: true)
            }
        }.resume()
    }
    // MARK: - 状态查询（handleAppMessage）

    private func statusJSON() -> Data {
        let now = Date()
        var blocked: [[String: Any]] = []
        for (domain, count) in blockedDomainsToday {
            blocked.append(["domain": domain, "count": count])
        }
        let obj: [String: Any] = [
            "running": running,
            "date": bucketDate,
            "activeMinutes": activeMinutesToday(),
            "bytes": bucket.totalBytes,
            "queries": queryHitsToday,
            // "domains"：IPDomainMap 中仍在有效期内的 域名→IP 条目数（key 名沿用 lead 约定）。
            "domains": ipMap.count,
            "blocked": blocked,
            "quotaMinutes": config.quotaFinderMinutes,
            "ruleMode": config.ruleMode,
            "configVersion": config.guardConfig.configVersion,
            "exceeded": finderExceededToday,
            "updatedAt": now.timeIntervalSince1970,
        ]
        return (try? JSONSerialization.data(withJSONObject: obj, options: [])) ?? Data("{}".utf8)
    }
}
