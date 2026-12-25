import Foundation
import CoreFoundation

// MARK: - 账本模型（存于 App Group key: "ledger"）

/// 视频号（网络侧）日账：由 Tunnel 扩展写入，主 App 只读展示。
struct FinderLedger: Codable, Equatable, Sendable {
    var date: String = ""
    var minutes: Int = 0
    var bytes: Int = 0
    /// "meter" 只计量 / "block" 超额丢包（SharedKeys.ruleMode*）。
    var thresholdMode: String = SharedKeys.ruleModeMeter
    /// 最近更新时间（unix 秒）。
    var lastUpdated: Double = 0
    /// 有当分钟桶命中时的实时指示（+1 与分钟账同口径，不累计相加）。
    var currentActiveMinutes: Int? = nil

    static func empty() -> FinderLedger { FinderLedger() }
}

/// 每日账本：短视频/游戏为 DeviceActivity 阈值事件状态（分钟数按额度估算），视频号为隧道字节计量。
/// 所有字段都带默认值解码：扩展写入时缺少某些键也能读回。
struct DailyLedger: Codable, Equatable, Sendable {
    var date: String = ""
    var shortVideoMinutes: Int = 0
    var gamesMinutes: Int = 0
    var finder: FinderLedger = FinderLedger()
    var shortVideoLimitMinutes: Int = SharedKeys.quotaShortMinutesDefault
    var gamesLimitMinutes: Int = SharedKeys.quotaGamesMinutesDefault
    var finderLimitMinutes: Int = SharedKeys.quotaFinderMinutesDefault
    /// 记录该账本时的隧道开关（用于说明视频号账是否新鲜）。
    var tunnelEnabledForFinder: Bool = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = try c.decodeIfPresent(String.self, forKey: .date) ?? ""
        shortVideoMinutes = try c.decodeIfPresent(Int.self, forKey: .shortVideoMinutes) ?? 0
        gamesMinutes = try c.decodeIfPresent(Int.self, forKey: .gamesMinutes) ?? 0
        finder = try c.decodeIfPresent(FinderLedger.self, forKey: .finder) ?? FinderLedger()
        shortVideoLimitMinutes = try c.decodeIfPresent(Int.self, forKey: .shortVideoLimitMinutes) ?? SharedKeys.quotaShortMinutesDefault
        gamesLimitMinutes = try c.decodeIfPresent(Int.self, forKey: .gamesLimitMinutes) ?? SharedKeys.quotaGamesMinutesDefault
        finderLimitMinutes = try c.decodeIfPresent(Int.self, forKey: .finderLimitMinutes) ?? SharedKeys.quotaFinderMinutesDefault
        tunnelEnabledForFinder = try c.decodeIfPresent(Bool.self, forKey: .tunnelEnabledForFinder) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case date, shortVideoMinutes, gamesMinutes, finder
        case shortVideoLimitMinutes, gamesLimitMinutes, finderLimitMinutes, tunnelEnabledForFinder
    }

    static func empty() -> DailyLedger { DailyLedger() }
}

// MARK: - 最近事件（存于 App Group key: "events"，JSON 数组，新的在前）

/// 阈值/视频号事件记录；Monitor 扩展在回调里追加，主 App 只读展示。
struct LedgerEvent: Codable, Equatable, Identifiable, Sendable {
    var id: String = UUID().uuidString
    /// 日期键 yyyy-MM-dd。
    var date: String = ""
    /// 事件发生时间（unix 秒）。
    var timestamp: Double = 0
    /// "shortVideo" / "games" / "finder"
    var category: String = ""
    /// "warning"（80%）/ "exceeded"（100%）
    var level: String = ""
    var message: String = ""

    init() {}

    init(id: String = UUID().uuidString,
         date: String,
         timestamp: Double = Date().timeIntervalSince1970,
         category: String,
         level: String,
         message: String) {
        self.id = id
        self.date = date
        self.timestamp = timestamp
        self.category = category
        self.level = level
        self.message = message
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        date = try c.decodeIfPresent(String.self, forKey: .date) ?? ""
        timestamp = try c.decodeIfPresent(Double.self, forKey: .timestamp) ?? 0
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
        level = try c.decodeIfPresent(String.self, forKey: .level) ?? ""
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
    }

    /// 中文类别名。
    var categoryTitle: String {
        switch category {
        case "shortVideo": return "短视频"
        case "games": return "游戏"
        case "finder": return "视频号"
        case "sharedOther", "other_shared": return "其他共用"
        default: return category
        }
    }

    var levelTitle: String {
        switch level {
        case "warning": return "80% 预警"
        case "exceeded": return "额度耗尽"
        default: return level
        }
    }
}

/// 待发推送队列项（Monitor / Tunnel 写入，Tunnel 发送）。
struct PendingPush: Codable, Equatable, Sendable {
    var title: String = ""
    var body: String = ""
    /// 入队时间（unix 秒）。
    var at: Double = 0
}

/// Monitor 阈值日志项。
struct ThresholdLogEntry: Codable, Equatable, Sendable {
    /// 事件名，可能带 ".warning" 后缀。
    var event: String = ""
    var at: Double = 0
    var date: String = ""
}

// MARK: - 账本仓库

