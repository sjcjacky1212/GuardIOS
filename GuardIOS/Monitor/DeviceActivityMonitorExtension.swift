// DeviceActivityMonitorExtension.swift
// GuardApp-iOS — DeviceActivityMonitor 扩展（iOS 16+，盲写，API 见 docs/API_NOTES.md §1–§3）
//
// 职责：
//   1) intervalDidStart(for:)              → 清除全部 Shield（默认 store + named store），写 last_interval_start，
//      并把“今日账本”清零（保留 Tunnel 写入的视频号字段）；
//   2) eventDidReachThreshold(_:activity:) → 上锁（shortVideo→apps / games→categories）、写 threshold_events 日志、
//      账本与 events 事件、本地通知（同一天同一事件只发一次）、写入 pending_pushes（由 Tunnel 常驻进程发送）；
//   3) eventWillReachThresholdWarning      → 80% 预警本地通知 + pending_pushes + events 事件；
//   4) intervalDidEnd(for:)                → 只记录 last_interval_end。
//
// 约束：扩展生命周期短、内存受限——全部同步代码、无 async/await、不在扩展里发网络请求（远程推送交给 Tunnel）。
// 不 import SwiftUI。账本 key / JSON 结构与主 App 的 FinderModels.swift / LedgerStore.swift 保持一致，
// 这里用本地常量重复一份，不依赖 GuardCore 的账本类型（GuardCore 仅用 QuotaEngine 做限额兜底）。

import FamilyControls
import DeviceActivity
import ManagedSettings
import UserNotifications
import Foundation
import CoreFoundation
import GuardCore

final class DeviceActivityMonitorExtension: DeviceActivityMonitor {

    // MARK: - 常量（与主 App SharedKeys / GuardFormat 保持一致）

    private enum Keys {
        static let selection = "selection"
        static let quotaShortMinutes = "quota_short_minutes"
        static let quotaGamesMinutes = "quota_games_minutes"
        static let quotaFinderMinutes = "quota_finder_minutes"
        static let quotaOtherMinutes = "quota_other_minutes"
        static let quotaShortMinutesDefault = GuardQuotaDefaults.sharedOtherMinutes
        static let quotaGamesMinutesDefault = GuardQuotaDefaults.gamesMinutes
        static let quotaFinderMinutesDefault = GuardQuotaDefaults.sharedOtherMinutes
        static let ledger = "ledger"
        static let events = "events"
        static let pendingPushes = "pending_pushes"
        static let ruleMode = "rule_mode"
        static let ruleModeMeter = "meter"
        static let tunnelEnabled = "tunnel_enabled"
        // 扩展自有键
        static let lastIntervalStart = "last_interval_start"
        static let lastIntervalEnd = "last_interval_end"
        static let thresholdEvents = "threshold_events"
        static let notifiedPrefix = "notified_"
        /// 共用池状态证据（guard_quota_progress；与主 App SharedKeys.quotaProgress 一致）。
        static let quotaProgress = "guard_quota_progress"
    }

    private static let appGroup = "group.com.sjcj.guard"
    private static let eventShortVideo = "shortVideo"
    private static let eventGames = "games"
    private static let maxThresholdLog = 200
    private static let maxEvents = 100
    private static let maxPendingPushes = 30

