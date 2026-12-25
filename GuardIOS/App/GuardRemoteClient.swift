import Foundation
import GuardCore

/// 主 App 之外的纯 URLSession 调用。只允许在设置中明确配置的 HTTPS（本机地址为 HTTP）访问。
final class GuardRemoteTransport {
    /// Android GuardApp 局域网桥本机实现使用的端点（同一 APK，默认关闭；按配对指令才受控）。

    private static let noRedirect = GuardNoRedirect()
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil; config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config, delegate: noRedirect, delegateQueue: nil)
    }()
    static func send(_ request: PushRequest) async throws -> (Data, Int) {
        var r = URLRequest(url: request.url)
        r.httpMethod = request.method; r.httpBody = request.body; r.timeoutInterval = 12
        for (k, v) in request.headers { r.setValue(v, forHTTPHeaderField: k) }
        let (body, response) = try await session.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else { throw URLError(.badServerResponse) }
        return (body, code)
    }
    /// 给受控安卓的显式局域网桥接使用；不自动发现设备，也不连接未配对地址。
    static func sendCompanion(_ request: PushRequest, host: String, password: String) async throws -> (Data, Int) {
        guard let c = RemoteServerConfig(base: "http://" + host, token: password),
              let port = URLComponents(string: "http://" + host)?.port, port > 0 else { throw URLError(.badURL) }
        guard var q = URLComponents(url: request.url, resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
        q.port = port
        q.queryItems = (q.queryItems ?? []) + [URLQueryItem(name: "token", value: password)]
        guard let url = q.url else { throw URLError(.badURL) }
        var n = URLRequest(url: url); n.httpMethod = request.method; n.httpBody = request.body; n.timeoutInterval = 15
        for (k, v) in request.headers { n.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await session.data(for: n)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else { throw URLError(.badServerResponse) }
        return (data, code)
    }
}

/// 远端原始“断网”命令在 iOS 上只应用 Screen Time shield。对网络的作用是单独的报告，不能在 UI 里写成已经拦截联网。
final class GuardNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
