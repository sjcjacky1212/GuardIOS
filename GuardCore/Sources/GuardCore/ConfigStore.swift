import Foundation

/// finder_domains.json 配置模型（与安卓版共用格式，见技术路线 §2.3）。
public struct AmbiguousDomain: Codable, Equatable, Sendable {
    public var domain: String
    public var note: String
    public init(domain: String, note: String = "") { self.domain = domain; self.note = note }
}

public struct GuardConfig: Codable, Equatable, Sendable {
    public var configVersion: Int
    public var calibratedAt: String
    public var wechatVersion: String
    public var channelsDomains: [String]
    public var ambiguousDomains: [AmbiguousDomain]
    public var byteThresholdPerMin: Int

    public init(configVersion: Int, calibratedAt: String, wechatVersion: String, channelsDomains: [String], ambiguousDomains: [AmbiguousDomain], byteThresholdPerMin: Int) {
        self.configVersion = configVersion
        self.calibratedAt = calibratedAt
        self.wechatVersion = wechatVersion
        self.channelsDomains = channelsDomains
        self.ambiguousDomains = ambiguousDomains
        self.byteThresholdPerMin = byteThresholdPerMin
    }

    enum CodingKeys: String, CodingKey {
        case configVersion = "config_version"
        case calibratedAt = "calibrated_at"
        case wechatVersion = "wechat_version"
        case channelsDomains = "channels_domains"
        case ambiguousDomains = "ambiguous_domains"
        case byteThresholdPerMin = "byte_threshold_per_min"
    }

    /// 缺省字段回退默认值的解码（兼容旧版/手工编辑的 JSON）。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        configVersion = try c.decodeIfPresent(Int.self, forKey: .configVersion) ?? 1
        calibratedAt = try c.decodeIfPresent(String.self, forKey: .calibratedAt) ?? ""
        wechatVersion = try c.decodeIfPresent(String.self, forKey: .wechatVersion) ?? ""
        channelsDomains = try c.decodeIfPresent([String].self, forKey: .channelsDomains) ?? GuardConfig.defaultConfig.channelsDomains
        ambiguousDomains = try c.decodeIfPresent([AmbiguousDomain].self, forKey: .ambiguousDomains) ?? []
        let b = try c.decodeIfPresent(Int.self, forKey: .byteThresholdPerMin) ?? 204800
        byteThresholdPerMin = max(b, 1)
    }

    /// 内置默认配置（与 config/finder_domains.json 同步；W1 校准后改那份 JSON 即可）。
    public static let defaultConfig = GuardConfig(
        configVersion: 1,
        calibratedAt: "2026-12-16",
        wechatVersion: "uncalibrated",
        channelsDomains: ["finder.video.qq.com", "channels.weixin.qq.com"],
        ambiguousDomains: [
            AmbiguousDomain(domain: "mpvideo.qpic.cn", note: "公众号视频，默认不计"),
        ],
        byteThresholdPerMin: 204800
    )

    public static func decode(_ data: Data) throws -> GuardConfig {
        try JSONDecoder().decode(GuardConfig.self, from: data)
    }

    public func encoded() -> Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }

    /// 从 bundle 资源加载（主 App：Bundle.main 根目录的 finder_domains.json；加载失败回退默认）。
    public static func loadDefault(bundle: Bundle = .main) -> GuardConfig {
        guard let url = bundle.url(forResource: "finder_domains", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let cfg = try? GuardConfig.decode(data) else {
            return defaultConfig
        }
        return cfg
    }
}

/// 配置热更新：版本比较 + 校验 + 旧版备份 + 回滚。纯逻辑（不做网络）。
public final class ConfigStore {
    public enum ApplyResult: Equatable, Sendable {
        case applied(GuardConfig)
        case rejectedOlder(Int)      // 候选版本 <= 当前版本
        case rejectedInvalid(String) // 解码失败或校验不通过
    }

    public private(set) var current: GuardConfig
    public private(set) var previous: GuardConfig?
    private let storageURL: URL?

    public init(initial: GuardConfig = .defaultConfig, storageURL: URL? = nil) {
        self.current = initial
        self.storageURL = storageURL
        if let url = storageURL, let data = try? Data(contentsOf: url), let cfg = try? GuardConfig.decode(data) {
            self.current = cfg
        }
    }

    /// 校验候选配置：版本 ≥1、域名非空且格式合法、阈值 >0。
    public static func validate(_ cfg: GuardConfig) -> String? {
        if cfg.configVersion < 1 { return "config_version < 1" }
        if cfg.channelsDomains.isEmpty { return "channels_domains is empty" }
        if cfg.byteThresholdPerMin <= 0 { return "byte_threshold_per_min <= 0" }
        let okChars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-_")
        for raw in cfg.channelsDomains + cfg.ambiguousDomains.map({ $0.domain }) {
            let d = DomainMatcher.normalize(raw)
            if d.isEmpty { return "empty domain" }
            if d.contains(" ") || d.contains("/") || d.contains(":") { return "bad domain: \(raw)" }
            if d.unicodeScalars.contains(where: { !okChars.contains($0) }) { return "bad domain: \(raw)" }
        }
        return nil
    }

    /// 应用候选配置（热更新入口）：校验 → 版本比较 → 备份旧版 → 落盘。
    public func apply(_ candidate: GuardConfig) -> ApplyResult {
        if let reason = ConfigStore.validate(candidate) { return .rejectedInvalid(reason) }
        guard candidate.configVersion > current.configVersion else {
            return .rejectedOlder(candidate.configVersion)
        }
        previous = current
        current = candidate
        if let url = storageURL {
            try? candidate.encoded().write(to: url, options: .atomic)
        }
        return .applied(candidate)
    }

    /// 从 JSON 数据应用（解码失败 = rejectedInvalid）。
    public func apply(json: Data) -> ApplyResult {
        do {
            let cfg = try GuardConfig.decode(json)
            return apply(cfg)
        } catch {
            return .rejectedInvalid("decode failed: \(error)")
        }
    }

    /// 回滚到上一版（没有上一版返回 false）。
    @discardableResult
    public func rollback() -> Bool {
        guard let p = previous else { return false }
        previous = current
        current = p
        if let url = storageURL { try? p.encoded().write(to: url, options: .atomic) }
        return true
    }

    public func matcher(includeAmbiguous: Bool = false) -> DomainMatcher {
        DomainMatcher(config: current, includeAmbiguous: includeAmbiguous)
    }
}
