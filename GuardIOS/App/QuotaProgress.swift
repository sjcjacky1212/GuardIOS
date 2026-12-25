import Foundation
import GuardCore

/// App 侧的账本估算（依赖 App 的 DailyLedger 类型），Docstring 同 GuardCore 的 GuardQuotaProgress。
extension GuardQuotaProgress {
    func shortVideoEstimate(_ ledger: DailyLedger) -> Int {
        guard ledger.date == date else { return 0 }
        return max(0, min(ledger.shortVideoMinutes, max(0, ledger.shortVideoLimitMinutes)))
    }
    func gamesEstimate(_ ledger: DailyLedger) -> Int {
        guard ledger.date == date else { return 0 }
        return max(0, min(ledger.gamesMinutes, max(0, ledger.gamesLimitMinutes)))
    }
    /// 主 App 与 Tunnel 同一口径：已结算的分项分钟 + 当前视频号桶按估值计入；不用两块共同到额相加。
    func finderEstimate(_ ledger: DailyLedger) -> Int {
        guard ledger.date == date else { return 0 }
        var m = ledger.finder.minutes
        if let active = ledger.finder.currentActiveMinutes, active > 0 { m += 1 }
        return max(0, min(m, max(0, ledger.finderLimitMinutes)))
    }
}
