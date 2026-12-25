import Foundation
import GuardCore

/// App Group 与各扩展（Monitor / Tunnel / Shield）共享的键名与值常量。
/// 所有扩展必须使用同一组字面量字符串，任何重命名都要同步修改。
enum SharedKeys {
    /// App Group 容器标识（与 entitlements、project.yml 保持一致）。
    static let appGroup = "group.com.sjcj.guard"

    // MARK: 选择集（FamilyControls）
    /// FamilyActivitySelection 的 JSON 数据（主 App 写，Monitor / Shield 读）。
    static let selection = "selection"

    // MARK: 配额（分钟，Int；<=0 表示不限）
    static let quotaShortMinutes = "quota_short_minutes"
    static let quotaGamesMinutes = "quota_games_minutes"
    static let quotaFinderMinutes = "quota_finder_minutes"
    /// 与 Android 版 2026-12-25 对齐：短视频 + 视频号共用 30 分钟池（Android 覆盖短视频/视频号/小红书/快手/斗鱼）；
    /// iOS 只覆盖能计量的短视频应用合计、finder=视频号隧道。默认值来自 GuardCore。
    static let quotaOtherMinutes = "quota_other_minutes"
    static let quotaShortMinutesDefault = GuardQuotaDefaults.sharedOtherMinutes
    static let quotaGamesMinutesDefault = GuardQuotaDefaults.gamesMinutes
    static let quotaFinderMinutesDefault = GuardQuotaDefaults.sharedOtherMinutes

    // MARK: 推送配置（与 GuardCore.PushConfig 字段一一对应）
    static let barkKey = "bark_key"
    static let ntfyTopic = "ntfy_topic"
    static let wecomKey = "wecom_key"
    static let ntfyServer = "ntfy_server"
    static let ntfyServerDefault = "https://ntfy.sh"

    // MARK: 视频号隧道
    /// 用户期望的隧道开关（Bool，默认 false）。Tunnel / Monitor 可参考。
    static let tunnelEnabled = "tunnel_enabled"
    /// 视频号超额动作："meter"（只计量）或 "block"（超额丢包）。默认 "meter"。
    static let ruleMode = "rule_mode"
    static let ruleModeMeter = "meter"
    static let ruleModeBlock = "block"

    // MARK: 账本与最近事件（JSON）
    /// 主 App 账本（DailyLedger 的 JSON）。视频号扩展（Tunnel 进程）读取并更新 finder 字段。
    static let ledger = "ledger"
    /// 最近事件记录（[LedgerEvent] 的 JSON 数组，新的在前，最多 100 条）。
    static let events = "events"

    // MARK: 扩展侧自有键（Monitor / Tunnel 写入，主 App 只读）
    /// Monitor/Tunnel 待发推送队列（JSON 数组 {title, body, at}），由 Tunnel 进程每 30 秒轮询发送并删除。
    static let pendingPushes = "pending_pushes"
    /// Monitor 阈值日志（JSON 数组 {event, at, date}，最多 200 条）。
    static let thresholdEvents = "threshold_events"
    /// 各来源到额与处理到额的额度（例如 sharedOtherState 是对象，分来源标 maxReachedLimit）。
    static let quotaProgress = "guard_quota_progress"
    /// 可选：只配 Pi 控制地址；独立运行不设也不联网。
    static let remoteBaseURL = "remote_url"
    static let remoteToken = "remote_token"
    /// 安卓自管远程控件（不是 iOS 联网）：同一 Wi-Fi 下把命令用 Broadcast 发给已装 GuardApp 的授权手机。
    static let companionHost = "companion_host"
    static let companionPort = "companion_port"
    static let companionPassword = "companion_secret"
    static let companionPaired = "companion_mode"
    static let companionToken = "remote_token_ios"
    /// Monitor intervalDidStart 时间（Date）。
    static let lastIntervalStart = "last_interval_start"
    /// Monitor intervalDidEnd 时间（Date）。
    static let lastIntervalEnd = "last_interval_end"
    // MARK: 视频号域名配置（热更新）
    /// GuardConfig JSON（Data），主 App 写入、Tunnel 每 10 秒读并重建 DomainMatcher。
    static let finderDomainsJSON = "finder_domains_json"
    /// 可选远程配置 URL（主 App 设置页可写；Tunnel 每小时拉取，版本号只升不降）。
    static let finderDomainsRemoteURL = "finder_domains_remote_url"
}

/// 密钥与 QString 字符串常量（日期格式等），避免魔法字符串散落。
enum GuardFormat {
    /// 账本日期键：yyyy-MM-dd（设备当前时区）。
    static let dateFormat = "yyyy-MM-dd"
}