    /// 每次新建（DateFormatter 非线程安全；串行队列也保证不会并发使用，见 `workQueue`）。
    private static func todayString(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    // MARK: - App Group

    /// App Group 读写统一走这里；suiteName 打开失败（entitlements 未生效）时降级 standard，不崩溃。
    /// 用 static let（UserDefaults 本身线程安全；避免 lazy var 在多线程/扩展重建时的竞态）。
    private static let defaults: UserDefaults = UserDefaults(suiteName: appGroup) ?? UserDefaults.standard

    /// 所有回调的 work 都在这个串行队列上执行，保证对 App Group 的「读-改-写」不会交错
    /// （DeviceActivity 可能在多个线程上同时回调；extension 也可能被系统在短时间内重建）。
    private static let workQueue = DispatchQueue(label: "com.sjcj.guard.monitor.work")

    /// ManagedSettings 本扩展用到的 store：默认 store + 与主 App 约定的 named store（"guard"）。
    private var stores: [ManagedSettingsStore] {
        [ManagedSettingsStore(), ManagedSettingsStore(named: .init("guard"))]
    }

    /// 实例访问器（沿用旧名）。
    private var defaults: UserDefaults { Self.defaults }

    // MARK: - DeviceActivityMonitor 回调

    // 回调内用 workQueue.sync 串行执行 work，且在回调返回前完成：
    // 若用 async 投递后立即返回，系统可能在 work 跑完前挂起/结束扩展进程（扩展生命周期规则），
    // 导致 Shield/日志/通知丢失。sync 不会死锁：回调在系统线程，不在 workQueue 上。

    override func intervalDidStart(for activity: DeviceActivityName) {
        Self.workQueue.sync { [weak self] in
            if activity.rawValue != "daily" {
                self?.applyShields(now: Date(), rollDay: true, allowRelease: true, attempt: true)
                return
            }
            self?.handleIntervalDidStart()
        }
    }

    private func handleIntervalDidStart() {
        let now = Date()
        // 跨日先重新裁决（保留当天的远程强制屏蔽），再同步 shields，避免先清屏造成跨日空窗。
        applyShields(now: now, rollDay: true, attempt: true)
        let d = defaults
        d.set(now, forKey: Keys.lastIntervalStart)
        let today = Self.todayString(now)
        if !d.bool(forKey: GuardSharedKeys.remoteCompanion) {
            var progress = GuardQuotaProgress.decode(d.data(forKey: Keys.quotaProgress))
            if progress.date != today { progress = GuardQuotaProgress(day: today) }
            // 新一天先后顺序：日替先写空进度，等监控和 Tunnel 的真实事件出现后再判到额。
            if let data = try? JSONEncoder().encode(progress) { d.set(data, forKey: Keys.quotaProgress) }
        }
        clearNotifiedKeys(prefix: Keys.notifiedPrefix, keepingSuffix: today, defaults: d)
        writeFreshLedger(today: today, now: now)
        postDarwin("GuardLedgerDidChange")
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        Self.workQueue.sync { [weak self] in
            self?.defaults.set(Date(), forKey: Keys.lastIntervalEnd)
        }
    }

    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        let raw = event.rawValue
        Self.workQueue.sync { [weak self] in self?.handleEventDidReachThreshold(raw: raw) }
    }

    private func handleEventDidReachThreshold(raw: String) {
        let now = Date()
        let today = Self.todayString(now)

        // 1) 上锁（每次到达都幂等重写）。
        lock(rawEvent: raw)
        // 注：本次回调里 ledger / threshold_events / events / pending_pushes 每个 key 各只读-改-写一次
        // （几百字节 JSON + UserDefaults 同步写，无网络 IO，总耗时远低于扩展看门狗），无需合并读改写。

        // 2) 阈值日志（JSON 数组追加；有上限）。
        appendThresholdLog(rawEvent: raw, at: now, date: today)

        // 3) 账本 + 最近事件（同一事件同一天只记一条事件，避免系统重复回调刷屏）。
        let text = titleAndBody(for: raw)
        let limit = quota(for: raw)
        updateLedgerOnEvent(rawEvent: raw, today: today, now: now, minutes: limit)
        let dedupKey = notifiedKey(raw)
        if !defaults.bool(forKey: dedupKey) {
            appendLedgerEvent(category: raw,
                              date: today,
                              timestamp: now.timeIntervalSince1970,
                              level: "exceeded",
                              message: text.body)
        }
        postDarwin("GuardLedgerDidChange")

        // 4) 防抖：同一天同一事件只发一次本地通知与一条 pending push。
        guard !defaults.bool(forKey: dedupKey) else { return }
        defaults.set(true, forKey: dedupKey)
        // identifier 带日期（notifiedKey）：否则次日同 identifier 会替换掉上一天已送达的通知。
        postLocalNotification(title: text.title, body: text.body, identifier: "guard." + raw + "." + today)
        enqueuePendingPush(title: text.title, body: text.body, at: now)
        postDarwin("GuardLedgerEventDidChange")
    }

