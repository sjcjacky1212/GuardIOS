import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 一个累计池的可拦截额度。两个来源分别判断是否到额，再以单一池为准：
/// 分项到额是估算值，不能把它们相加当作精确用量。`used` 仅用于展示。
public struct PoolQuota: Equatable, Sendable {
    public let limitMinutes: Int
    public let usedMinutes: Int
    public let reachedInSource: Bool
    /// 两个来源的最低确认到额额度（例如 30/30 已宣布到额）。调高目标后仍不得重新放行。
    public let minimumExceeded: Int?
    public let automaticExceeded: Bool

    public init(limitMinutes: Int, usedMinutes: Int, reachedInSource: Bool = false, minimumExceeded: Int? = nil) {
        self.limitMinutes = limitMinutes
        self.usedMinutes = max(0, usedMinutes)
        let reached = limitMinutes > 0 && reachedInSource
        self.reachedInSource = reached
        self.minimumExceeded = minimumExceeded
        // 任一来源已确认到额（含此前按更低额度确认的 minimumExceeded）即整池到额：
        // 调高额度后不得把已确认到额重新放行；额度 ≤ 0（不限）时不拦截。
        automaticExceeded = limitMinutes > 0 && (reachedInSource || minimumExceeded != nil)
    }

    public var state: QuotaState { state(finderMinutes: 0) }

    /// 对外的共用额度状态：任一来源到额就是整池到额；否则按可用分母估算预警。
    public func state(finderMinutes: Int) -> QuotaState {
        if automaticExceeded { return .exceeded }
        guard limitMinutes > 0 else { return .normal }
        // 已确认用量范围仅包含已结算分钟（Tunnel 当前分钟在 tick 时结算）。
        return QuotaEngine(limitMinutes: limitMinutes).state(usedMinutes: min(limitMinutes, usedMinutes + max(0, finderMinutes)))
    }

    /// 配额入口可用上界：有额度时不能展示超过已确认到额的值。无额度不截断。
    public static func display(minutes: Int, limit: Int) -> Int {
        limit > 0 ? min(max(0, minutes), limit) : max(0, minutes)
    }

    /// 分项额度的较小值；缺项用默认值，显式 0 保留为不限。
    public static func legacyShare(short: Int?, finder: Int?) -> Int {
        min(short ?? GuardQuotaDefaults.sharedOtherMinutes, finder ?? GuardQuotaDefaults.sharedOtherMinutes)
    }
}

// 决策与具体 UI / ManagedSettings 解耦：扩展、App、单元测试走同一函数。
public enum GuardBlock: String, Codable, Sendable { case video = "v", games = "g" }

public enum RemoteOverride: Int, Codable, Sendable { case follow = -1, release = 0, forceBlock = 1 }

public struct GuardEnforcement: Codable, Equatable, Sendable {
    public var day: String
    public var video: RemoteOverride = .follow
    public var games: RemoteOverride = .follow

    public init(day: String) { self.day = day }

    /// 不清除当日手动覆盖；次日只重置 manual_*，不因额度变化改写。
    public mutating func rollDay(_ today: String) {
        guard day != today else { return }
        day = today; video = .follow; games = .follow
    }

    /// 与 Android EnforcementController 相同：自动先判到额，手动覆盖最后生效。
    public mutating func decide(today: String, videoExceeded: Bool, gamesExceeded: Bool) -> Set<GuardBlock> {
        rollDay(today)
        func blocked(_ auto: Bool, _ override: RemoteOverride) -> Bool {
            switch override { case .forceBlock: return true; case .release: return false; case .follow: return auto }
        }
        var out = Set<GuardBlock>()
        if blocked(videoExceeded, video) { out.insert(.video) }
        if blocked(gamesExceeded, games) { out.insert(.games) }
        return out
    }
}

/// 共享账本、shields、远端轮询和屏蔽动作的记录。
public enum GuardSharedKeys {
    public static let enforcement = "guard_enforcement"
    public static let appliedShields = "guard_applied_shields"
    public static let remoteURL = "remote_url"
    public static let remoteToken = "remote_token"
    public static let remoteState = "guard_remote_state"
    public static let remoteRequestPending = "guard_remote_request_pending"
    public static let remoteRequestHint = "guard_remote_request_hint"
    public static let remoteLastCommand = "guard_remote_last_command"
    public static let remoteCompanion = "guard_companion_mode"
    /// 独立的网络时钟仍是安卓/Accessibility 的能力，iOS 不冒充。
    public static let companionTelemetry = "guard_companion_telemetry"
    public static let companionCommand = "guard_companion_command"
    public static let companionPreferences = "guard_companion_prefs"
    public static let companionPrefsToken = "guard_companion_prefs_token"
}

