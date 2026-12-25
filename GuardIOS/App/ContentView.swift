import SwiftUI
import FamilyControls
import GuardCore

// MARK: - 根视图：三个 Tab

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TabView {
            ControlTabView()
                .tabItem {
                    Label("管控", systemImage: "shield")
                }
            ReportTabView()
                .tabItem {
                    Label("报表", systemImage: "chart.bar")
                }
            SettingsTabView()
                .tabItem {
                    Label("设置", systemImage: "gear")
                }
        }
    }
}

// MARK: - Tab 1：管控

struct ControlTabView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showPicker = false
    @State private var selectionLoaded = false
    @State private var pickerSelection: FamilyActivitySelection = FamilyActivitySelection()

    var body: some View {
        NavigationStack {
            Form {
                // 授权卡片
                Section {
                    authorizationCard
                } header: {
                    Text("屏幕使用时间授权")
                }

                // 选择集
                Section {
                    selectionRow
                } header: {
                    Text("监控对象")
                } footer: {
                    Text("选择要管控的短视频 App、游戏类别与应用。凭证（Token）在你撤销授权后会失效，需要重新授权并重新选择。")
                        .font(.footnote)
                }

                // 配额
                Section {
                    // 2026-12-22 与 Android 对齐：其他共用（短视频/视频号）35 分钟 + 游戏 20 分钟。
                    quotaRow(for: .sharedOther)
                    quotaRow(for: .games)
                } header: {
                    Text("每日额度")
                } footer: {
                    Text("其他共用（短视频 + 视频号）默认 30 分钟；游戏独立 30 分钟。旧版本保存的额度不自动改写。iOS 没有逐 App 精确计时：共用池汇总短视频阈值与视频号网络活跃分钟，显示是估算值；小红书/快手/斗鱼无法在 iOS 逐 App 计量。额度 ≤ 0 表示不限。")
                        .font(.footnote)
                }

                // 监控注册状态
                Section {
                    HStack {
                        Text("监控注册")
                        Spacer()
                        if let registered = model.monitoringRegistered {
                            Text(registered ? "已注册" : "未注册")
                                .foregroundColor(registered ? .green : .orange)
                        } else {
                            Text("未知").foregroundColor(.secondary)
                        }
                    }
                    if let error = model.monitoringError {
                        Text(error).font(.footnote).foregroundColor(.red)
                    }
                    Button {
                        Task { await model.registerMonitoring() }
                    } label: {
                        Label("重新注册监控", systemImage: "arrow.clockwise")
                    }
                } header: {
                    Text("监控状态")
                }

                // 隧道
                tunnelSection

                // 视频号配置
                Section {
                    Text(model.finderDomainsSummary).font(.footnote).foregroundColor(.secondary)
                    if !model.finderDomains.channelsDomains.isEmpty {
                        Text(model.finderDomains.channelsDomains.joined(separator: "、"))
                            .font(.caption).foregroundColor(.secondary)
                    }
                } header: {
                    Text("视频号域名配置")
                }
            }
            .navigationTitle("管控")
            .sheet(isPresented: $showPicker) {
                NavigationStack {
                    FamilyActivityPicker(selection: $pickerSelection)
                        .navigationTitle("选择要管控的应用")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("取消") { showPicker = false }
                            }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") {
                                    model.selection = pickerSelection
                                    showPicker = false
                                    Task { await model.saveSelection() }
                                }
                            }
                        }
                }
            }
            .onAppear {
                // 每次回到管控 Tab 都刷新展示状态（账本/事件可能已由扩展在两个 Tab 期间更新）；
                // 监控注册只在首次 onAppear 做一次（避免 Tab 切换反复 stop/start）。
                model.refreshAuthorizationStatus()
                model.reloadLedger()
                model.reloadEvents()
                if !selectionLoaded {
                    selectionLoaded = true
                    Task { await model.registerMonitoring() }
                }
            }
        }
    }

    // MARK: 授权卡片

    private var authorizationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: model.authorizationStatus == .approved ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                    .font(.system(size: 30))
                    .foregroundColor(model.authorizationStatus == .approved ? .green : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("授权状态：\(AppModel.authorizationText(model.authorizationStatus))")
                        .font(.headline)
                    Text("需要屏幕使用时间（Family Controls）授权才能管控应用与注册监控")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            if let error = model.authorizationError {
                Text(error).font(.footnote).foregroundColor(.red)
            }
            Button {
                Task { await model.requestAuthorization() }
            } label: {
                HStack {
                    Spacer()
                    Text(model.isRequestingAuthorization ? "授权中…" : (model.authorizationStatus == .approved ? "重新授权" : "授权屏幕使用时间"))
                    Spacer()
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isRequestingAuthorization)
        }
    }

    // MARK: 选择集行

    private var selectionRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("已选范围")
                Spacer()
                Text(model.selectionSummary).foregroundColor(.secondary)
            }
            Button {
                pickerSelection = model.selection
                showPicker = true
            } label: {
                Label("打开应用选择器", systemImage: "square.grid.2x2")
            }
            .disabled(model.authorizationStatus != .approved)
            if model.authorizationStatus != .approved {
                Text("请先完成授权后再选择应用").font(.footnote).foregroundColor(.orange)
            }
            if let warning = model.selectionWarning {
                Text(warning).font(.footnote).foregroundColor(.orange)
            }
        }
    }

    // MARK: 配额行

    private func quotaRow(for category: QuotaCategory) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Stepper(value: quotaBinding(category), in: -10...600, step: 1) {
                HStack {
                    Text(category.title)
                    Spacer()
                    Text("额度 \(model.limitMinutes(for: category)) 分钟/天")
                        .foregroundColor(.secondary)
                }
            }
            .onChange(of: model.limitMinutes(for: category)) { newLimit in
                Task { await model.quotaEditingEnded(category, newLimit: newLimit) }
            }
            HStack {
                let state = model.quotaState(for: category)
                Text("已用 \(model.usedMinutes(for: category)) / \(model.limitMinutes(for: category)) 分钟")
                    .font(.footnote)
                Spacer()
                Text(AppModel.stateTitle(state))
                    .font(.footnote)
                    .foregroundColor(color(for: state))
            }
        }
    }

    private func quotaBinding(_ category: QuotaCategory) -> Binding<Int> {
        Binding(
            get: {
                switch category {
                case .shortVideo: return model.shortVideoMinutes
                case .games: return model.gamesMinutes
                case .finder: return model.finderMinutes
                case .sharedOther: return model.sharedOtherMinutes
                }
            },
            set: { newValue in
                switch category {
                case .shortVideo: model.shortVideoMinutes = newValue
                case .games: model.gamesMinutes = newValue
                case .finder: model.finderMinutes = newValue
                case .sharedOther:
                    model.sharedOtherMinutes = newValue
                    model.shortVideoMinutes = newValue
                    model.finderMinutes = newValue
                }
                model.quotaChanged(category)
            }
        )
    }

    private func color(for state: QuotaState) -> Color {
        switch state {
        case .normal: return .green
        case .warning: return .orange
        case .exceeded: return .red
        }
    }

    // MARK: 隧道区

    private var tunnelSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { model.tunnelEnabled },
                set: { newValue in
                    Task { await model.setTunnelEnabled(newValue) }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("视频号计量隧道")
                    Text("关闭后视频号走 Screen Time 的短视频合计阈值，无法仅识别视频号。网络隧道只识别 DNS，不是抖音或游戏 App 的联网阻断。")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            .disabled(model.tunnelBusy)

            HStack {
                Text("系统状态")
                Spacer()
                Text(TunnelControl.statusText(model.tunnelStatus))
                    .foregroundColor(tunnelStatusColor)
            }
            if model.tunnelBusy {
                HStack {
                    ProgressView()
                    Text("正在处理隧道…").foregroundColor(.secondary)
                }
            }
            Toggle(isOn: Binding(
                get: { model.tunnelRuleBlock },
                set: { newValue in
                    Task { await model.setTunnelRuleBlock(newValue) }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("超额时丢弃视频号 DNS（阻断模式）")
                    Text("只拦截视频号相关 DNS；不是按 App 断网。已缓存 IP、DoH/DoT 可绕过；不能替代 Screen Time 屏蔽。")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            if let error = model.tunnelError {
                Text(error).font(.footnote).foregroundColor(.red)
            }
            if let warning = model.appGroupWarning {
                Text(warning).font(.footnote).foregroundColor(.orange)
            }
        } header: {
            Text("视频号隧道（Network Extension）")
        } footer: {
            Text("首次开启会在系统设置里添加 VPN 配置并弹出授权确认；隧道由系统常驻，负责视频号域名识别、字节计量和日报推送。")
                .font(.footnote)
        }
    }

    private var tunnelStatusColor: Color {
        switch model.tunnelStatus {
        case .some(.connected): return .green
        case .some(.connecting), .some(.reasserting), .some(.disconnecting): return .orange
        case .some(.disconnected): return .primary
        case .some(.invalid): return .red
        default: return .secondary
        }
    }
}

// MARK: - Tab 2：报表

struct ReportTabView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("精确逐 App 时长仅系统报表（DeviceActivityReport 扩展）可见；本页展示的是阈值事件账本与视频号网络侧账本，不会上报更细的时长。")
                        .font(.footnote).foregroundColor(.secondary)
                }

                // 今日各账本
                Section {
                    ledgerRow(title: "其他共用（短视频+视频号）", minutes: model.usedMinutes(for: .sharedOther), limit: model.limitMinutes(for: .sharedOther))
                    ledgerRow(title: "游戏", minutes: model.usedMinutes(for: .games), limit: model.limitMinutes(for: .games))
                    ledgerRow(title: "· 其中短视频", minutes: model.usedMinutes(for: .shortVideo), limit: model.limitMinutes(for: .shortVideo))
                    ledgerRow(title: "· 其中视频号", minutes: model.todayLedger.finder.minutes, limit: model.limitMinutes(for: .finder))
                    HStack {
                        Text("视频号网络侧字节")
                        Spacer()
                        Text(byteText(model.todayLedger.finder.bytes)).foregroundColor(.secondary)
                    }
                    HStack {
                        Text("规则模式")
                        Spacer()
                        Text(model.todayLedger.finder.thresholdMode == SharedKeys.ruleModeBlock ? "超额丢包" : "只计量")
                            .foregroundColor(.secondary)
                    }
                } header: {
                    Text("今日账本（\(model.todayLedger.date.isEmpty ? "等待首次写入" : model.todayLedger.date)）")
                }

                // 最近事件
                Section {
                    if model.recentEvents.isEmpty {
                        Text("还没有阈值事件记录").foregroundColor(.secondary)
                    } else {
                        ForEach(Array(model.recentEvents.prefix(30))) { event in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(event.categoryTitle).bold()
                                    Text(event.levelTitle)
                                        .font(.footnote)
                                        .foregroundColor(event.level == "exceeded" ? .red : .orange)
                                    Spacer()
                                    Text(event.date).font(.caption).foregroundColor(.secondary)
                                }
                                if !event.message.isEmpty {
                                    Text(event.message).font(.footnote).foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    Text("阈值事件最近记录")
                } footer: {
                    Text("由 Monitor 扩展在 80% 预警 / 100% 到额时写入；新的在前，最多保留 100 条。")
                        .font(.footnote)
                }

                // 推送测试
                Section {
                    Button {
                        model.sendTestPush()
                    } label: {
                        HStack {
                            if model.isSendingTestPush {
                                ProgressView()
                                Text("发送中…")
                            } else {
                                Label("发送测试推送", systemImage: "paperplane")
                            }
                        }
                    }
                    .disabled(model.isSendingTestPush)
                    if let result = model.lastPushResult {
                        Text(result).font(.footnote).foregroundColor(result.contains("失败") ? .red : .green)
                    }
                    if model.pushConfig.barkKey.isEmpty && model.pushConfig.ntfyTopic.isEmpty && model.pushConfig.wecomKey.isEmpty {
                        Text("尚未配置推送通道，请到“设置”页填写 Bark Key / ntfy 主题 / 企业微信 Key。")
                            .font(.footnote).foregroundColor(.orange)
                    }
                } header: {
                    Text("推送测试（主 App 降级补报）")
                } footer: {
                    Text("主 App 打开时可用 URLSession 直接发推送（VPN 未运行时的降级通道）。测试推送仅手动触发。")
                        .font(.footnote)
                }

                Button {
                    model.reloadLedger()
                    model.reloadEvents()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
            }
            .navigationTitle("报表")
        }
    }

    private func ledgerRow(title: String, minutes: Int, limit: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(limit > 0 ? "\(minutes) 分钟" : "已用 \(minutes) 分钟")
                .bold()
            Text("/ \(limit) 分钟")
                .font(.footnote).foregroundColor(.secondary)
        }
    }

    private func byteText(_ bytes: Int) -> String {
        if bytes >= 1_048_576 { return String(format: "%.2f MB", Double(bytes) / 1_048_576.0) }
        if bytes >= 1024 { return String(format: "%.1f KB", Double(bytes) / 1024.0) }
        return "\(bytes) B"
    }
}