    override func eventWillReachThresholdWarning(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        let raw = event.rawValue
        Self.workQueue.sync { [weak self] in self?.handleEventWillReachThresholdWarning(raw: raw) }
    }

    private func handleEventWillReachThresholdWarning(raw: String) {
        let now = Date()
        let today = Self.todayString(now)
        // 注意：80% 预警只通知、不上锁；上锁只发生在 eventDidReachThreshold。
        appendThresholdLog(rawEvent: raw + ".warning", at: now, date: today)

        let limit = quota(for: raw)
        let warningMinutes = self.warningMinutes(for: raw, limit: limit)
        let label = raw == Self.eventShortVideo ? "短视频" : "游戏"
        let dedupKey = notifiedKey(raw + ".warning")
        if !defaults.bool(forKey: dedupKey) {
            appendLedgerEvent(category: raw,
                              date: today,
                              timestamp: now.timeIntervalSince1970,
                              level: "warning",
                              message: "\(label)已用 80%（约 \(warningMinutes)/\(limit) 分钟）")
            postDarwin("GuardLedgerEventDidChange")
        }
        guard !defaults.bool(forKey: dedupKey) else { return }
        defaults.set(true, forKey: dedupKey)

        // 与 Tunnel 的「GuardApp 预警：视频号已用 80%」区分：按类别分别命名。
        let title = "GuardApp 预警：\(label)已用 80%"
        let body = "\(label)今日额度已用 80%，即将上锁"
        postLocalNotification(title: title, body: body, identifier: "guard.warning." + raw + "." + today)
        enqueuePendingPush(title: title, body: body, at: now)
    }

    // MARK: - 远程指令与 Screen Time 共用一个到额/覆盖裁决器

    private let shieldGate = NSLock()

    private func applyRemoteControl(now: Date) {
        shieldGate.lock(); defer { shieldGate.unlock() }
        let d = defaults
        let today = Self.todayString(now)
        guard let action = d.string(forKey: GuardSharedKeys.companionCommand), let cmd = RemoteCommandPolicy.normalize(action) else { return }
        guard AuthorizationCenter.shared.authorizationStatus == .approved else { return }
        var state = (try? JSONDecoder().decode(GuardEnforcement.self, from: d.data(forKey: GuardSharedKeys.enforcement) ?? Data())) ?? GuardEnforcement(day: today)
        state.rollDay(today)
        if cmd == "youtube_block" { state.video = .forceBlock; state.games = .follow }
        if cmd == "game_block" { state.games = .forceBlock; state.video = .follow }
        if cmd == "unlock" { state.video = .release; state.games = .release }
        if let data = try? JSONEncoder().encode(state) { d.set(data, forKey: GuardSharedKeys.enforcement) }
        d.removeObject(forKey: GuardSharedKeys.companionCommand)
        _ = saveShields(cmd == "unlock" ? [] : (cmd == "youtube_block" ? [.video] : [.games]), allowRelease: true)
    }
    private func applyShields(now: Date = Date(), rollDay: Bool = false, allowRelease: Bool = true, attempt: Bool = false) -> Set<GuardBlock> {
        if attempt { applyRemoteControl(now: now) }
        shieldGate.lock(); defer { shieldGate.unlock() }
        let d = defaults
        let today = Self.todayString(now)
        var state = (try? JSONDecoder().decode(GuardEnforcement.self, from: d.data(forKey: GuardSharedKeys.enforcement) ?? Data())) ?? GuardEnforcement(day: today)
        if rollDay { state.rollDay(today) }
        let completed = reachedLimits(today: today)
        guard !d.bool(forKey: GuardSharedKeys.remoteCompanion) else { return [] }
        var automatic = completed.short > 0 || completed.finder > 0
        var gamesAutomatic = completed.games > 0
        if !automatic, let l = legacyReached(today: today, shared: otherSharedLimitOrDefault(), games: limitOrDefault(Keys.quotaGamesMinutes, Keys.quotaGamesMinutesDefault)) {
            automatic = l.video; gamesAutomatic = l.games
        }
        let video = PoolQuota(limitMinutes: otherSharedLimitOrDefault(), usedMinutes: 0, reachedInSource: completed.short > 0, minimumExceeded: completed.finder > 0 ? completed.finder : nil)
        let games = PoolQuota(limitMinutes: limitOrDefault(Keys.quotaGamesMinutes, Keys.quotaGamesMinutesDefault), usedMinutes: 0, reachedInSource: completed.games > 0)
        // 只在收到真实限额事件后判额；不从估算分钟推出“超过 30 还会持续券”。
        let blocked = state.decide(today: today, videoExceeded: automatic || video.automaticExceeded, gamesExceeded: gamesAutomatic || games.automaticExceeded)
        if let data = try? JSONEncoder().encode(state) { d.set(data, forKey: GuardSharedKeys.enforcement) }
        if attempt { return saveShields(blocked, allowRelease: allowRelease) }
        // 被动检查不抢写正在被主 App 更新的屏幕；下一次主动尝试（主 App 回前台、点刷新）再从文件读目标。
        var stored = Set<GuardBlock>()
        if let raw = d.stringArray(forKey: GuardSharedKeys.appliedShields) {
            for x in raw { if let b = GuardBlock(rawValue: x) { stored.insert(b) } }
        }
        return stored
    }

