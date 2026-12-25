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
    static let shieldRefresh = DeviceActivityName("guard_shield_refresh")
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
    /// 两个分项各自到额的真实证据 + 单一共用池状态，账本估算不直接相加。
    @Published var quotaProgress: GuardQuotaProgress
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
    /// Pi 中继或安卓 ASK 桥接的可选设置。留空即完全本地，不需要网络。
    @Published var remoteBaseURL: String = ""
    @Published var remoteToken: String = ""
    @Published var companionHost: String = ""
    @Published var companionPort: String = "8081"
    @Published var companionPassword: String = ""
    @Published var remoteBusy: Bool = false
    @Published var remoteRefreshNeeded: Bool = false
    @Published var remoteCompanionLastReport: String = ""
    /// 最近一次收到的原始远程按钮命令的归属：只对 iOS 的 Screen Time 有效，与安卓实际 VPN 是分开的。
    @Published var remoteCommandStatus: String = ""
    @Published var remoteRefreshToken = UUID()
    @Published var companionPaired: Bool
    @Published var companionRunning: Bool
    @Published var companionShowVpn: Bool
    @Published var companionShowScreen: Bool
    @Published var companionState: GuardCompanionStatus
    private var remoteLoop: Task<Void, Never>?
    private var remoteRevision = 0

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

        self.remoteBaseURL = store.string(forKey: SharedKeys.remoteBaseURL) ?? ""
        self.remoteToken = store.string(forKey: SharedKeys.remoteToken) ?? ""
        self.companionHost = store.string(forKey: SharedKeys.companionHost) ?? ""
        self.companionPort = store.string(forKey: SharedKeys.companionPort, default: "8081")
        self.companionPassword = store.string(forKey: SharedKeys.companionPassword) ?? ""
        self.companionPaired = store.bool(forKey: SharedKeys.companionPaired, default: false)
        self.companionRunning = false
        self.companionShowVpn = false
        self.companionShowScreen = false
        let rawBridge = store.data(forKey: GuardSharedKeys.companionTelemetry)
        self.companionState = (rawBridge.flatMap { try? JSONDecoder().decode(GuardCompanionStatus.self, from: $0) }) ?? GuardCompanionStatus()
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

        // 2026-12-25 只在没有历史额度设置的全新安装应用 30/30；旧用户自定义或旧限额保留。
        let existingKeys = Set(store.defaults.dictionaryRepresentation().keys)
        if GuardQuotaStore.prepareLegacyDefaults(existingKeys: existingKeys, short: 35, finder: 35) {
            store.setInt(GuardQuotaDefaults.sharedOtherMinutes, forKey: SharedKeys.quotaOtherMinutes)
            store.setInt(GuardQuotaDefaults.sharedOtherMinutes, forKey: SharedKeys.quotaShortMinutes)
            store.setInt(GuardQuotaDefaults.sharedOtherMinutes, forKey: SharedKeys.quotaFinderMinutes)
            store.setInt(GuardQuotaDefaults.gamesMinutes, forKey: SharedKeys.quotaGamesMinutes)
            store.setString(GuardQuotaStore.versionValue, forKey: GuardQuotaStore.versionKey)
        }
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
        self.quotaProgress = GuardQuotaProgress.decode(store.data(forKey: SharedKeys.quotaProgress))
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
        onRemoteForeground()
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
            requestShieldRefresh()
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
            return QuotaEngine(limitMinutes: shortVideoMinutes).state(usedMinutes: usedMinutes(for: .shortVideo))
        case .games:
            return QuotaEngine(limitMinutes: gamesMinutes).state(usedMinutes: usedMinutes(for: .games))
        case .finder:
            return QuotaEngine(limitMinutes: finderMinutes).state(usedMinutes: usedMinutes(for: .finder))
        case .sharedOther:
            // Android 2026-12-22：短视频 + 视频号 + 小红书/快手/斗鱼 共用 35 分钟池。
            // iOS 可计量的只有短视频（阈值事件）与视频号（隧道活跃分钟），UI 合并显示。
            return quotaProgress.pool(limit: sharedOtherMinutes, date: LedgerStore.todayKey(), shortEstimate: todayLedger.shortVideoMinutes, finderMinutes: todayLedger.finder.minutes).state
        }
    }

    func usedMinutes(for category: QuotaCategory) -> Int {
        switch category {
        case .shortVideo: return quotaProgress.shortVideoEstimate(todayLedger)
        case .games: return quotaProgress.gamesEstimate(todayLedger)
        case .finder: return todayLedger.finder.minutes
        case .sharedOther: return quotaProgress.poolUsed(limit: sharedOtherMinutes, date: LedgerStore.todayKey(), shortEstimate: todayLedger.shortVideoMinutes, finderMinutes: todayLedger.finder.minutes)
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
        if category == .sharedOther { clearReachedLimitsIfRaised(sharedOtherMinutes, category: .sharedOther) }
        if category == .games { clearReachedLimitsIfRaised(gamesMinutes, category: .games) }
    }

    /// 主动调高额度达到已经宣布到额的历史额度：让下一次门槛重新生效；更高目标直接保持已到额。
    /// 调低不改变原到额证据；因为下一次监控可能早与新限额触发。
    private func clearReachedLimitsIfRaised(_ newLimit: Int, category: QuotaCategory) {
        let today = LedgerStore.todayKey()
        if quotaProgress.date != today { quotaProgress = GuardQuotaProgress(day: today) }
        if category == .sharedOther {
            if newLimit > quotaProgress.shortVideoReachedAtLimit { quotaProgress.shortVideoReachedAtLimit = 0 }
            if newLimit > quotaProgress.finderReachedAtLimit { quotaProgress.finderReachedAtLimit = 0 }
        }
        if category == .games, newLimit > quotaProgress.gamesReachedAtLimit { quotaProgress.gamesReachedAtLimit = 0 }
        store.setData(quotaProgress.encoded(), forKey: SharedKeys.quotaProgress)
        LedgerStore.postNotify(LedgerStore.quotaProgressDidChangeName)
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
        LedgerStore.postNotify(LedgerStore.quotaProgressDidChangeName)
        if !snap.1 { return }
        // 短视频/游戏的配额决定阈值事件；视频号配额只影响 Tunnel 读取的限额，不必重新注册监控。
        if category == .shortVideo || category == .games || category == .sharedOther {
            // Stepper 每步都会触发 onChange；防抖后只注册最后一次（step=1 时从 40 拖到 2 会触发约 38 次）。
            scheduleMonitoringRefresh()
        }
    }

    /// 只拉一段系统管理的到期计划，让 Monitor 接下来在自身代码执行一次状态应用；不把握手流程假定在某个时刻。
    private func requestShieldRefresh() {
        // 以 AuthorizationCenter 权威状态为准（@Published authorizationStatus 可能还是旧值，例如刚授权那一刻）；
        // 没有 approved 就不申请，避免抢掉/干扰每日 daily 的注册。
        guard AuthorizationCenter.shared.authorizationStatus == .approved else { return }
        armShieldRefreshIfPossible()
    }

    /// 给已授权 iOS 一个合法的 15 分钟窗口，在窗口起点触发 Monitor；不把状态改成网络已阻断。
    private func armShieldRefreshIfPossible() {
        let center = DeviceActivityCenter()
        center.stopMonitoring([.shieldRefresh])
        let now = Date()
        let cal = Calendar(identifier: .gregorian)
        let start = cal.dateComponents([.hour, .minute, .second], from: now)
        let end = cal.dateComponents([.hour, .minute, .second], from: now.addingTimeInterval(900))
        let keep = Data((Date().timeIntervalSince1970).description.utf8)
        store.setData(keep, forKey: "guard_refresh_request")
        let schedule = DeviceActivitySchedule(intervalStart: start, intervalEnd: end, repeats: false, warningTime: nil)
        do { try center.startMonitoring(.shieldRefresh, during: schedule, events: [:]) }
        catch { remoteCommandStatus = "屏幕时间刷新未获系统接受：\(error.localizedDescription)" }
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
        requestShieldRefresh()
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

    // MARK: - 2026-12-25 Android 独立管控交接（iOS 的远程只控制 Screen Time，不遮蔽成按 App 断网）
    func saveRemoteSettings() {
        let b = remoteBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = remoteToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = companionHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = companionPort.trimmingCharacters(in: .whitespacesAndNewlines)
        remoteRevision += 1; remoteRefreshToken = UUID()
        if !b.isEmpty || !token.isEmpty {
            guard RemoteServerConfig(base: b, token: token) != nil else {
                remoteCommandStatus = "保存失败：需要完整服务地址和配对令牌；仅填地址时同时填入已配对令牌。两个可留空关闭。"
                return
            }
        }
        store.setString(b, forKey: SharedKeys.remoteBaseURL); store.setString(token, forKey: SharedKeys.remoteToken)
        remoteBaseURL = b; remoteToken = token; remoteRefreshNeeded = false
        if companionPaired && (Int(port) ?? 0) < 1024 || companionPaired && (Int(port) ?? 0) > 65535 {
            remoteCommandStatus = "手机端口需为 1024–65535 的配对值，未启用手机执行。"; return
        }
        store.setString(host, forKey: SharedKeys.companionHost); store.setString(port, forKey: SharedKeys.companionPort)
        if !companionPaired {
            store.setString(nil, forKey: SharedKeys.companionPassword)
            companionPassword = ""; store.setBool(false, forKey: SharedKeys.companionPaired)
        }
        remoteCommandStatus = b.isEmpty && !companionPaired ? "仅本机运行，已停止远程控制。" : "已保存；仅在下一次手动“刷新远程状态”或此开关开启时联网。"
    }

    /// 原始按钮控制 iOS 的 Screen Time（非 VPN）。在主线程写入并落盘；回执在隔离进程核对实际状态之后才发送。
    @MainActor private func applyRemoteShieldAndPersist(_ cmd: String) async -> Bool {
        let status = authorizationStatus
        if status != .approved { return false }
        let now = Date(); let today = LedgerStore.todayKey(now)
        if self.quotaProgress.date != today { self.quotaProgress = GuardQuotaProgress(day: today) }
        switch cmd {
        case "youtube_block": self.quotaProgress.shortVideoReachedAtLimit = 0; self.quotaProgress.finderReachedAtLimit = 0
        case "game_block": self.quotaProgress.gamesReachedAtLimit = 0
        case "unlock":
            self.quotaProgress.shortVideoReachedAtLimit = 0; self.quotaProgress.finderReachedAtLimit = 0; self.quotaProgress.gamesReachedAtLimit = 0
        default: return false
        }
        store.setData(quotaProgress.encoded(), forKey: SharedKeys.quotaProgress)
        let signal = GuardEnforcement(day: today)
        store.setData(try? JSONEncoder().encode(signal), forKey: GuardSharedKeys.enforcement)
        store.setString(cmd, forKey: GuardSharedKeys.companionCommand)
        if cmd == "unlock" { ledgerStore.save(ledgerStore.loadTodayLedger()) }
        LedgerStore.postNotify(LedgerStore.quotaProgressDidChangeName)
        let center = DeviceActivityCenter()
        guard iOSHasConfiguredSelection() else { remoteCommandStatus = "未生效：请先在管控页选择应用和游戏范围"; return false }
        // 发信号后重新注册以拉起系统监进程执行实际 Shield。在已授权但拿不到系统事件/选择集时不能 ACK 成功。
        await registerMonitoring()
        return await awaitRemoteConfirmation(cmd)
    }
    private func awaitRemoteConfirmation(_ cmd: String) async -> Bool {
        for _ in 0..<15 {
            try? await Task.sleep(nanoseconds: 200_000_000)
            let want = cmd == "unlock" ? Set<GuardBlock>() : (cmd == "youtube_block" ? Set([GuardBlock.video]) : Set([GuardBlock.games]))
            let got = Set((store.defaults.stringArray(forKey: GuardSharedKeys.appliedShields) ?? []).compactMap { GuardBlock(rawValue: $0) })
            if cmd == "unlock" || got == want { return true }
        }
        return false
    }
    private func iOSHasConfiguredSelection() -> Bool { !selection.applicationTokens.isEmpty || !selection.categoryTokens.isEmpty }
    func requestRemoteAction(_ raw: String) async {
        guard !remoteBusy, let action = RemoteCommandPolicy.normalize(raw) else { return }
        guard !companionPaired else { remoteCommandStatus = "安卓 VPN 控件走受控安卓；iOS 仅控制自己的屏幕时间。"; return }
        remoteBusy = true; defer { remoteBusy = false }
        let ok = await applyRemoteShieldAndPersist(action)
        if !ok { remoteCommandStatus = "操作尚未得到系统确认。请在管控页确认授权/选择集并重新注册。"; return }
        switch action {
        case "youtube_block": remoteCommandStatus = "iOS 屏幕时间已屏蔽视频与应用；视频号 DNS 未切换网络"
        case "game_block": remoteCommandStatus = "iOS 屏幕时间已屏蔽游戏；不是按 App 断网"
        default: remoteCommandStatus = "iOS 屏幕时间已放行；到次日 0 点恢复自动判定"
        }
    }
    func setRemoteLoop(_ enable: Bool) {
        remoteRevision += 1; remoteRefreshToken = UUID(); remoteRefreshNeeded = enable
        if enable { startRemoteLoopIfConfigured() }
    }
    func onRemoteForeground() {
        if let pending = store.string(forKey: GuardSharedKeys.remoteRequestPending) {
            store.setString(nil, forKey: GuardSharedKeys.remoteRequestPending)
            Task { await requestRemoteAction(pending) }
        }
        if companionPaired { if remoteRefreshNeeded { Task { await refreshCompanionOnce() } } }
        else if remoteRefreshNeeded || remoteRefreshPending { refreshRemoteOnce() }
    }
    private func startRemoteLoopIfConfigured() {
        guard !remoteBusy, !companionPaired else { return }
        guard RemoteServerConfig(base: remoteBaseURL, token: remoteToken) != nil else { remoteCommandStatus = "未配置 Pi：本地规则不受影响。"; return }
        remoteRefreshNeeded = true
        if remoteLoop == nil { refreshRemoteOnce() }
    }
    private var remoteRefreshPending = false
    /// iPhone/Pi 只作受控安卓的真实状态中继。无握手、无数据、断网或安卓未执行都如实显示；本机额度不受其影响。
    func refreshCompanionOnce() async {
        guard companionPaired, !remoteBusy, !companionRunning, companionPassword.count >= 16 else { remoteCompanionLastReport = "请先在受控安卓配对并填写本机配对资料。"; return }
        guard let cfg = RemoteServerConfig(base: remoteBaseURL, token: remoteToken) else { remoteCommandStatus = "未配置 Pi；如使用安卓断网，可直接从安卓或 Pi 操作。"; return }
        guard let dh = URL(string: "http://" + companionHost + ":" + companionPort + "/v1/hello"), companionHost.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x2E }) || companionHost == "localhost" else { remoteCommandStatus = "需填写受控安卓机器地址及已配对端口"; return }
        companionRunning = true; defer { companionRunning = false }
        do {
            let (offer, _) = try await GuardRemoteTransport.sendCompanion(PushRequest(url: dh, method: "GET"), host: companionHost + ":" + companionPort, password: companionPassword)
            guard let h = GuardCompanionBridge.companionOffers(offer) else { remoteCommandStatus = "安卓桥接未同意配对，iPhone 无权限操作"; return }
            let ios = RemoteServerConfig(base: cfg.baseURL.absoluteString, token: cfg.token + "_ios")!
            let pm = URL(string: dh.absoluteString + "/" + h.pickupsPath)
            let am = URL(string: dh.absoluteString + "/" + h.ackPath)
            guard let pm, let am, pm.host == dh.host, am.host == dh.host, pm.scheme == dh.scheme, am.scheme == dh.scheme else { remoteCommandStatus = "配对服务路径无效，未请求"; return }
            let (inbox, _) = try await GuardRemoteTransport.sendCompanion(PushRequest(url: pm, method: "GET"), host: companionHost + ":" + companionPort, password: h.password)
            guard let live = try? JSONDecoder().decode(GuardCompanionResponse.self, from: inbox) else { remoteCommandStatus = "安卓状态无法解析，保留未确认"; return }
            companionState = live.state; companionState.connectedToPi = false
            store.setData(try? JSONEncoder().encode(companionState), forKey: GuardSharedKeys.companionTelemetry)
            if let t = live.telemetry, t.seenDay == LedgerStore.todayKey() {
                if let usage = GuardCompanionBridge().pull(ios, telemetry: t) { _ = try? await GuardRemoteTransport.send(usage) }
                remoteCompanionLastReport = "已连接安卓桥接：只显示安卓自报数据，iPhone 不改写其 VPN/不控制安卓设置"
            } else { remoteCompanionLastReport = "已连接安卓桥接，暂无安卓计费数据；不伪造 0 用量" }
            if live.ackRequired, let command = live.ackCommand, let ack = GuardCompanionBridge().ack(ios, command: command) {
                var a = URLComponents(url: am, resolvingAgainstBaseURL: false); a?.queryItems = [URLQueryItem(name: "cmd", value: command)]
                if let url = a?.url { _ = try? await GuardRemoteTransport.sendCompanion(PushRequest(url: url, method: "POST", headers: ack.headers, body: ack.body), host: companionHost + ":" + companionPort, password: h.password) }
            }
        } catch { remoteCompanionLastReport = "安卓桥接不可达；iOS 本机到额与屏蔽照常，安卓现有状态未改。" }
    }
    func refreshRemoteOnce() {
        if remoteRefreshPending || remoteBusy { remoteRefreshPending = true; return }
        guard let cfg = RemoteServerConfig(base: remoteBaseURL, token: remoteToken) else {
            remoteRefreshNeeded = false
            remoteCommandStatus = !remoteBaseURL.isEmpty || !remoteToken.isEmpty ? "远程地址或令牌不完整，未联网。" : "未配置远程服务，继续本机执行。"; return
        }
        remoteRefreshPending = false; remoteRefreshNeeded = false
        let cap = remoteRevision
        var snapshot = storedLease()
        if snapshot.status == .blocked { remoteCommandStatus = "多次发送失败，为避免覆盖 Pi 新待办已暂停；请清除失败标记再试。"; return }
        remoteLoop = Task { @MainActor in
            remoteBusy = true; defer { remoteBusy = false }
            defer { if remoteRefreshPending && !remoteBusy { remoteRefreshPending = false; refreshRemoteOnce() } }
            do {
                guard let req = cfg.pullRequest() else { return }
                let (data, _) = try await GuardRemoteTransport.send(req)
                guard cap == remoteRevision, !Task.isCancelled else { return }
                guard let reply = RemoteCommandPolicy.decodePull(data) else {
                    remoteCommandStatus = "Pi 返回无法识别，未应用也不清空其待办。"; return
                }
                if let cmd = RemoteCommandPolicy.normalize(reply.cmd), snapshot.receive(cmd: cmd, ts: reply.ts) {
                    if await applyRemoteShieldAndPersist(cmd) {
                        snapshot.markProcessed()
                        store.setString(reply.cmd, forKey: "guard_remote_pending_raw")
                        remoteCommandStatus = cmd == "unlock" ? "远程已放行 iOS 屏幕时间" : "远程已屏蔽 iOS 屏幕时间（不是 VPN 断网）"
                    } else { remoteCommandStatus = "命令尚未应用到 iOS，也未发送确认。" }
                }
                if snapshot.ackRequired, let cmd = snapshot.pending, let ack = cfg.ackRequest(command: cmd) {
                    do {
                        _ = try await GuardRemoteTransport.send(ack)
                        // 另一个中继若先核销，不把 Pi 的新待办误标为 blocked。
                        var after = storedLease()
                        if after.pending == cmd && after.ts == snapshot.ts { after.acked(); saveLease(after) }
                        snapshot.acked()
                    } catch { snapshot.failed(); remoteCommandStatus = "已应用但回执未送达，稍后重试。" }
                }
                saveLease(snapshot)
            } catch {
                remoteCommandStatus = "未连上 Pi。到额本地规则照常，不会靠连 Pi 才能生效。"
            }
        }
    }
    private func storedLease() -> CommandLease {
        if let data = store.data(forKey: GuardSharedKeys.remoteState), let v = try? JSONDecoder().decode(CommandLease.self, from: data) { return v }
        return CommandLease()
    }
    private func saveLease(_ v: CommandLease) { store.setData(try? JSONEncoder().encode(v), forKey: GuardSharedKeys.remoteState) }
    func clearRemoteRetry() {
        var lease = storedLease()
        if lease.status == .blocked, let c = lease.pending, let raw = store.string(forKey: "guard_remote_pending_raw") {
            lease.clearFailed(pendingRaw: raw, ts: lease.ts); saveLease(lease)
        }
        remoteCommandStatus = "已清除失败标记，其他待办不会丢失。"
    }

    // END-APP-REMOTE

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
