import Foundation
// 不 import FoundationNetworking：URLSession 的网络发送留给真机 / 主 App，这里只构造请求体。

public struct PushConfig: Codable, Equatable, Sendable {
    public var barkKey: String
    public var ntfyTopic: String
    public var wecomKey: String
    /// ntfy 服务地址（默认公共服务器；自建 ntfy 换成自己的域名）。
    public var ntfyServer: String

    public init(barkKey: String = "", ntfyTopic: String = "", wecomKey: String = "", ntfyServer: String = "https://ntfy.sh") {
        self.barkKey = barkKey; self.ntfyTopic = ntfyTopic; self.wecomKey = wecomKey; self.ntfyServer = ntfyServer
    }

    public static let empty = PushConfig()
    public var hasAnyChannel: Bool { !barkKey.isEmpty || !ntfyTopic.isEmpty || !wecomKey.isEmpty }
}

public struct PushRequest: Equatable, Sendable {
    public let url: URL
    public let method: String
    public let headers: [String: String]
    public let body: Data?
    public init(url: URL, method: String = "POST", headers: [String: String] = [:], body: Data? = nil) {
        self.url = url; self.method = method; self.headers = headers; self.body = body
    }
}

/// Bark / ntfy / 企业微信机器人 三种通道的请求体构造（格式与 Android PushManager 对齐）。
public enum PushPayload {
    /// 企业微信 webhook key 长度（校验用）。
    public static let wecomKeyLength = 36

    /// Bark：Web API GET https://api.day.app/<key>/<title>/<body>（路径段百分号编码，空格用 %20）。
    public static func barkURL(key: String, title: String, body: String, server: String = "https://api.day.app") -> URL? {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return nil }
        return URL(string: "\(server)/\(encodePath(k))/\(encodePath(title))/\(encodePath(body))")
    }

    public static func barkRequest(key: String, title: String, body: String) -> PushRequest? {
        guard let u = barkURL(key: key, title: title, body: body) else { return nil }
        return PushRequest(url: u, method: "GET", headers: [:], body: nil)
    }

    /// ntfy：POST <server>/<topic>，Header Title=<title>，正文 "<title>\n<body>"（UTF-8）。
    public static func ntfyRequest(topic: String, title: String, body: String, server: String = "https://ntfy.sh") -> PushRequest? {
        let t = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        var base = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard let u = URL(string: "\(base)/\(encodePath(t))") else { return nil }
        let text = "\(title)\n\(body)"
        return PushRequest(url: u, method: "POST",
                           headers: ["Title": title, "Content-Type": "text/plain; charset=utf-8"],
                           body: Data(text.utf8))
    }

    /// 企业微信机器人：POST https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=<key>。
    /// 2026-12-22 与 Android 版同步：改 `msgtype: text`（微信里直接显示纯文字，不再出现「暂不支持此消息类型」链接）。
    public static func wecomRequest(key: String, title: String, body: String) -> PushRequest? {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty, let u = URL(string: "https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=\(k)") else { return nil }
        let payload: [String: Any] = ["msgtype": "text", "text": ["content": "\(title)\n\(body)"]]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return nil }
        return PushRequest(url: u, method: "POST",
                           headers: ["Content-Type": "application/json; charset=utf-8"],
                           body: data)
    }

    /// 依据配置返回需要发送的全部请求（可并发多个通道）。
    public static func requests(config: PushConfig, title: String, body: String) -> [PushRequest] {
        var out: [PushRequest] = []
        if let r = barkRequest(key: config.barkKey, title: title, body: body) { out.append(r) }
        if let r = ntfyRequest(topic: config.ntfyTopic, title: title, body: body, server: config.ntfyServer.isEmpty ? "https://ntfy.sh" : config.ntfyServer) { out.append(r) }
        if let r = wecomRequest(key: config.wecomKey, title: title, body: body) { out.append(r) }
        return out
    }

    /// 日报文本（阈值事件 + 视频号分钟账；受 Studio 沙箱限制，不报逐 App 精确秒数）。
    public static func dailyReportText(date: String, finderMinutes: Int, finderBytes: Int, shortVideoExceeded: Bool, gamesExceeded: Bool, events: [String] = []) -> String {
        var lines: [String] = []
        lines.append("GuardApp 日报 \(date)")
        lines.append("视频号：\(finderMinutes) 分钟（\(finderBytes) 字节）")
        lines.append("短视频阈值：\(shortVideoExceeded ? "已到额" : "未到额")；游戏阈值：\(gamesExceeded ? "已到额" : "未到额")（仅阈值事件，非精确秒数）")
        if !events.isEmpty { lines.append("今日事件：\(events.joined(separator: "；"))") }
        lines.append("注：逐 App 精确时长仅系统屏幕使用时间/报表可见，本日报不含该数据。")
        return lines.joined(separator: "\n")
    }

    /// RFC 3986 unreserved 之外的字节全部百分号编码（含 "/"，适合路径段）。
    static func encodePath(_ s: String) -> String {
        var out = ""
        for byte in s.utf8 {
            switch byte {
            case 0x41...0x5A, 0x61...0x7A, 0x30...0x39, 0x2D, 0x2E, 0x5F, 0x7E:
                out.append(Character(UnicodeScalar(byte)))
            default:
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }
}
