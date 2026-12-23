import Foundation
import CoreFoundation
import Combine
import FamilyControls
import DeviceActivity
import NetworkExtension
import GuardCore

// MARK: - DeviceActivity 名称约定（必须与 Monitor 扩展完全一致）

extension DeviceActivityName {
    /// 每日日程名。
    static let daily = DeviceActivityName("daily")
}

extension DeviceActivityEvent.Name {
    /// 短视频应用合计阈值事件。
    static let shortVideo = DeviceActivityEvent.Name("shortVideo")
    /// 游戏类别合计阈值事件。
    static let games = DeviceActivityEvent.Name("games")
}

// MARK: - 推送发送（主 App 降级补报）

/// 用 GuardCore 生成的 PushRequest 列表，通过 URLSession.dataTask 发送（主 App 内 URLSession 可用）。
/// 真机上主 App 打开/回到前台时可发推送补报（VPN 未启用时 Tunnel 进程无法推送的降级路径）。
final class PushSender {
    // 注：不保留 URLSessionDataTask 引用（原先的 `tasks` 数组只 append/removeAll、没有 cancel 等用途，
    // 且两次 send 共用同一数组会在 group.notify 时互相清空）。任务交由 URLSession.shared 持有直到完成；
    // 成功/失败数在锁内更新，group.notify(queue: .main) 在全部 leave 之后才读，无数据竞争。

    /// 逐个发送请求，全部完成后回到主线程回调；返回 (成功数, 失败数, 失败摘要)。
    /// 目前调用方都在主线程（sendTestPush / sendCatchUpPushIfNeeded），各有 in-flight 保护可防止重复发送。
    func send(_ requests: [PushRequest], completion: @escaping (Int, Int, String) -> Void) {
        guard !requests.isEmpty else {
            DispatchQueue.main.async { completion(0, 0, "未配置任何推送通道") }
            return
        }
        let group = DispatchGroup()
        let lock = NSLock()
        var success = 0
        var failure = 0
        var errors: [String] = []

        for req in requests {
            var r = URLRequest(url: req.url)
            r.httpMethod = req.method
            r.timeoutInterval = 15
            for (k, v) in req.headers { r.setValue(v, forHTTPHeaderField: k) }
            if let body = req.body { r.httpBody = body }

            group.enter()
            let task = URLSession.shared.dataTask(with: r) { data, response, error in
                lock.lock()
                if let error = error {
                    failure += 1
                    errors.append(error.localizedDescription)
                } else if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    failure += 1
                    errors.append("HTTP \(http.statusCode)")
                } else {
                    _ = data
                    success += 1
                }
                lock.unlock()
                group.leave()
            }
            task.resume()
        }

        group.notify(queue: .main) {
            let detail = errors.joined(separator: "；")
            completion(success, failure, detail)
        }
    }
}

// MARK: - AppModel

/// 主 App 全局状态：授权、选择集、配额、监控注册、推送配置、隧道控制、账本/事件。
/// 不加 @MainActor：@Published 只允许在主线程修改，所有异步回调里用 DispatchQueue.main 写。
final class AppModel: ObservableObject, @unchecked Sendable {

    // MARK: 授权状态
    @Published var authorizationStatus: AuthorizationStatus
    @Published var authorizationError: String?
    @Published var isRequestingAuthorization: Bool = false

    // MARK: 选择集
    @Published var selection: FamilyActivitySelection = FamilyActivitySelection()
    @Published var selectionWarning: String?

    // MARK: 配额（分钟）
    @Published var shortVideoMinutes: Int
    @Published var gamesMinutes: Int
    @Published var finderMinutes: Int
    /// 「其他共用」额度（分钟）：短视频 + 视频号 共用池（对应 Android other_shared，默认 35 分钟）。
    @Published var sharedOtherMinutes: Int
    /// 配额 Stepper 上次提交值，Ended 时比较后决定是否重新注册监控。
    private var committedShortVideoMinutes: Int
    private var committedGamesMinutes: Int
    private var committedFinderMinutes: Int
    /// 监控注册状态：首次回调前为 nil。
    @Published var monitoringRegistered: Bool?
    @Published var monitoringError: String?

    // MARK: 推送配置
    @Published var pushConfig: PushConfig

    // MARK: 视频号配置
    @Published var finderDomains: GuardConfig
    /// 视频号域名配置的可选远程 URL（Tunnel 每小时拉取并校验后热更新 finder_domains_json）。
    @Published var finderDomainsRemoteURL: String = ""
    @Published var tunnelEnabled: Bool = false
    @Published var tunnelStatus: NEVPNStatus? = nil
    @Published var tunnelError: String?
    @Published var tunnelBusy: Bool = false
    /// 超额丢包（block）还是只计量（meter）。
    @Published var tunnelRuleBlock: Bool = false