    private func reachedLimits(today: String) -> (short: Int, finder: Int, games: Int) {
        if let data = defaults.data(forKey: Keys.quotaProgress),
           let p = try? JSONDecoder().decode(GuardQuotaProgress.self, from: data), p.date == today {
            return (p.shortVideoReachedAtLimit, p.finderReachedAtLimit, p.gamesReachedAtLimit)
        }
        return (0, 0, 0)
    }

    private func legacyReached(today: String, shared: Int, games: Int) -> (video: Bool, games: Bool)? {
        let l = readLedger()
        guard l["date"] as? String == today else { return nil }
        let short = (l["shortVideoMinutes"] as? Int) ?? 0
        let game = (l["gamesMinutes"] as? Int) ?? 0
        let shortLimit = limitOrDefault(Keys.quotaShortMinutes, Keys.quotaShortMinutesDefault)
        return ((shortLimit > 0 && short >= min(shared, shortLimit)) || ((l["finderExceeded"] as? Bool ?? false) && shared > 0), games > 0 && game >= games)
    }

    /// 由 App 的屏幕时间主流程写：实际 Screen Time 的到额/远程命令最后一道在这里落。
    private func saveShields(_ blocked: Set<GuardBlock>, allowRelease: Bool) -> Set<GuardBlock> {
        let d = defaults
        var prior = Set<GuardBlock>()
        if let raw = d.stringArray(forKey: GuardSharedKeys.appliedShields) { for x in raw { if let b = GuardBlock(rawValue: x) { prior.insert(b) } } }
        var selection: FamilyActivitySelection? = nil
        if let data = d.data(forKey: Keys.selection) { selection = try? JSONDecoder().decode(FamilyActivitySelection.self, from: data) }
        let installed: Set<GuardBlock> = blocked.filter { block in
            block == .video ? selection?.applicationTokens.isEmpty == false : selection?.categoryTokens.isEmpty == false
        }
        var applied = prior
        for store in stores {
            let clearVideo = allowRelease && (prior.contains(.video) || store.shield.applications != nil)
            if installed.contains(.video) {
                if let apps = selection?.applicationTokens, !apps.isEmpty { store.shield.applications = apps }
            } else if clearVideo { store.shield.applications = nil }
            var clearGames = false
            if allowRelease && (prior.contains(.games) || store.shield.applicationCategories != nil) {
                if case .specific? = store.shield.applicationCategories { clearGames = true }
            }
            if installed.contains(.games) {
                if let cats = selection?.categoryTokens, !cats.isEmpty { store.shield.applicationCategories = .specific(cats) }
            } else if clearGames { store.shield.applicationCategories = nil }
        }
        applied = installed
        d.set(applied.map { $0.rawValue }, forKey: GuardSharedKeys.appliedShields)
        return applied
    }

    // MARK: - 文案 / 防抖

