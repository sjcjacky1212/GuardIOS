import XCTest
@testable import GuardCore

final class PushPayloadTests: XCTestCase {
    func testBarkURL() throws {
        let r = try XCTUnwrap(PushPayload.barkRequest(key: "abc123", title: "GuardApp 到额", body: "视频号 今日额度 20 分钟已用完"))
        XCTAssertEqual(r.method, "GET")
        XCTAssertTrue(r.url.absoluteString.hasPrefix("https://api.day.app/abc123/"))
        XCTAssertNil(r.body)
        // 中文被百分号编码，且路径中不含空格或未编码中文
        XCTAssertFalse(r.url.absoluteString.contains(" "))
        XCTAssertTrue(r.url.absoluteString.contains("%E5%88%B0%E9%A2%9D")) // 到额
    }

    func testBarkEscapesSlashes() throws {
        let r = try XCTUnwrap(PushPayload.barkRequest(key: "k", title: "a/b", body: "c?d&e"))
        XCTAssertTrue(r.url.absoluteString.contains("a%2Fb"))
        XCTAssertTrue(r.url.absoluteString.contains("c%3Fd%26e"))
    }

    func testNtfyRequest() throws {
        let r = try XCTUnwrap(PushPayload.ntfyRequest(topic: "mytopic", title: "GuardApp 预警", body: "短视频 32/40 分钟（80%）"))
        XCTAssertEqual(r.method, "POST")
        XCTAssertEqual(r.url.absoluteString, "https://ntfy.sh/mytopic")
        XCTAssertEqual(r.headers["Title"], "GuardApp 预警")
        XCTAssertEqual(String(data: r.body ?? Data(), encoding: .utf8), "GuardApp 预警\n短视频 32/40 分钟（80%）")
        // 自定义服务器与尾斜杠
        let r2 = try XCTUnwrap(PushPayload.ntfyRequest(topic: "t", title: "a", body: "b", server: "https://ntfy.example.com/"))
        XCTAssertEqual(r2.url.absoluteString, "https://ntfy.example.com/t")
    }

    func testWecomRequest() throws {
        let r = try XCTUnwrap(PushPayload.wecomRequest(key: "KEY-123", title: "GuardApp 到额", body: "视频号额度已用完"))
        XCTAssertEqual(r.method, "POST")
        XCTAssertEqual(r.url.absoluteString, "https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=KEY-123")
        XCTAssertEqual(r.headers["Content-Type"], "application/json; charset=utf-8")
        let obj = try JSONSerialization.jsonObject(with: r.body ?? Data()) as? [String: Any]
        // 2026-12-22 与 Android 版同步：企业微信用纯文本，微信里直接显示文字。
        XCTAssertEqual(obj?["msgtype"] as? String, "text")
        let txt = obj?["text"] as? [String: Any]
        XCTAssertEqual(txt?["content"] as? String, "GuardApp 到额\n视频号额度已用完")
        XCTAssertNil(obj?["markdown"])
    }

    func testRequestsOnlyConfiguredChannels() {
        XCTAssertTrue(PushPayload.requests(config: .empty, title: "t", body: "b").isEmpty)
        let cfg = PushConfig(barkKey: "k", ntfyTopic: "", wecomKey: "w")
        let reqs = PushPayload.requests(config: cfg, title: "t", body: "b")
        XCTAssertEqual(reqs.count, 2)
        XCTAssertTrue(reqs.contains { $0.url.host == "api.day.app" })
        XCTAssertTrue(reqs.contains { $0.url.host == "qyapi.weixin.qq.com" })
        let all = PushPayload.requests(config: PushConfig(barkKey: "k", ntfyTopic: "t", wecomKey: "w"), title: "t", body: "b")
        XCTAssertEqual(all.count, 3)
    }

    func testDailyReportText() {
        let text = PushPayload.dailyReportText(date: "2026-12-16", finderMinutes: 12, finderBytes: 1024, shortVideoExceeded: true, gamesExceeded: false, events: ["短视频到额 14:30"])
        XCTAssertTrue(text.contains("视频号：12 分钟"))
        XCTAssertTrue(text.contains("短视频阈值：已到额"))
        XCTAssertTrue(text.contains("游戏阈值：未到额"))
        XCTAssertTrue(text.contains("逐 App 精确时长仅系统"))
    }
}