/// 由用户配对的安卓 GuardApp 主动设置的桥接数据，用于选项「安卓执行，iPhone/Pi 作中继」。
/// iOS 只上报安卓真实计时与 VPN/遮罩状态；不把 Android 用量误记成 iOS，不把屏幕时间屏蔽称为断网。
/// Pi 使用单独的 `_ios` 认证后缀，避免两端同时消费同一条待办。
public struct GuardCompanionBridge {
    public init() {}
    public struct Telemetry: Codable, Equatable, Sendable {
        public var seenDay: String
        public var shortSeconds: Int
        public var gameSeconds: Int
        public var otherLimitSeconds: Int
        public var gameLimitSeconds: Int
        public var videoEnabled: Bool
        public var gamesEnabled: Bool
        public init(seenDay: String, shortSeconds: Int, gameSeconds: Int, otherLimitSeconds: Int, gameLimitSeconds: Int, videoEnabled: Bool, gamesEnabled: Bool) {
            self.seenDay = seenDay; self.shortSeconds = shortSeconds; self.gameSeconds = gameSeconds; self.otherLimitSeconds = otherLimitSeconds; self.gameLimitSeconds = gameLimitSeconds; self.videoEnabled = videoEnabled; self.gamesEnabled = gamesEnabled
        }
        public static func decode(_ data: Data?) -> Telemetry? {
            guard let data, let t = try? JSONDecoder().decode(Self.self, from: data), t.seenDay.count == 10,
                  t.shortSeconds >= 0, t.gameSeconds >= 0, t.otherLimitSeconds >= 0, t.gameLimitSeconds >= 0, t.otherLimitSeconds <= 86_400, t.gameLimitSeconds <= 86_400 else { return nil }
            return t
        }
        public func encoded() -> Data? { try? JSONEncoder().encode(self) }
    }
    /// 安卓 `/pull` 的 short 参数包含视频号（口径同 Android QuotaEngine.sharedOtherSec）。
    public func pull(_ config: RemoteServerConfig, telemetry: Telemetry?) -> PushRequest? {
        guard let req = config.pullRequest(), let t = telemetry else { return nil }
        // 校验已排除 ? & #；数字及布尔都由枚举生成，异常用量截断避免畸形 URL 或虚假的长时长。
        let short = min(max(0, t.shortSeconds), 24 * 3600)
        let game = min(max(0, t.gameSeconds), 24 * 3600)
        let qo = min(t.otherLimitSeconds, 24 * 3600)
        let qg = min(t.gameLimitSeconds, 24 * 3600)
        var comps = URLComponents(url: req.url, resolvingAgainstBaseURL: false)
        let currentQuery = comps?.percentEncodedQuery ?? ""
        comps?.percentEncodedQuery = currentQuery + "&short=\(short)&game=\(game)&qo=\(qo)&qg=\(qg)&source=ios-bridge"
        guard let url = comps?.url else { return nil }
        return PushRequest(url: url, method: req.method, headers: req.headers, body: req.body)
    }
    public func ack(_ config: RemoteServerConfig, command: String) -> PushRequest? {
        guard let valid = RemoteCommandPolicy.normalize(command) else { return nil }
        // 仅 Pi 识别该后缀。搭配同一 Pi 时安卓请求独立 token，iOS 的 token 不同，不会互相消费确认。
        let iosToken = config.token + "_ios"
        return RemoteServerConfig(base: config.baseURL.absoluteString, token: iosToken)?.ackRequest(command: valid)
    }
    /// 受控手机返回短期授权令牌与一次性随机路径；不把安卓长期 token 写入 iPhone，也不自行探测地址。
    public static func companionOffers(_ data: Data) -> (host: String, port: Int, password: String, pickupsPath: String, ackPath: String)? {
        let allowed = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let port = (obj["port"] as? NSNumber)?.intValue, (1024...65535).contains(port),
              let pass = obj["pair_secret"] as? String, pass.count >= 24,
              let host = obj["host"] as? String, !host.isEmpty, host.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x2E }),
              let p = obj["pickups_path"] as? String, let a = obj["ack_path"] as? String,
              !p.isEmpty, !a.isEmpty, p.utf8.allSatisfy({ allowed.utf8.contains($0) }), a.utf8.allSatisfy({ allowed.utf8.contains($0) }),
              let live = obj["remaining_seconds"] as? NSNumber, live.doubleValue > 0
        else { return nil }
        return (host, port, pass, p, a)
    }

    /// 收到安卓桥接图形化画面/用量/状态；不存在真实用量时返回 nil，不用 0 伪装正常。
    public static func decodeBridgeStatus(_ data: Data) -> (GuardCompanionStatus, Telemetry?)? {
        guard let resp = try? JSONDecoder().decode(GuardCompanionResponse.self, from: data) else { return nil }
        return (resp.state, resp.telemetry)
    }
}