    // MARK: 账本 / 事件
    @Published var todayLedger: DailyLedger = DailyLedger.empty()
    @Published var recentEvents: [LedgerEvent] = []

    // MARK: 推送测试
    @Published var lastPushResult: String?
    @Published var isSendingTestPush: Bool = false

    // MARK: 系统
    @Published var bannerError: String?
    /// App Group 降级警告（suite 打不开时非 nil）。
    let appGroupWarning: String?

    // MARK: 依赖
    let store: AppGroupStore
    let ledgerStore: LedgerStore
    let tunnel: TunnelControl
    let pushSender = PushSender()
    private let center = DeviceActivityCenter()
    private var observers: [NSObjectProtocol] = []
    private var darwinObserved = false

    // MARK: - 初始化

    init(store: AppGroupStore = .shared) {
        self.store = store
        self.ledgerStore = LedgerStore(store: store)
        self.tunnel = TunnelControl.shared
        self.appGroupWarning = store.warning

        // 授权状态（先用局部变量，避免在全部存储属性初始化前访问 self）
        let initialAuthStatus = AuthorizationCenter.shared.authorizationStatus
        self.authorizationStatus = initialAuthStatus
        if initialAuthStatus == .denied {
            self.selectionWarning = "授权未通过：已选的应用凭证可能已失效，请重新授权后在选择器中重新勾选"
        } else {
            self.selectionWarning = nil
        }

        // 选择集（App Group "selection"）
        var loadedSelection = FamilyActivitySelection()
        if let data = store.data(forKey: SharedKeys.selection) {
            do {
                loadedSelection = try JSONDecoder().decode(FamilyActivitySelection.self, from: data)
            } catch {
                print("[AppModel] decode selection failed: \(error.localizedDescription)")
            }
        }
        self.selection = loadedSelection

        // 配额（2026-12-22 与 Android 对齐：其他共用 35 分钟 = 短视频 + 视频号；游戏独立 20 分钟；<= 0 表示不限）
        let short = store.int(forKey: SharedKeys.quotaShortMinutes, default: SharedKeys.quotaShortMinutesDefault)
        let games = store.int(forKey: SharedKeys.quotaGamesMinutes, default: SharedKeys.quotaGamesMinutesDefault)
        let finder = store.int(forKey: SharedKeys.quotaFinderMinutes, default: SharedKeys.quotaFinderMinutesDefault)
        // 迁移：旧版本只有分项 key、没有 quota_other_minutes。
        // 两把分项 key 仍在且为旧默认 40/20 时，视为旧数据并把默认统一到 35（用户已改过则保留自定值）。
        let hasOther = store.hasValue(forKey: SharedKeys.quotaOtherMinutes)
        // 旧版本的用户可能自定义过分项额度（例如短视频 2 分钟、视频号 20 分钟）：两把分项 key 都在且互不相同 → 保留「取小」作为共用池。
        let legacyCustom = !hasOther && store.hasValue(forKey: SharedKeys.quotaShortMinutes) && store.hasValue(forKey: SharedKeys.quotaFinderMinutes) && short != finder
        let legacyDefaults = !hasOther && !legacyCustom && short == 40 && finder == 20 && !store.hasValue(forKey: SharedKeys.quotaGamesMinutes)
        let shortValue = legacyDefaults ? SharedKeys.quotaShortMinutesDefault : short
        let finderValue = legacyDefaults ? SharedKeys.quotaFinderMinutesDefault : finder
        if legacyDefaults {
            store.setInt(SharedKeys.quotaShortMinutesDefault, forKey: SharedKeys.quotaShortMinutes)
            store.setInt(SharedKeys.quotaFinderMinutesDefault, forKey: SharedKeys.quotaFinderMinutes)
        }
        self.shortVideoMinutes = shortValue
        self.gamesMinutes = games
        self.finderMinutes = finderValue
        let sharedValue = hasOther ? store.int(forKey: SharedKeys.quotaOtherMinutes, default: SharedKeys.quotaShortMinutesDefault) : min(shortValue, finderValue)
        self.sharedOtherMinutes = sharedValue
        // 共用池是唯一入口：保证分项 key 与共用池一致。旧版本（没有 quota_other_minutes）也要落盘，
        // 否则 Monitor / Tunnel 读到的仍是旧分项值（例如自定义 short=2/finder=20 时 Tunnel 会用 20 阻挡）。
        if hasOther || sharedValue != shortValue || sharedValue != finderValue {
            store.setInt(sharedValue, forKey: SharedKeys.quotaShortMinutes)
            store.setInt(sharedValue, forKey: SharedKeys.quotaFinderMinutes)
            if !hasOther { store.setInt(sharedValue, forKey: SharedKeys.quotaOtherMinutes) }
        }
        if shortValue != sharedValue { self.shortVideoMinutes = sharedValue }
        if finderValue != sharedValue { self.finderMinutes = sharedValue }
        self.committedShortVideoMinutes = sharedValue
        self.committedGamesMinutes = games
        self.committedFinderMinutes = sharedValue

        // 推送配置（GuardCore.PushConfig：barkKey / ntfyTopic / wecomKey / ntfyServer）
        var pc = PushConfig(barkKey: store.string(forKey: SharedKeys.barkKey) ?? "",
                            ntfyTopic: store.string(forKey: SharedKeys.ntfyTopic) ?? "",
                            wecomKey: store.string(forKey: SharedKeys.wecomKey) ?? "")
        pc.ntfyServer = store.string(forKey: SharedKeys.ntfyServer, default: SharedKeys.ntfyServerDefault)
        self.pushConfig = pc

        // 视频号域名配置（bundle 的 finder_domains.json；找不到时 GuardCore 返回内置默认）
        let defaultsConfig = GuardConfig.loadDefault()
        self.finderDomains = defaultsConfig
        // 把 bundle 配置写入 App Group（仅当还没有或版本更旧时），Tunnel 每 10 秒读取 finder_domains_json 重建 DomainMatcher。
        if let existing = store.data(forKey: SharedKeys.finderDomainsJSON),
           let cur = try? GuardConfig.decode(existing), cur.configVersion >= defaultsConfig.configVersion {
            // 保留已有（可能已热更新到更新版本）
        } else {
            store.setData(defaultsConfig.encoded(), forKey: SharedKeys.finderDomainsJSON)
        }

        // 视频号域名配置远程 URL（可空）
        self.finderDomainsRemoteURL = store.string(forKey: SharedKeys.finderDomainsRemoteURL) ?? ""

        // 隧道期望开关
        self.tunnelEnabled = store.bool(forKey: SharedKeys.tunnelEnabled, default: false)
        self.tunnelRuleBlock = store.string(forKey: SharedKeys.ruleMode, default: SharedKeys.ruleModeMeter) == SharedKeys.ruleModeBlock

        self.todayLedger = ledgerStore.loadTodayLedger()
        self.recentEvents = ledgerStore.loadEvents()
        registerObservers()
    }

