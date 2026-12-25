import Foundation

/// 配额类别（与 Android 版 Categories.kt / QuotaEngine 对齐）。
/// - Android 2026-12-25 起：短视频/视频号/小红书/快手/斗鱼共用 `sharedOther` 30 分钟，游戏独立 30 分钟。
/// - iOS 因无法逐 App 精确计量，保留 `shortVideo` 与 `finder` 账本；二者只记各自的分项，到额由一个总池判定，绝不能把分项直接相加（到额时是估算值）。

/// 设备端共享配额的默认值（分钟）。SwiftPM、主 App、Monitor、Tunnel 使用同一来源；0 = 不限。
public enum GuardQuotaDefaults {
    public static let sharedOtherMinutes = 30
    public static let gamesMinutes = 30
}

/// 生成默认账本；只在没有历史运行数据时由主 App 写入。旧用户的自定义额度不迁移。
public enum GuardQuotaStore {
    public static let versionKey = "guard_quota_schema"
    public static let versionValue = "2026-12-25"
    /// 首次安装（四把额度键都没有、只是本地默认或读取默认）：才启用 30/30。
    public static func prepareLegacyDefaults(existingKeys: Set<String>, short: Int, finder: Int) -> Bool {
        guard !existingKeys.contains(versionKey) else { return false }
        let hasQuota = !existingKeys.isDisjoint(with: ["quota_other_minutes", "quota_short_minutes", "quota_games_minutes", "quota_finder_minutes"])
        return !hasQuota && (short == 35 || short == 40) && finder == 35
    }
}
public enum QuotaCategory: String, Codable, CaseIterable, Sendable {
    case shortVideo = "short_video"
    case games
    case finder
    /// 共用池（UI/汇总用，rawValue 与 Android 的 `other_shared` 对齐）。
    case sharedOther = "other_shared"
}

/// 配额状态机：normal < 80% ≤ warning < 100% ≤ exceeded。
public enum QuotaState: String, Codable, Equatable, Sendable {
    case normal
    case warning
    case exceeded
}

/// 单个账本的配额引擎（纯逻辑，无时钟依赖）。
/// - limitMinutes ≤ 0 表示「不限」，任何用量都是 .normal。
public struct QuotaEngine: Equatable, Sendable {
    public let limitMinutes: Int

    public init(limitMinutes: Int) {
        self.limitMinutes = limitMinutes
    }

    public func state(usedMinutes: Int) -> QuotaState {
        guard limitMinutes > 0 else { return .normal }
        if usedMinutes >= limitMinutes { return .exceeded }
        if usedMinutes >= limitMinutes * 4 / 5 { return .warning }
        return .normal
    }

    /// 80% 阈值（向下取整；上限限 ≤ 0 时为 nil）。Android 版是 usedSec * 5 >= limitSec * 4，
    /// 在需要精确到秒的比较时使用 `isWarning(usedSeconds:limitSeconds:)`。
    public var warningMinutes: Int? {
        guard limitMinutes > 0 else { return nil }
        return limitMinutes * 4 / 5
    }

    /// 秒粒度的状态判定（与 Android 版 `usedSec * 5 >= limitSec * 4` 等价的整数运算，避免溢出用 Int64）。
    public static func state(usedSeconds: Int64, limitSeconds: Int64) -> QuotaState {
        guard limitSeconds > 0 else { return .normal }
        if usedSeconds >= limitSeconds { return .exceeded }
        if usedSeconds * 5 >= limitSeconds * 4 { return .warning }
        return .normal
    }
}

/// 每日配额账本（日期为键，跨日自动重置）：各类账本 + 每类的已通知等级。
public struct DailyQuotaLedger: Codable, Equatable, Sendable {
    public static let categories = QuotaCategory.allCases

    public var date: String
    public var limits: [String: Int]
    public var usedMinutes: [String: Int]
    public var notifiedLevel: [String: Int]
    public var exceedCount: Int

    public init(date: String, limits: [QuotaCategory: Int], usedMinutes: [QuotaCategory: Int] = [:]) {
        self.date = date
        self.limits = Dictionary(uniqueKeysWithValues: limits.map { ($0.key.rawValue, $0.value) })
        self.usedMinutes = Dictionary(uniqueKeysWithValues: usedMinutes.map { ($0.key.rawValue, $0.value) })
        self.notifiedLevel = [:]
        self.exceedCount = 0
    }

    public func limit(_ category: QuotaCategory) -> Int { limits[category.rawValue] ?? 0 }
    public func used(_ category: QuotaCategory) -> Int { usedMinutes[category.rawValue] ?? 0 }
    public func level(_ category: QuotaCategory) -> Int { notifiedLevel[category.rawValue] ?? 0 }

    public func state(_ category: QuotaCategory) -> QuotaState {
        QuotaEngine(limitMinutes: limit(category)).state(usedMinutes: used(category))
    }

    /// 记录最新用量；返回本次需要升级通知的 (类别, 新状态)，未升级则空数组。
    /// 语义与 Android QuotaEngine.checkAndNotify 对齐：notified_level 只会升不会降；
    /// 升级到 exceeded 时 exceedCount 加一（每个账本每日最多加一次）。
    public mutating func update(category: QuotaCategory, used: Int) -> [(QuotaCategory, QuotaState)] {
        usedMinutes[category.rawValue] = used
        let nowState = state(category)
        let nowLevel = nowState == .exceeded ? 2 : (nowState == .warning ? 1 : 0)
        let oldLevel = notifiedLevel[category.rawValue] ?? 0
        guard nowLevel > oldLevel else { return [] }
        notifiedLevel[category.rawValue] = nowLevel
        if nowLevel == 2 { exceedCount += 1 }
        return [(category, nowState)]
    }

    /// 若日期变化则重置所有账本（返回新账本）。
    public func resetIfNeeded(date: String) -> DailyQuotaLedger {
        guard self.date != date else { return self }
        var fresh = DailyQuotaLedger(date: date, limits: [:])
        fresh.limits = limits
        return fresh
    }
}

/// 用本地日历计算「今天」的 yyyy-MM-dd 键（时区/DST 交给 Calendar，避免手写偏移）。
public enum DayKey {
    public static func string(from date: Date, calendar: Calendar = Calendar.current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// 指定日期在时区内的 00:00（返回 nil 当该日 00:00 不存在，如某些 DST 拨快地区）。
    public static func startOfDay(for date: Date, calendar: Calendar = Calendar.current) -> Date? {
        calendar.dateInterval(of: .day, for: date)?.start
    }

    public static func nextMidnight(after date: Date, calendar: Calendar = Calendar.current) -> Date? {
        calendar.dateInterval(of: .day, for: date)?.end
    }
}