/// Pi `/pull` / `/ack` 线上协议（与 Android 相同，token 不作为日志内容）。
public struct RemoteServerConfig: Equatable, Sendable {
    public let baseURL: URL
    public let token: String
    public init?(base: String, token: String) {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        var s = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        guard !s.isEmpty, !t.isEmpty, s.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }),
              t.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F && $0 != 0x26 && $0 != 0x3F && $0 != 0x23 }),
              let u = URL(string: s), let scheme = u.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = u.host, !host.isEmpty, (u.port ?? 1) > 0, u.user == nil, u.password == nil, u.query == nil, u.fragment == nil
        else { return nil }
        self.baseURL = u; self.token = t
    }
    private func url(_ endpoint: String, query: String) -> URL? {
        let combined = baseURL.absoluteString + "/" + endpoint + "?token=" + token + query
        return URL(string: combined)
    }
    /// 纯请求描述，不进行网络 IO；与三通道推送载荷构造同样留给 iOS 侧 URLSession 发送。
    public func pullRequest() -> PushRequest? {
        guard let url = url("pull", query: "") else { return nil }
        return PushRequest(url: url, method: "GET")
    }
    public func ackRequest(command: String) -> PushRequest? {
        guard let url = url("ack", query: "&cmd=" + command) else { return nil }
        return PushRequest(url: url, method: "POST", headers: ["Content-Type": "text/plain; charset=utf-8"], body: Data())
    }
}


/// 安卓桥接巡边状态，仅展示受控手机实际上报，不推断 iOS 的用量。
public struct GuardCompanionStatus: Codable, Equatable, Sendable {
    public var online = false
    public var lastPoll = ""
    public var vpnEnabled = false
    public var screenshot = ""
    public var connectedToPi = false
    public init() {}
}

public struct GuardCompanionResponse: Codable, Equatable, Sendable {
    public var state: GuardCompanionStatus = GuardCompanionStatus()
    public var telemetry: GuardCompanionBridge.Telemetry? = nil
    public var ackRequired: Bool = false
    public var ackCommand: String? = nil
    public init() {}
}

public enum RemoteCommandPolicy {
    /// 只识别 Android 同一组命令；未知回执不得覆盖安卓尚未执行的合法待办。
    public static func normalize(_ raw: String) -> String? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "youtube_block", "video_block": return "youtube_block"
        case "game_block": return "game_block"
        case "unlock": return "unlock"
        default: return nil
        }
    }

    /// (接收时间, 指令) 均须保留，且相同字段的响应不能清掉新一次点击。
    public static func decodePull(_ data: Data) -> (cmd: String, ts: Int)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ts = (obj["ts"] as? NSNumber)?.intValue, ts > 0 else { return nil }
        if obj["cmd"] is NSNull { return ("", ts) }
        guard let raw = obj["cmd"] as? String, let cmd = normalize(raw) else { return nil }
        return (cmd, ts)
    }
}

public struct CommandLease: Codable, Equatable, Sendable {
    public enum State: Equatable, Sendable { case idle, waiting, blocked }
    public var pending: String?
    public var ts: Int
    public var processedKey: String
    public var ackRequired: Bool
    public var retryCount: Int
    public var status: State { retryCount >= 3 ? .blocked : (pending == nil ? .idle : .waiting) }
    public init(pending: String? = nil, ts: Int = 0, processed: String = "", ackRequired: Bool = false) {
        self.pending = pending; self.ts = ts; self.processedKey = processed; self.ackRequired = ackRequired; retryCount = 0
    }
    public mutating func receive(cmd: String, ts: Int) -> Bool {
        let key = "\(ts)|\(cmd)"
        guard !cmd.isEmpty, ts > 0, key != processedKey, cmd != pending || ts != self.ts else { return false }
        guard status != .blocked, ts >= self.ts else { return false }
        self.pending = cmd; self.ts = ts; ackRequired = false; retryCount = 0
        return true
    }
    public mutating func markProcessed() {
        guard let p = pending else { return }
        processedKey = "\(ts)|\(p)"; ackRequired = true; retryCount = 0
    }
    public mutating func acked() {
        ackRequired = false; pending = nil; ts = 0; retryCount = 0
    }
    public mutating func failed() { retryCount += 1 }
    public mutating func clearFailed(pendingRaw: String, ts: Int) {
        guard status == .blocked, self.pending == RemoteCommandPolicy.normalize(pendingRaw), self.ts == ts else { return }
        acked()
    }
}
