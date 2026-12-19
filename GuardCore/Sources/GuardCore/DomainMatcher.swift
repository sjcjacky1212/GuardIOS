import Foundation

/// 视频号域名匹配器：精确域名或 .suffix 后缀匹配（大小写无关、忽略结尾点）。
/// 规则来源：GuardConfig.channelsDomains（参与匹配）+ ambiguousDomains（默认不计，includeAmbiguous=true 时计入）。
public struct DomainMatcher: Equatable, Sendable {
    public let exact: Set<String>
    public let suffixes: [String]
    public let ambiguous: Set<String>

    public init(config: GuardConfig, includeAmbiguous: Bool = false) {
        var ex = Set<String>()
        var suf: [String] = []
        for raw in config.channelsDomains {
            let d = DomainMatcher.normalize(raw)
            guard !d.isEmpty else { continue }
            if d.hasPrefix(".") {
                let s = String(d.dropFirst())
                if !s.isEmpty { suf.append(s) }
            } else if d.hasPrefix("*.") {
                suf.append(String(d.dropFirst(2)))
            } else {
                ex.insert(d)
            }
        }
        var amb = Set<String>()
        if includeAmbiguous {
            for a in config.ambiguousDomains {
                let d = DomainMatcher.normalize(a.domain)
                if !d.isEmpty { amb.insert(d) }
            }
        }
        self.exact = ex
        self.suffixes = suf.sorted { $0.count > $1.count }
        self.ambiguous = amb
    }

    public static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while s.hasSuffix(".") { s.removeLast() }
        return s
    }

    public func matches(_ host: String) -> Bool {
        let h = DomainMatcher.normalize(host)
        guard !h.isEmpty else { return false }
        if exact.contains(h) || ambiguous.contains(h) { return true }
        for s in suffixes {
            if h == s || h.hasSuffix("." + s) { return true }
            // 通配 *.suffix：只匹配子域，不匹配 suffix 本身 → 上面 h == s 对 *.suffix 语义略有出入，
            // 这里保持「后缀规则同时匹配自身与子域」，与 .suffix 语义统一（文档化）。
        }
        return false
    }
}

/// DNS 应答 → 域名→IP 映射（含 TTL 过期）。
public struct IPDomainMap: Sendable {
    public struct Entry: Equatable, Sendable {
        public let ip: String
        public var domains: Set<String>
        public var expiresAt: Int64
    }
    private var entries: [String: Entry] = [:]

    public init() {}

    public static func ipv4String(_ bytes: [UInt8]) -> String {
        guard bytes.count == 4 else { return "" }
        return "\(bytes[0]).\(bytes[1]).\(bytes[2]).\(bytes[3])"
    }

    /// 从一条 DNS 应答中提取 A 记录并记录 TTL 过期时刻（秒）。
    public mutating func ingest(answer: DNSMessage, now: Int64) {
        for a in answer.answers {
            guard a.type == 1, let ip = a.ipv4, ip.count == 4 else { continue }
            let ipStr = IPDomainMap.ipv4String(ip)
            let ttl = Int64(a.ttl)
            let exp = now + max(ttl, 0)
            stopTracking(ip: ipStr)
            entries[ipStr] = Entry(ip: ipStr, domains: [DomainMatcher.normalize(a.name)], expiresAt: exp)
        }
    }

    /// 记录一条显式映射（如从 TLS SNI 反推）。
    public mutating func record(ip: String, domain: String, ttl: Int64, now: Int64) {
        let d = DomainMatcher.normalize(domain)
        guard !d.isEmpty else { return }
        stopTracking(ip: ip)
        entries[ip] = Entry(ip: ip, domains: [d], expiresAt: now + max(ttl, 0))
    }

    public mutating func stopTracking(ip: String) { entries[ip] = nil }

    public func domains(for ip: String) -> [String] {
        guard let e = entries[ip] else { return [] }
        return e.domains.sorted()
    }

    public func domains(for ipv4: [UInt8]) -> [String] {
        domains(for: IPDomainMap.ipv4String(ipv4))
    }

    public func contains(_ ip: String) -> Bool { entries[ip] != nil }

    public mutating func purgeExpired(now: Int64) {
        entries = entries.filter { $0.value.expiresAt > now }
    }

    public var count: Int { entries.count }
}
