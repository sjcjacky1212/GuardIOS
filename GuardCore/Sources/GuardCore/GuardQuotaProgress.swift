import Foundation

/// 共用池的状态证据。短视频阈值只有一个“到额”回调，不是精确秒数。两来源各自到额再取并集，禁止 30+30。
public struct GuardQuotaProgress: Codable, Equatable, Sendable {
    public var date: String
    public var shortVideoReachedAtLimit: Int = 0
    public var finderReachedAtLimit: Int = 0
    public var gamesReachedAtLimit: Int = 0
    public init(day: String) { date = day }
    public static func decode(_ data: Data?) -> GuardQuotaProgress {
        guard let data, let p = try? JSONDecoder().decode(Self.self, from: data), !p.date.isEmpty else {
            let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.dateFormat = "yyyy-MM-dd"
            return GuardQuotaProgress(day: d.string(from: Date()))
        }
        return p
    }
    public func encoded() -> Data? { try? JSONEncoder().encode(self) }
    public mutating func rollDay(_ day: String) { if date != day { self = GuardQuotaProgress(day: day) } }
    public func pool(limit: Int, date: String, shortEstimate: Int, finderMinutes: Int) -> PoolQuota {
        guard date == self.date else { return PoolQuota(limitMinutes: limit, usedMinutes: 0) }
        let used = PoolQuota.display(minutes: shortEstimate + max(0, finderMinutes), limit: limit)
        return PoolQuota(limitMinutes: limit, usedMinutes: used, reachedInSource: shortVideoReachedAtLimit > 0, minimumExceeded: finderReachedAtLimit > 0 ? finderReachedAtLimit : nil)
    }
    public func poolUsed(limit: Int, date: String, shortEstimate: Int, finderMinutes: Int) -> Int {
        let p = pool(limit: limit, date: date, shortEstimate: shortEstimate, finderMinutes: finderMinutes)
        // 确认到额但分钟账还没同步时展示至少到额度，不重复增加上限。
        return p.automaticExceeded && limit > 0 ? max(p.usedMinutes, limit) : p.usedMinutes
    }
    /// App 收到新账本是否还需要采用文件值。返回 false 则不得再覆盖较新的实时快照。
    public func shouldAdopt(file: Int, remembered: Int, limit: Int) -> Bool {
        if limit <= 0 { return file != remembered }
        let watermark = min(max(0, limit), max(remembered, shortVideoReachedAtLimit, finderReachedAtLimit))
        return file > remembered && file > watermark
    }
}