    deinit {
        for token in observers { NotificationCenter.default.removeObserver(token) }
        if darwinObserved {
            CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                                    Unmanaged.passUnretained(self).toOpaque())
        }
    }

    // MARK: - 观察者

    private func registerObservers() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .NEVPNStatusDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.refreshTunnelStatus()
        })
        observers.append(nc.addObserver(forName: LedgerStore.ledgerDidChangeName, object: nil, queue: .main) { [weak self] _ in
            self?.reloadLedger()
        })
        observers.append(nc.addObserver(forName: LedgerStore.eventDidChangeName, object: nil, queue: .main) { [weak self] _ in
            self?.reloadEvents()
        })
        // 跨进程 Darwin 通知（Monitor / Tunnel 写入账本与事件后发出）→ 主 App 前台时实时刷新。
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let callback: CFNotificationCallback = { _, observer, name, _, _ in
            guard let observer = observer, let name = name else { return }
            let model = Unmanaged<AppModel>.fromOpaque(observer).takeUnretainedValue()
            let raw = name.rawValue as String
            DispatchQueue.main.async {
                if raw == LedgerStore.ledgerDidChangeName.rawValue { model.reloadLedger() }
                else if raw == LedgerStore.eventDidChangeName.rawValue { model.reloadEvents() }
            }
        }
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(center, observer, callback, LedgerStore.ledgerDidChangeName.rawValue as CFString, nil, .deliverImmediately)
        CFNotificationCenterAddObserver(center, observer, callback, LedgerStore.eventDidChangeName.rawValue as CFString, nil, .deliverImmediately)
        darwinObserved = true
    }

    /// 从 App Group 重新读取账本与事件。
    func reloadLedger() {
        todayLedger = ledgerStore.loadTodayLedger()
    }

    func reloadEvents() {
        recentEvents = ledgerStore.loadEvents()
    }

    /// App 回到前台时调用：刷新授权态、隧道状态、账本；VPN 未连通时尝试补报推送（主 App 降级通道）。
    func onSceneActive() {
        refreshAuthorizationStatus()
        refreshTunnelStatus()
        reloadLedger()
        reloadEvents()
        // 是否补报由 sendCatchUpPushIfNeeded 内部用 tunnel.currentStatus() 同步判断（不依赖可能过期的 @Published tunnelStatus）。
        sendCatchUpPushIfNeeded()
    }

    /// 补报发送中标志（主线程读写；在途期间重复进入直接返回）。
    private var catchUpPushInFlight = false

    /// 主 App 前台补报：仅当今天有超额事件且尚未补报过时才发送一条推送。
    /// - VPN 状态用 `tunnel.currentStatus()` 同步判断（不依赖可能过期的 @Published tunnelStatus）。
    /// - 发送失败时清除 `push_catchup_date` 标记，下次前台再试（避免失败后当天都不再补报）。
    /// - 只在回到前台时触发（applicationDidBecomeActive / 启动 .task），Tab 切换不会触发。
    private func sendCatchUpPushIfNeeded() {
        // 前后台快速切换时 onSceneActive 可能被连续调用：除 push_catchup_date 外再加在途保护，
        // 保证一次发送完成前不会再次发起（pushSender.send 本身无并发保护）。
        if catchUpPushInFlight { return }
        let today = LedgerStore.todayKey()
        let exceededToday = recentEvents.filter { $0.date == today && $0.level == "exceeded" }
        guard !exceededToday.isEmpty else { return }
        let markerKey = "push_catchup_date"
        if store.string(forKey: markerKey) == today { return }
        guard !pushConfig.barkKey.isEmpty || !pushConfig.ntfyTopic.isEmpty || !pushConfig.wecomKey.isEmpty else { return }
        // 隧道已连接时由 Tunnel 进程发 pending_pushes，不需要主 App 补报。
        guard tunnel.currentStatus() != .connected else { return }
        store.setString(today, forKey: markerKey)
        var lines: [String] = []
        for e in exceededToday.prefix(5) { lines.append("· \(e.categoryTitle)：\(e.message)") }
        let bodyText = lines.joined(separator: "\n")
        let requests = PushPayload.requests(config: pushConfig, title: "GuardIOS 今日到额补报", body: bodyText)
        catchUpPushInFlight = true
        pushSender.send(requests) { [weak self] success, failure, _ in
            // 结果只打印；用户可在“报表”页手动发送测试推送核对通道。
            print("[AppModel] catch-up push attempted: \(requests.count) channel(s), success=\(success) failure=\(failure)")
            if success == 0 && failure > 0 {
                // 全部通道失败：清掉标记，下次前台再试。
                DispatchQueue.main.async {
                    self?.store.remove(forKey: markerKey)
                }
            }
            DispatchQueue.main.async { self?.catchUpPushInFlight = false }
        }
    }

    // MARK: - 授权

    func refreshAuthorizationStatus() {
        authorizationStatus = AuthorizationCenter.shared.authorizationStatus
        if authorizationStatus == .denied {
            // 只有「拒绝/撤销」才提示凭证可能失效；首次未授权（notDetermined）不提示，避免首装误报。
            selectionWarning = "授权未通过：已选的应用凭证可能已失效，请重新授权后在选择器中重新勾选"
        } else {
            selectionWarning = nil
        }
    }

    /// 请求 FamilyControls 授权（.individual，自管模式）。
    func requestAuthorization() async {
        if isRequestingAuthorization { return }
        DispatchQueue.main.async { self.isRequestingAuthorization = true }
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            DispatchQueue.main.async {
                self.isRequestingAuthorization = false
                self.authorizationError = nil
                self.refreshAuthorizationStatus()
            }
            await registerMonitoring()
        } catch {
            DispatchQueue.main.async {
                self.isRequestingAuthorization = false
                self.authorizationError = "授权失败：\(error.localizedDescription)"
                self.refreshAuthorizationStatus()
            }
        }
    }

    // MARK: - 选择集

    /// 从 App Group 重新读取选择集。
    func loadSelection() {
        if let data = store.data(forKey: SharedKeys.selection),
           let sel = try? JSONDecoder().decode(FamilyActivitySelection.self, from: data) {
            selection = sel
        }
    }

    /// 保存选择集到 App Group（JSONEncoder 编码 FamilyActivitySelection），随后（若已授权）重新注册监控。
    func saveSelection() async {
        do {
            let data = try JSONEncoder().encode(selection)
            store.setData(data, forKey: SharedKeys.selection)
            DispatchQueue.main.async { self.selectionWarning = nil }
            await registerMonitoring()
        } catch {
            DispatchQueue.main.async { self.bannerError = "保存选择集失败：\(error.localizedDescription)" }
        }
    }

    /// 选择集是否为空（两个事件来源都为空时只注册空 events 的日程驱动日重置）。
    var hasSelection: Bool {
        !selection.applicationTokens.isEmpty || !selection.categoryTokens.isEmpty
    }

    var selectionSummary: String {
        "应用 \(selection.applicationTokens.count) 个 · 类别 \(selection.categoryTokens.count) 个 · 域名 \(selection.webDomainTokens.count) 个"
    }

    // MARK: - 配额

    func quotaState(for category: QuotaCategory) -> QuotaState {
        switch category {
        case .shortVideo:
            return QuotaEngine(limitMinutes: shortVideoMinutes).state(usedMinutes: todayLedger.shortVideoMinutes)
        case .games:
            return QuotaEngine(limitMinutes: gamesMinutes).state(usedMinutes: todayLedger.gamesMinutes)
        case .finder:
            return QuotaEngine(limitMinutes: finderMinutes).state(usedMinutes: todayLedger.finder.minutes)
        case .sharedOther:
            // Android 2026-12-22：短视频 + 视频号 + 小红书/快手/斗鱼 共用 35 分钟池。
            // iOS 可计量的只有短视频（阈值事件）与视频号（隧道活跃分钟），UI 合并显示。
            let used = todayLedger.shortVideoMinutes + todayLedger.finder.minutes
            return QuotaEngine(limitMinutes: sharedOtherMinutes).state(usedMinutes: used)
        }
    }

    func usedMinutes(for category: QuotaCategory) -> Int {
        switch category {
        case .shortVideo: return todayLedger.shortVideoMinutes
        case .games: return todayLedger.gamesMinutes
        case .finder: return todayLedger.finder.minutes
        case .sharedOther: return todayLedger.shortVideoMinutes + todayLedger.finder.minutes
        }
    }

    func limitMinutes(for category: QuotaCategory) -> Int {
        switch category {
        case .shortVideo: return shortVideoMinutes
        case .games: return gamesMinutes
        case .finder: return finderMinutes
        case .sharedOther: return sharedOtherMinutes
        }
    }

    static func stateTitle(_ state: QuotaState) -> String {
        switch state {
        case .normal: return "正常"
        case .warning: return "预警（≥80%）"
        case .exceeded: return "已超额"
        }
    }

    /// 在绑定 Stepper 的 setter 中调用：写入 App Group。
    func quotaChanged(_ category: QuotaCategory) {
        switch category {
        case .sharedOther:
            // 共用池（短视频 + 视频号）：两把分项 key 与汇总 key 一起写。
            let v = sharedOtherMinutes
            store.setInt(v, forKey: SharedKeys.quotaShortMinutes)
            store.setInt(v, forKey: SharedKeys.quotaFinderMinutes)
            store.setInt(v, forKey: SharedKeys.quotaOtherMinutes)
        default:
            store.setInt(limitMinutes(for: category), forKey: category.storageKey)
        }
    }

    /// Stepper 编辑结束（onEditingChanged 的 Ended）时调用：若该配额有改动，重新注册监控。
    func quotaEditingEnded(_ category: QuotaCategory, newLimit: Int) async {
        let moments = await MainActor.run { () -> (Int, Int, Int) in
            var sv = self.shortVideoMinutes
            var gv = self.gamesMinutes
            var fv = self.finderMinutes
            switch category {
            case .shortVideo: sv = newLimit
            case .games: gv = newLimit
            case .finder: fv = newLimit
            case .sharedOther:
                // 共用池改一条，短视频与视频号两条设备侧额度一起改（Android 侧是单本 other_shared）。
                sv = newLimit
                fv = newLimit
            }
            self.shortVideoMinutes = sv
            self.gamesMinutes = gv
            self.finderMinutes = fv
            if category == .sharedOther { self.sharedOtherMinutes = newLimit }
            return (sv, gv, fv)
        }
        let s = moments.0, g = moments.1, f = moments.2
        let storedAndChanged = await MainActor.run { () -> (Int, Bool) in
            switch category {
            case .shortVideo:
                let changed = newLimit != self.committedShortVideoMinutes
                self.committedShortVideoMinutes = newLimit
                return (newLimit, changed)
            case .games:
                let changed = newLimit != self.committedGamesMinutes
                self.committedGamesMinutes = newLimit
                return (newLimit, changed)
            case .finder:
                let changed = newLimit != self.committedFinderMinutes
                self.committedFinderMinutes = newLimit
                return (newLimit, changed)
            case .sharedOther:
                let changed = newLimit != self.committedShortVideoMinutes || newLimit != self.committedFinderMinutes
                self.committedShortVideoMinutes = newLimit
                self.committedFinderMinutes = newLimit
                return (newLimit, changed)
            }
        }
        let snap = (storedAndChanged.0, storedAndChanged.1)
        let key: String
        switch category {
        case .shortVideo: key = SharedKeys.quotaShortMinutes
        case .games: key = SharedKeys.quotaGamesMinutes
        case .finder: key = SharedKeys.quotaFinderMinutes
        case .sharedOther:
            // 共用池同时写短视频/视频号两把 key（Monitor / Tunnel 各读自己的那把）+ 汇总 key。
            store.setInt(snap.0, forKey: SharedKeys.quotaShortMinutes)
            store.setInt(snap.0, forKey: SharedKeys.quotaFinderMinutes)
            store.setInt(snap.0, forKey: SharedKeys.quotaOtherMinutes)
            key = SharedKeys.quotaOtherMinutes
        }
        store.setInt(snap.0, forKey: key)
        // 账本里也记录当前限额（供扩展/报表对照）。
        var ledger = ledgerStore.loadTodayLedger()
        ledger.shortVideoLimitMinutes = s
        ledger.gamesLimitMinutes = g
        ledger.finderLimitMinutes = f
        ledgerStore.save(ledger)
        if !snap.1 { return }
        // 短视频/游戏的配额决定阈值事件；视频号配额只影响 Tunnel 读取的限额，不必重新注册监控。
        if category == .shortVideo || category == .games || category == .sharedOther {
            // Stepper 每步都会触发 onChange；防抖后只注册最后一次（step=1 时从 40 拖到 2 会触发约 38 次）。
            scheduleMonitoringRefresh()
        }
    }

    /// 防抖：500ms 内的多次配额变化只触发一次 registerMonitoring（最后一次生效）。
    private var monitoringRefreshTask: Task<Void, Never>?

    private func scheduleMonitoringRefresh() {
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            self.monitoringRefreshTask?.cancel()
            self.monitoringRefreshTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled else { return }
                await self?.registerMonitoring()
            }
        }
    }

    // MARK: - 监控注册

    /// 注册串行化：启动时 `.task` 与 `ControlTabView.onAppear`、Stepper 每改一次都会触发
    /// `registerMonitoring()`；不加锁时两次调用可能交错成 stop A → stop B → start A → start B，
    /// 极端情况下 leave 为「已 stop」。用尾随任务链保证每次调用按序执行。
    private var monitoringRegistrationTask: Task<Void, Never>?

    /// 注册 DeviceActivity 每日日程 + 阈值事件。
    /// - 需要授权 approved；未授权时停止旧监控并返回（仅在 .denied 时设置 monitoringError，notDetermined 不报错）。
    /// - 先 stopMonitoring() 再 startMonitoring(.daily, ...)；selection 为空的事件跳过；
    ///   两个事件都为空时仍以空 events 字典注册日程，以驱动 Monitor 的 intervalDidStart 日重置。
    func registerMonitoring() async {
        // 对任务链的读写在 MainActor 上串行化（本类非 @MainActor，避免跨线程竞态）。
        let task: Task<Void, Never> = await MainActor.run {
            let previous = self.monitoringRegistrationTask
            let t = Task { [weak self] in
                await previous?.value
                await self?.performRegisterMonitoring()
            }
            self.monitoringRegistrationTask = t
            return t
        }
        await task.value
    }

    /// 实际执行注册（只应由 registerMonitoring 的串行任务链调用）。
    private func performRegisterMonitoring() async {
        let status = AuthorizationCenter.shared.authorizationStatus
        DispatchQueue.main.async { self.authorizationStatus = status }
        guard status == .approved else {
            // 撤销授权后 token 全部失效，但旧日程仍可能触发扩展回调 → 主动停止监控。
            // 无参 stopMonitoring() = 停止本 App 的全部 DeviceActivity 活动：目前只有 `daily` 一个；
            // 若以后新增活动名，应改为 stopMonitoring([.daily])，避免误停新活动。
            center.stopMonitoring()
            DispatchQueue.main.async {
                self.monitoringRegistered = false
                // 未授权不是错误：仅当此前已授权过（现在是 revoked/denied）才提示，避免首装未授权时显示红色「错误」。
                self.monitoringError = (status == .denied)
                    ? "屏幕使用时间授权已被拒绝或撤销，请重新授权后重新注册监控"
                    : nil
            }
            return
        }

        // 在主线程读取当前选择集/配额快照（@Published 只能在主线程访问）。
        let selectionSnapshot = await MainActor.run { self.selection }
        let limitsSnapshot = await MainActor.run { (self.shortVideoMinutes, self.gamesMinutes) }
        let currentSel = selectionSnapshot
        let shortLimit = limitsSnapshot.0
        let gamesLimit = limitsSnapshot.1

        var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
        if !currentSel.applicationTokens.isEmpty && shortLimit > 0 {
            events[.shortVideo] = DeviceActivityEvent(
                applications: currentSel.applicationTokens,
                categories: [],
                webDomains: [],
                threshold: DateComponents(minute: shortLimit)
            )
        }
        if !currentSel.categoryTokens.isEmpty && gamesLimit > 0 {
            events[.games] = DeviceActivityEvent(
                applications: [],
                categories: currentSel.categoryTokens,
                webDomains: [],
                threshold: DateComponents(minute: gamesLimit)
            )
        }

        // 全天日程：Apple 的写法是 start 00:00 / end 00:00（repeats=true 表示每天的全天区间）。
        // 之前用 end 23:59 会在 23:59:00–23:59:59 留出空档，导致次日 intervalDidStart（日重置/解锁的唯一入口）可能不触发。
        let schedule = DeviceActivitySchedule(
            intervalStart: DateComponents(hour: 0, minute: 0),
            intervalEnd: DateComponents(hour: 0, minute: 0),
            repeats: true
        )

        do {
            // 无参 stopMonitoring() 会停掉本 App 全部活动；当前只有 `daily`（若新增其它活动需改为 stopMonitoring([.daily])）。
            center.stopMonitoring()
            try center.startMonitoring(.daily, during: schedule, events: events)
            DispatchQueue.main.async {
                self.monitoringRegistered = true
                self.monitoringError = nil
            }
        } catch {
            let text = "监控注册失败：\(error.localizedDescription)"
            DispatchQueue.main.async {
                self.monitoringRegistered = false
                self.monitoringError = text
            }
        }
    }

    // MARK: - 视频号配置

    var finderDomainsSummary: String {
        "\(finderDomains.channelsDomains.count) 个视频号域名 · 阈值 \(finderDomains.byteThresholdPerMin / 1024) KB/分钟 · 校准于 \(finderDomains.calibratedAt)"
    }

    // MARK: - 推送

    /// 保存推送配置到 App Group（GuardCore.PushConfig 字段 → SharedKeys）。
    func savePushConfig() {
        store.setString(pushConfig.barkKey, forKey: SharedKeys.barkKey)
        store.setString(pushConfig.ntfyTopic, forKey: SharedKeys.ntfyTopic)
        store.setString(pushConfig.wecomKey, forKey: SharedKeys.wecomKey)
        store.setString(pushConfig.ntfyServer.isEmpty ? SharedKeys.ntfyServerDefault : pushConfig.ntfyServer, forKey: SharedKeys.ntfyServer)
        if pushConfig.ntfyServer.isEmpty {
            pushConfig.ntfyServer = SharedKeys.ntfyServerDefault
        }
        lastPushResult = "推送配置已保存"
    }

    /// 保存视频号域名配置的远程 URL（空字符串 = 移除该 key，Tunnel 不再拉取）。
    func saveFinderDomainsRemoteURL() {
        let trimmed = finderDomainsRemoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            store.remove(forKey: SharedKeys.finderDomainsRemoteURL)
            finderDomainsRemoteURL = ""
            return
        }
        // 简单校验：只接受 http/https；不通过则保留输入但不写入（并给出提示）。
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", url.host?.isEmpty == false else {
            lastPushResult = "远程 URL 无效（需 http/https 且含主机名），未保存"
            return
        }
        store.setString(trimmed, forKey: SharedKeys.finderDomainsRemoteURL)
        finderDomainsRemoteURL = trimmed
    }

    /// 发送测试推送（主 App 内 URLSession 发送 GuardCore 生成的请求）。
    func sendTestPush() {
        if isSendingTestPush { return }
        isSendingTestPush = true
        lastPushResult = nil
        let title = "GuardIOS 测试推送"
        let body = "这是一条来自 使用管控 的测试推送（用户主动触发）"
        let requests = PushPayload.requests(config: pushConfig, title: title, body: body)
        pushSender.send(requests) { [weak self] success, failure, detail in
            guard let self = self else { return }
            self.isSendingTestPush = false
            if success > 0 && failure == 0 {
                self.lastPushResult = "已发送 \(success) 个通道"
            } else if success > 0 {
                self.lastPushResult = "成功 \(success)，失败 \(failure)\(detail.isEmpty ? "" : "（\(detail)）")"
            } else {
                self.lastPushResult = detail.isEmpty ? "发送失败" : "发送失败：\(detail)"
            }
        }
    }

    // MARK: - 隧道

    /// 刷新系统 VPN 状态（读取 manager.connection.status）。
    func refreshTunnelStatus() {
        tunnelStatus = tunnel.currentStatus()
    }

    /// 启动时初始化隧道：加载 manager 并同步状态（NEVPNStatusDidChange 观察者已在 init 注册）。
    func bootstrapTunnel() async {
        await tunnel.refreshManager()
        let status = tunnel.currentStatus()
        DispatchQueue.main.async {
            self.tunnelStatus = status
            self.tunnelError = nil
        }
    }

    /// 切换隧道期望开关：开启时连接、关闭时断开。
    func setTunnelEnabled(_ enabled: Bool) async {
        // 先写 App Group 期望开关并广播。
        store.setBool(enabled, forKey: SharedKeys.tunnelEnabled)
        LedgerStore.postNotify(LedgerStore.tunnelEnabledDidChangeName)
        DispatchQueue.main.async {
            self.tunnelEnabled = enabled
            self.tunnelError = nil
            self.tunnelBusy = true
        }

        if enabled {
            let blockSnapshot = await MainActor.run { self.tunnelRuleBlock }
            do {
                try await tunnel.connect(enableRuleBlock: blockSnapshot)
                DispatchQueue.main.async {
                    self.tunnelBusy = false
                    self.refreshTunnelStatus()
                }
            } catch {
                let message = "启动隧道失败：\(error.localizedDescription)"
                DispatchQueue.main.async {
                    self.tunnelBusy = false
                    self.tunnelError = message
                    self.refreshTunnelStatus()
                    // 启动失败：保留用户期望开关（下次打开 App 会再次尝试）；错误文案常驻 UI。
                }
            }
        } else {
            tunnel.disconnect()
            DispatchQueue.main.async {
                self.tunnelBusy = false
                self.refreshTunnelStatus()
            }
        }
    }

    /// 切换“只计量/超额丢包”。需要重启隧道生效：若期望开启则先断开再连接。
    func setTunnelRuleBlock(_ block: Bool) async {
        DispatchQueue.main.async { self.tunnelRuleBlock = block }
        store.setString(block ? SharedKeys.ruleModeBlock : SharedKeys.ruleModeMeter, forKey: SharedKeys.ruleMode)
        let enabledSnapshot = await MainActor.run { self.tunnelEnabled }
        let statusSnapshot = await MainActor.run { self.tunnelStatus }
        if enabledSnapshot && TunnelControl.isConnected(statusSnapshot) {
            tunnel.disconnect()
            // 等系统完成断开（NEVPNStatusDidChange → disconnected）再重连，避免立刻 startVPNTunnel 报配置/状态错误。
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if tunnel.currentStatus() == .disconnected { break }
            }
            do {
                try await tunnel.connect(enableRuleBlock: block)
            } catch {
                let message = "切换规则模式失败：\(error.localizedDescription)"
                DispatchQueue.main.async { self.tunnelError = message }
            }
            DispatchQueue.main.async { self.refreshTunnelStatus() }
        }
    }

    // MARK: - 文案

    static func authorizationText(_ status: AuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "未授权"
        case .denied: return "已拒绝"
        case .approved: return "已授权"
        @unknown default: return "未知"
        }
    }
}

// MARK: - 配额类别扩展（SharedKeys 映射）

extension QuotaCategory {
    var storageKey: String {
        switch self {
        case .shortVideo: return SharedKeys.quotaShortMinutes
        case .games: return SharedKeys.quotaGamesMinutes
        case .finder: return SharedKeys.quotaFinderMinutes
        case .sharedOther: return SharedKeys.quotaOtherMinutes
        }
    }

    var title: String {
        switch self {
        case .shortVideo: return "短视频"
        case .games: return "游戏"
        case .finder: return "视频号"
        case .sharedOther: return "其他共用（短视频 + 视频号）"
        }
    }
}