// MARK: - Tab 3：设置

struct SettingsTabView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Bark Key（例如 xxxxx，留空不使用）", text: $model.pushConfig.barkKey)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    TextField("ntfy 主题（例如 guard-abc，留空不使用）", text: $model.pushConfig.ntfyTopic)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    TextField("企业微信机器人 Key（留空不使用）", text: $model.pushConfig.wecomKey)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    HStack {
                        Text("ntfy 服务器")
                        Spacer()
                        TextField("https://ntfy.sh", text: $model.pushConfig.ntfyServer)
                            .multilineTextAlignment(.trailing)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .keyboardType(.URL)
                    }
                    Button {
                        model.savePushConfig()
                    } label: {
                        Label("保存推送配置", systemImage: "square.and.arrow.down")
                    }
                    if let result = model.lastPushResult {
                        Text(result).font(.footnote).foregroundColor(.secondary)
                    }
                } header: {
                    Text("推送配置")
                } footer: {
                    Text("三个推送通道可同时启用；由 GuardCore 生成请求，主 App 测试发送或由隧道/监控扩展发送。Key 保存在本机 App Group 内，不上传。")
                        .font(.footnote)
                }

                Section {
                    HStack {
                        Text("远程 URL")
                        Spacer()
                        Text(model.finderDomainsRemoteURL.isEmpty ? "未设置" : model.finderDomainsRemoteURL)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    TextField("https://…（留空不启用）", text: $model.finderDomainsRemoteURL)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .keyboardType(.URL)
                    Button {
                        model.saveFinderDomainsRemoteURL()
                    } label: {
                        Label("保存远程 URL", systemImage: "square.and.arrow.down")
                    }
                } header: {
                    Text("视频号域名配置（可选远程更新）")
                } footer: {
                    Text("Tunnel 每 1 小时拉取该 URL 的 finder_domains.json，校验通过且版本号不降级才写入 App Group（finder_domains_json）。留空并保存 = 移除。")
                        .font(.footnote)
                }

                Section {
                    HStack {
                        Text("App Group ID")
                        Spacer()
                        Text(model.store.suiteName).foregroundColor(.secondary)
                    }
                    HStack {
                        Text("存储状态")
                        Spacer()
                        Text(model.store.isUsingAppGroup ? "App Group 正常" : "已降级到本机默认存储")
                            .foregroundColor(model.store.isUsingAppGroup ? .green : .orange)
                    }
                    if let warning = model.appGroupWarning {
                        Text(warning).font(.footnote).foregroundColor(.orange)
                    }
                    Button {
                        model.loadSelection()
                        model.reloadLedger()
                        model.reloadEvents()
                        model.refreshAuthorizationStatus()
                        model.refreshTunnelStatus()
                    } label: {
                        Label("重新读取 App Group 数据", systemImage: "arrow.clockwise")
                    }
                } header: {
                    Text("数据存储")
                }

                Section {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text(appVersion).foregroundColor(.secondary)
                    }
                    HStack {
                        Text("系统")
                        Spacer()
                        Text("\(DeviceInfo.systemName) \(DeviceInfo.systemVersion) · \(DeviceInfo.modelName)").foregroundColor(.secondary)
                    }
                } header: {
                    Text("关于")
                }

                Section {
                    NavigationLink {
                        GuardRemoteSettingsView()
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("远程控制与外部执行")
                            Text(model.companionPaired ? "已选择安卓桥接（非本机联网）" : (model.remoteRefreshNeeded ? "Pi 开关已启用" : "未启用 · 可选")).font(.footnote).foregroundColor(.secondary)
                        }
                    }
                } header: { Text("可选远程能力") }

                Section {
                    Text("1. iOS 没有无障碍读屏接口，视频号只能通过网络侧（隧道 DNS/SNI/字节）识别，微信聊天/支付/朋友圈不受影响。")
                    Text("2. DeviceActivity 只提供阈值事件（到 80% 预警、100% 到额），无法读取任意时刻的逐 App 精确时长；逐 App 精确报表只能由 DeviceActivityReport 扩展在系统托管视图内展示。")
                    Text("3. 阈值事件、视频号账本由扩展写入 App Group；主 App 仅在打开时展示与补报。")
                    Text("4. iOS 不能按应用拦截联网。网络隧道只拦截识别到的视频号 DNS，不能阻断抖音、游戏 App 的联网。网络按钮控制的是 Screen Time 屏蔽；Android 执行需用受控安卓自己的 VPN 或 Pi。自用授权可在系统里关闭；MDM 才能强制监管。")
                    Text("5. 微信大版本更新后视频号域名可能变化，需要重跑校准并更新配置。")
                    Text("6. 需要付费 Apple Developer Program（Family Controls 能力）与真机联调；模拟器看不到真实用量。")
                } header: {
                    Text("设备端说明 / 已知限制")
                } footer: {
                    Text("GuardIOS 仅在本机运行，不做账号登录，不收集使用数据。")
                        .font(.footnote)
                }
            }
            .navigationTitle("设置")
            .onDisappear {
                // 离开设置页时自动保存推送配置，避免用户忘记点“保存”。
                model.savePushConfig()
                // 远程 URL 也在离开时保存；空输入等同移除该 key。
                model.saveFinderDomainsRemoteURL()
            }
        }
    }

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }
}

// MARK: - 设备信息（无 UIKit 依赖的简单封装）

enum DeviceInfo {
    static var modelName: String {
        #if targetEnvironment(simulator)
        return "模拟器"
        #else
        return "iPhone"
        #endif
    }

    static var systemName: String {
        #if os(iOS)
        return "iOS"
        #else
        return "Apple OS"
        #endif
    }

    static var systemVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }
}