    private func titleAndBody(for rawEvent: String) -> (title: String, body: String) {
        if rawEvent == Self.eventShortVideo {
            return ("GuardApp 到额", "其他共用（短视频/视频号）今日额度已用完，已上锁")
        }
        if rawEvent == Self.eventGames {
            return ("GuardApp 到额", "游戏今日额度已用完，已上锁")
        }
        return ("GuardApp 到额", "今日额度已用完，已上锁")
    }

    private func notifiedKey(_ suffix: String) -> String {
        let today = Self.todayString(Date())
        return Keys.notifiedPrefix + suffix + "_" + today
    }

    /// 清理 notify 防抖键：去掉所有以 prefix 开头、但不以 "_<today>" 结尾的键。
    private func clearNotifiedKeys(prefix: String, keepingSuffix today: String, defaults d: UserDefaults) {
        let suffix = "_" + today
        for key in d.dictionaryRepresentation().keys where key.hasPrefix(prefix) && !key.hasSuffix(suffix) {
            d.removeObject(forKey: key)
        }
    }

    // MARK: - 上锁

    /// 读取 App Group 里的 FamilyActivitySelection（主 App 写入的 JSON），失败返回 nil。
    private func loadSelection() -> FamilyActivitySelection? {
        guard let data = defaults.data(forKey: Keys.selection) else { return nil }
        return try? JSONDecoder().decode(FamilyActivitySelection.self, from: data)
    }

    /// 短视频 → 锁选中的应用；游戏 → 锁选中的类别（.specific）。
    private func lock(rawEvent: String) {
        // 手动远程放行后，系统再次回调不能抢回屏蔽；仅在来源真实到额且未被手动解除时上锁。
        applyShields(now: Date(), allowRelease: false, attempt: true)
    }

    /// 主 App 在明确控制后调用。网络请求及回执不放进扩展，避免重复 ACK。
    func requestShieldAction(_ action: String, now: Date = Date()) -> Bool {
        shieldGate.lock(); defer { shieldGate.unlock() }
        let d = defaults
        let today = Self.todayString(now)
        let raw = action.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var state = (try? JSONDecoder().decode(GuardEnforcement.self, from: d.data(forKey: GuardSharedKeys.enforcement) ?? Data())) ?? GuardEnforcement(day: today)
        state.rollDay(today)
        switch RemoteCommandPolicy.normalize(raw) {
        case "youtube_block": state.video = .forceBlock
        case "game_block": state.games = .forceBlock
        case "unlock": state.video = .release; state.games = .release
        case nil:
            if raw != "refresh" { return false }
        default: break
        }
        if let data = try? JSONEncoder().encode(state) { d.set(data, forKey: GuardSharedKeys.enforcement) }
        _ = applyShields(now: now, attempt: true)
        return true
    }

    // MARK: - 通知