/// 读写 App Group 里的每日账本与最近事件，并在写入后发跨进程通知。
/// 约定与扩展一致：JSON 使用默认编码策略（ISO 日期字段为字符串 yyyy-MM-dd）。
final class LedgerStore {
    static let shared = LedgerStore(store: .shared)

    /// 跨进程通知名：账本/事件变更（Monitor、Tunnel 在写入后同样 postNotify）。
    static let ledgerDidChangeName = Notification.Name("GuardLedgerDidChange")
    static let eventDidChangeName = Notification.Name("GuardLedgerEventDidChange")
    /// 主 App 修改隧道期望开关后广播（隧道扩展可监听 userInfo["enabled"] 或直接读 App Group）。
    static let tunnelEnabledDidChangeName = Notification.Name("GuardTunnelEnabledDidChange")
    /// 各来源到额/改额后的监管状态更新。该事件只读 App Group，不涉及网络。
    static let quotaProgressDidChangeName = Notification.Name("GuardQuotaProgressDidChange")

    static let maxEvents = 100

    private let store: AppGroupStore

    init(store: AppGroupStore) {
        self.store = store
    }

    // MARK: 日期键

    /// 当前设备时区的日期键 yyyy-MM-dd。
    static func todayKey(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = GuardFormat.dateFormat
        return formatter.string(from: date)
    }

    // MARK: 账本

    /// 读取今日账本；App Group 里的日期不是今天时，返回清零后的今日账本（限额沿用当前配置）。
    func loadTodayLedger() -> DailyLedger {
        let today = LedgerStore.todayKey()
        guard var ledger = store.decode(DailyLedger.self, forKey: SharedKeys.ledger) else {
            var fresh = DailyLedger()
            fresh.date = today
            fresh.finder.date = today
            return fresh
        }
        if ledger.date != today {
            ledger.date = today
            ledger.shortVideoMinutes = 0
            ledger.gamesMinutes = 0
        }
        if ledger.finder.date != today {
            ledger.finder = FinderLedger(date: today)
        }
        return ledger
    }

    /// 保存账本并通知 UI 刷新。
    func save(_ ledger: DailyLedger, notify: Bool = true) {
        store.encode(ledger, forKey: SharedKeys.ledger)
        if notify {
            LedgerStore.postNotify(LedgerStore.ledgerDidChangeName)
        }
    }

    // MARK: 事件

    /// 读取最近事件（新的在前）。先尝试 JSON 数组格式；兼容 NDJSON（每行一条对象）。
    func loadEvents(limit: Int = LedgerStore.maxEvents) -> [LedgerEvent] {
        guard let data = store.data(forKey: SharedKeys.events) else { return [] }
        let decoder = JSONDecoder()
        if let list = try? decoder.decode([LedgerEvent].self, from: data) {
            return Array(list.prefix(limit))
        }
        // NDJSON 兼容：扩展若按行追加 JSON 对象。
        if let text = String(data: data, encoding: .utf8) {
            var result: [LedgerEvent] = []
            for line in text.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty,
                      let itemData = trimmed.data(using: .utf8),
                      let e = try? decoder.decode(LedgerEvent.self, from: itemData) else { continue }
                result.append(e)
                if result.count >= limit { break }
            }
            return result
        }
        return []
    }

    /// 追加一条事件（插到最前，最多保留 maxEvents 条）并通知。
    @discardableResult
    func appendEvent(_ event: LedgerEvent) -> [LedgerEvent] {
        var list = loadEvents(limit: LedgerStore.maxEvents)
        list.insert(event, at: 0)
        if list.count > LedgerStore.maxEvents {
            list = Array(list.prefix(LedgerStore.maxEvents))
        }
        if let data = try? JSONEncoder().encode(list) {
            store.setData(data, forKey: SharedKeys.events)
        }
        LedgerStore.postNotify(LedgerStore.eventDidChangeName)
        return list
    }

    func clearEvents() {
        store.remove(forKey: SharedKeys.events)
        LedgerStore.postNotify(LedgerStore.eventDidChangeName)
    }

    // MARK: 扩展侧队列（只读 / 清空）

    /// 读取 Monitor/Tunnel 待发推送队列（[PendingPush]），由 Tunnel 进程负责发送并删除。
    func loadPendingPushes() -> [PendingPush] {
        guard let data = store.data(forKey: SharedKeys.pendingPushes),
              let list = try? JSONDecoder().decode([PendingPush].self, from: data) else {
            return []
        }
        return list
    }

    func clearPendingPushes() {
        store.remove(forKey: SharedKeys.pendingPushes)
    }

    /// 读取 Monitor 阈值日志（[ThresholdLogEntry]，追加顺序）。
    func loadThresholdLog() -> [ThresholdLogEntry] {
        guard let data = store.data(forKey: SharedKeys.thresholdEvents),
              let list = try? JSONDecoder().decode([ThresholdLogEntry].self, from: data) else {
            return []
        }
        return list
    }

    // MARK: 跨进程通知

    /// Darwin 通知在 App 与各扩展之间广播（无需 App 正在前台）。
    static func darwinNotify(_ name: Notification.Name) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(rawValue: name.rawValue as CFString),
                                             nil, nil, true)
    }

    /// 先发本进程的 NotificationCenter（让 @Published 立即刷新），再发 Darwin 通知。
    static func postNotify(_ name: Notification.Name) {
        NotificationCenter.default.post(name: name, object: nil)
        darwinNotify(name)
    }
}
