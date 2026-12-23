import XCTest
@testable import GuardCore

final class QuotaEngineTests: XCTestCase {
    func testStateMachine80And100() {
        let e = QuotaEngine(limitMinutes: 40)
        XCTAssertEqual(e.state(usedMinutes: 0), .normal)
        XCTAssertEqual(e.state(usedMinutes: 31), .normal)
        XCTAssertEqual(e.state(usedMinutes: 32), .warning)
        XCTAssertEqual(e.state(usedMinutes: 39), .warning)
        XCTAssertEqual(e.state(usedMinutes: 40), .exceeded)
        XCTAssertEqual(e.state(usedMinutes: 100), .exceeded)
    }

    func testZeroLimitIsUnlimited() {
        let e = QuotaEngine(limitMinutes: 0)
        XCTAssertEqual(e.state(usedMinutes: 999), .normal)
        XCTAssertNil(e.warningMinutes)
    }

    func testSecondsStateMatchesAndroid() {
        XCTAssertEqual(QuotaEngine.state(usedSeconds: 2399, limitSeconds: 2400), .warning)
        XCTAssertEqual(QuotaEngine.state(usedSeconds: 2400, limitSeconds: 2400), .exceeded)
        XCTAssertEqual(QuotaEngine.state(usedSeconds: 1919, limitSeconds: 2400), .normal)
        XCTAssertEqual(QuotaEngine.state(usedSeconds: 1920, limitSeconds: 2400), .warning)
        XCTAssertEqual(QuotaEngine.state(usedSeconds: 10, limitSeconds: 0), .normal)
    }

    func testLedgerNotifyEscalation() {
        var l = DailyQuotaLedger(date: "2026-12-16", limits: [.shortVideo: 40, .games: 60, .finder: 20])
        XCTAssertTrue(l.update(category: .shortVideo, used: 10).isEmpty)
        let w = l.update(category: .shortVideo, used: 32)
        XCTAssertEqual(w.count, 1); XCTAssertEqual(w[0].0, .shortVideo); XCTAssertEqual(w[0].1, .warning)
        XCTAssertTrue(l.update(category: .shortVideo, used: 35).isEmpty)  // 已警告不再重复
        let e = l.update(category: .shortVideo, used: 40)
        XCTAssertEqual(e.count, 1); XCTAssertEqual(e[0].1, .exceeded)
        XCTAssertEqual(l.exceedCount, 1)
        XCTAssertTrue(l.update(category: .shortVideo, used: 41).isEmpty)
        XCTAssertEqual(l.exceedCount, 1)
        // 游戏独立
        XCTAssertEqual(l.state(.games), .normal)
        XCTAssertEqual(l.level(.shortVideo), 2)
    }

    /// 2026-12-22 Android 版改为「其他共用 35 分钟 + 游戏 20 分钟」；iOS 保留三本设备侧账本，
    /// 并在 GuardCore 增加 sharedOther 汇总类别（rawValue other_shared）供 UI 合并展示。
    func testSharedOtherCategorySupportsPoolThresholds() {
        var l = DailyQuotaLedger(date: "2026-12-22", limits: [.sharedOther: 35, .games: 20])
        // 35*80% = 28 分钟预警；34 分钟仍未到额；35 分钟到额。
        XCTAssertTrue(l.update(category: .sharedOther, used: 27).isEmpty)
        let w = l.update(category: .sharedOther, used: 28)
        XCTAssertEqual(w.count, 1)
        XCTAssertEqual(w.first?.0, .sharedOther)
        XCTAssertEqual(w.first?.1, .warning)
        XCTAssertTrue(l.update(category: .sharedOther, used: 34).isEmpty)
        let e = l.update(category: .sharedOther, used: 35)
        XCTAssertEqual(e.first?.1, .exceeded)
        XCTAssertEqual(l.exceedCount, 1)
        // 游戏仍是独立 20 分钟账
        XCTAssertTrue(l.update(category: .games, used: 15).isEmpty)
        let gw = l.update(category: .games, used: 16)
        XCTAssertEqual(gw.first?.1, .warning)
        XCTAssertEqual(l.update(category: .games, used: 20).first?.1, .exceeded)
        XCTAssertEqual(l.exceedCount, 2)
    }

    func testLedgerDayReset() {
        var l = DailyQuotaLedger(date: "2026-12-15", limits: [.shortVideo: 15], usedMinutes: [.shortVideo: 15])
        _ = l.update(category: .shortVideo, used: 15)
        let same = l.resetIfNeeded(date: "2026-12-15")
        XCTAssertEqual(same.used(.shortVideo), 15)
        let next = l.resetIfNeeded(date: "2026-12-16")
        XCTAssertEqual(next.date, "2026-12-16")
        XCTAssertEqual(next.used(.shortVideo), 0)
        XCTAssertEqual(next.limit(.shortVideo), 15)
        XCTAssertEqual(next.level(.shortVideo), 0)
        XCTAssertEqual(next.exceedCount, 0)
    }

    func testDayKeyAndDST() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        // 2026-12-16 00:30 +08 = 2026-12-15 16:30 UTC
        let d = Date(timeIntervalSince1970: 1_797_352_200)  // 计算见下：2026-12-16T00:30:00+08:00
        let key = DayKey.string(from: d, calendar: cal)
        XCTAssertEqual(key, "2026-12-16")
        XCTAssertNotEqual(DayKey.string(from: d, calendar: Calendar(identifier: .gregorian).withUTC()), key)
        // 跨日边界：本地 23:59:59 与次日 00:00:00
        let midnight = cal.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 0, minute: 0, second: 0))!
        XCTAssertEqual(DayKey.string(from: midnight.addingTimeInterval(-1), calendar: cal), "2026-12-15")
        XCTAssertEqual(DayKey.string(from: midnight, calendar: cal), "2026-12-16")
        // 美国东部 DST 拨快日（2026-03-08 02:00 → 03:00）：当地 01:30 与 03:30 同属一天
        var ny = Calendar(identifier: .gregorian); ny.timeZone = TimeZone(identifier: "America/New_York")!
        let before = ny.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 1, minute: 30))!
        let after = ny.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 3, minute: 30))!
        XCTAssertEqual(DayKey.string(from: before, calendar: ny), "2026-03-08")
        XCTAssertEqual(DayKey.string(from: after, calendar: ny), "2026-03-08")
        XCTAssertEqual(after.timeIntervalSince(before), 3600, accuracy: 1) // 实际只过 1 小时
        // 起始/结束时刻
        let start = DayKey.startOfDay(for: before, calendar: ny)!
        let end = DayKey.nextMidnight(after: before, calendar: ny)!
        XCTAssertEqual(DayKey.string(from: start, calendar: ny), "2026-03-08")
        XCTAssertEqual(DayKey.string(from: end, calendar: ny), "2026-03-09")
    }
}

extension Calendar {
    func withUTC() -> Calendar { var c = self; c.timeZone = TimeZone(identifier: "UTC")!; return c }
}