    private func postLocalNotification(title: String, body: String, identifier: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    /// 写入 pending_pushes（JSON 数组，每项 {title, body, at}）。Tunnel 进程每 30 秒轮询发送并删除。
    private func enqueuePendingPush(title: String, body: String, at: Date) {
        let d = defaults
        var list: [[String: Any]] = []
        if let data = d.data(forKey: Keys.pendingPushes),
           let arr = (try? JSONSerialization.jsonObject(with: data, options: [])) as? [[String: Any]] {
            list = arr
        } else if let text = d.string(forKey: Keys.pendingPushes),
                  let data = text.data(using: .utf8),
                  let arr = (try? JSONSerialization.jsonObject(with: data, options: [])) as? [[String: Any]] {
            list = arr
        }
        let key = title + "|" + body
        for item in list {
            if let t = item["title"] as? String, let b = item["body"] as? String, t + "|" + b == key {
                return
            }
        }
        list.append(["title": title, "body": body, "at": at.timeIntervalSince1970])
        if list.count > Self.maxPendingPushes {
            list = Array(list.suffix(Self.maxPendingPushes))
        }
        if let data = try? JSONSerialization.data(withJSONObject: list, options: []) {
            d.set(data, forKey: Keys.pendingPushes)
        }
    }

    // MARK: - 配额（分钟数即额度；用 GuardCore.QuotaEngine 计算预警线）

    private func quota(for rawEvent: String) -> Int {
        let d = defaults
        let isShort = rawEvent == Self.eventShortVideo
        let key = isShort ? Keys.quotaShortMinutes : Keys.quotaGamesMinutes
        let fallback = isShort ? Keys.quotaShortMinutesDefault : Keys.quotaGamesMinutesDefault
        // 主 App 语义：<= 0 表示「不限」；只有键不存在（从未设置）才回退默认。
        if d.object(forKey: key) != nil { return d.integer(forKey: key) }
        return fallback
    }

    /// 80% 预警分钟（用 GuardCore.QuotaEngine.warningMinutes；为 nil 时回退 limit*0.8）。
    private func warningMinutes(for rawEvent: String, limit: Int) -> Int {
        let engine = QuotaEngine(limitMinutes: limit)
        if let w = engine.warningMinutes, w > 0 { return w }
        return max(1, Int(Double(limit) * 0.8))
    }

    // MARK: - 账本（主 App LedgerStore 的 JSON 结构，读-改-写，保留未知字段）

    private func readLedger() -> [String: Any] {
        guard let data = defaults.data(forKey: Keys.ledger),
              let obj = (try? JSONSerialization.jsonObject(with: data, options: [])) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    private func writeLedger(_ ledger: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: ledger, options: []) {
            defaults.set(data, forKey: Keys.ledger)
        }
    }

    private func limitOrDefault(_ key: String, _ fallback: Int) -> Int {
        if defaults.object(forKey: key) != nil { return defaults.integer(forKey: key) }
        return fallback
    }

    /// 其他共用池限额（quota_other_minutes；旧版本没有该 key 时与 AppModel 迁移一致取 min(short, finder)）。
    private func otherSharedLimitOrDefault() -> Int {
        if defaults.object(forKey: Keys.quotaOtherMinutes) != nil { return defaults.integer(forKey: Keys.quotaOtherMinutes) }
        let short = limitOrDefault(Keys.quotaShortMinutes, Keys.quotaShortMinutesDefault)
        let finder = limitOrDefault(Keys.quotaFinderMinutes, Keys.quotaFinderMinutesDefault)
        return min(short, finder)
    }

    /// intervalDidStart 时写入“今日账本”：日期改为今天、短视频/游戏分钟清零、限额同步当前配置，
    /// 视频号字段在日期不是今天时清零（沿用 Tunnel 的字段结构）。
    private func writeFreshLedger(today: String, now: Date) {
        var ledger = readLedger()
        let d = defaults
        ledger["date"] = today
        ledger["shortVideoMinutes"] = 0
        ledger["gamesMinutes"] = 0
        ledger["otherSharedLimitMinutes"] = otherSharedLimitOrDefault()
        ledger["shortVideoLimitMinutes"] = limitOrDefault(Keys.quotaShortMinutes, Keys.quotaShortMinutesDefault)
        ledger["gamesLimitMinutes"] = limitOrDefault(Keys.quotaGamesMinutes, Keys.quotaGamesMinutesDefault)
        ledger["finderLimitMinutes"] = limitOrDefault(Keys.quotaFinderMinutes, Keys.quotaFinderMinutesDefault)
        ledger["tunnelEnabledForFinder"] = d.bool(forKey: Keys.tunnelEnabled)
        var finder = (ledger["finder"] as? [String: Any]) ?? [:]
        if (finder["date"] as? String) != today {
            finder["date"] = today
            finder["minutes"] = 0
            finder["bytes"] = 0
            finder["thresholdMode"] = d.string(forKey: Keys.ruleMode) ?? Keys.ruleModeMeter
            finder["lastUpdated"] = now.timeIntervalSince1970
        }
        ledger["finder"] = finder
        writeLedger(ledger)
    }

    private func updateLedgerOnEvent(rawEvent: String, today: String, now: Date, minutes: Int) {
        if defaults.bool(forKey: GuardSharedKeys.remoteCompanion) { return } // 专用安卓 Companion 模式的时钟不写 iOS 账本
        var ledger = readLedger()
        let d = defaults
        if (ledger["date"] as? String) != today {
            ledger["date"] = today
            ledger["shortVideoMinutes"] = 0
            ledger["gamesMinutes"] = 0
        }
        ledger["shortVideoLimitMinutes"] = limitOrDefault(Keys.quotaShortMinutes, Keys.quotaShortMinutesDefault)
        ledger["otherSharedLimitMinutes"] = otherSharedLimitOrDefault()
        ledger["gamesLimitMinutes"] = limitOrDefault(Keys.quotaGamesMinutes, Keys.quotaGamesMinutesDefault)
        ledger["finderLimitMinutes"] = limitOrDefault(Keys.quotaFinderMinutes, Keys.quotaFinderMinutesDefault)
        ledger["tunnelEnabledForFinder"] = d.bool(forKey: Keys.tunnelEnabled)
        var finder = (ledger["finder"] as? [String: Any]) ?? [:]
        if (finder["date"] as? String) != today {
            finder["date"] = today
            finder["minutes"] = 0
            finder["bytes"] = 0
        }
        finder["thresholdMode"] = d.string(forKey: Keys.ruleMode) ?? Keys.ruleModeMeter
        if finder["lastUpdated"] == nil { finder["lastUpdated"] = now.timeIntervalSince1970 }
        ledger["finder"] = finder
        var progress = GuardQuotaProgress.decode(d.data(forKey: Keys.quotaProgress))
        progress.rollDay(today)
        if rawEvent == Self.eventShortVideo {
            // 原始用量拿不到：分项账本与共用池分别留“这条到额回调对应的额度”，不虚构精确用量。
            ledger["shortVideoMinutes"] = max(minutes, (ledger["shortVideoMinutes"] as? Int) ?? 0)
            if progress.shortVideoReachedAtLimit != minutes {
                progress.shortVideoReachedAtLimit = minutes
                if let data = try? JSONEncoder().encode(progress) { d.set(data, forKey: Keys.quotaProgress) }
                postDarwin("GuardQuotaProgressDidChange")
            }
        } else if rawEvent == Self.eventGames {
            ledger["gamesMinutes"] = max(minutes, (ledger["gamesMinutes"] as? Int) ?? 0)
            progress.gamesReachedAtLimit = max(progress.gamesReachedAtLimit, minutes)
            if let data = try? JSONEncoder().encode(progress) { d.set(data, forKey: Keys.quotaProgress) }
            postDarwin("GuardQuotaProgressDidChange")
        }
        if (ledger["date"] as? String) != today {
            ledger["date"] = today
        }
        writeLedger(ledger)
    }

    private func appendLedgerEvent(category: String, date: String, timestamp: Double, level: String, message: String) {
        var list: [[String: Any]] = []
        if let data = defaults.data(forKey: Keys.events),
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
        if list.count > Self.maxEvents { list = Array(list.prefix(Self.maxEvents)) }
        if let data = try? JSONSerialization.data(withJSONObject: list, options: []) {
            defaults.set(data, forKey: Keys.events)
        }
    }

    /// 追加一条阈值日志（JSON 数组）：{event, at: unix 秒, date: yyyy-MM-dd}。
    private func appendThresholdLog(rawEvent: String, at: Date, date: String) {
        var list: [[String: Any]] = []
        if let data = defaults.data(forKey: Keys.thresholdEvents),
           let arr = (try? JSONSerialization.jsonObject(with: data, options: [])) as? [[String: Any]] {
            list = arr
        }
        list.append(["event": rawEvent, "at": at.timeIntervalSince1970, "date": date])
        if list.count > Self.maxThresholdLog { list = Array(list.suffix(Self.maxThresholdLog)) }
        if let data = try? JSONSerialization.data(withJSONObject: list, options: []) {
            defaults.set(data, forKey: Keys.thresholdEvents)
        }
        defaults.set(at, forKey: "last_event_" + rawEvent)
    }

    // MARK: - 工具

    /// 跨进程通知（Darwin 通知中心），与主 App LedgerStore.postNotify 的通知名一致。
    private func postDarwin(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(rawValue: name as CFString), nil, nil, true)
    }
}
