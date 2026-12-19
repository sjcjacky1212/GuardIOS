import XCTest
@testable import GuardCore

final class DomainMatcherTests: XCTestCase {
    let cfg = GuardConfig(configVersion: 1, calibratedAt: "2026-12-16", wechatVersion: "x",
        channelsDomains: ["finder.video.qq.com", "channels.weixin.qq.com", ".finder-cdn.qq.com"],
        ambiguousDomains: [AmbiguousDomain(domain: "mpvideo.qpic.cn", note: "公众号视频")], byteThresholdPerMin: 204800)

    func testExactMatch() {
        let m = DomainMatcher(config: cfg)
        XCTAssertTrue(m.matches("finder.video.qq.com"))
        XCTAssertTrue(m.matches("FINDER.VIDEO.QQ.COM"))
        XCTAssertTrue(m.matches("channels.weixin.qq.com."))
        XCTAssertFalse(m.matches("finder.video.qq.com.evil.com"))
        XCTAssertFalse(m.matches("mpvideo.qpic.cn"))   // ambiguous 默认不计
    }

    func testSuffixMatch() {
        let m = DomainMatcher(config: cfg)
        XCTAssertTrue(m.matches("v1.finder-cdn.qq.com"))
        XCTAssertTrue(m.matches("finder-cdn.qq.com"))
        XCTAssertFalse(m.matches("xfinder-cdn.qq.com"))
    }

    func testAmbiguousIncludedWhenAsked() {
        let m = DomainMatcher(config: cfg, includeAmbiguous: true)
        XCTAssertTrue(m.matches("mpvideo.qpic.cn"))
    }

    func testDefaultsDoNotMatchChatDomains() {
        let m = DomainMatcher(config: .defaultConfig)
        for d in ["mp.weixin.qq.com", "wx.qlogo.cn", "mmbiz.qpic.cn", "short.weixin.qq.com", "res.wx.qq.com", "szextshort.weixin.qq.com"] {
            XCTAssertFalse(m.matches(d), d)
        }
        XCTAssertTrue(m.matches("finder.video.qq.com"))
        XCTAssertTrue(m.matches("channels.weixin.qq.com"))
    }

    func testIPDomainMapTTL() {
        var map = IPDomainMap()
        let ans = TestSupport.dnsAnswer(id: 1, questionName: "finder.video.qq.com", records: [("finder.video.qq.com", [101, 32, 0, 1], 60)])
        let msg = DNSParser.parse(ans)!
        map.ingest(answer: msg, now: 1000)
        XCTAssertEqual(map.domains(for: [101, 32, 0, 1]), ["finder.video.qq.com"])
        XCTAssertEqual(map.domains(for: "101.32.0.1"), ["finder.video.qq.com"])
        map.purgeExpired(now: 1059)
        XCTAssertEqual(map.count, 1)
        map.purgeExpired(now: 1060)
        XCTAssertEqual(map.count, 0)   // 过期：按 TTL 1879 秒后清掉
        XCTAssertTrue(map.domains(for: [101, 32, 0, 1]).isEmpty)
    }

    func testIPDomainMapCNAMERecordAndReingest() {
        var map = IPDomainMap()
        map.record(ip: "1.2.3.4", domain: "Finder.Video.QQ.com.", ttl: 30, now: 100)
        XCTAssertEqual(map.domains(for: "1.2.3.4"), ["finder.video.qq.com"])
        map.record(ip: "1.2.3.4", domain: "other.example.com", ttl: 30, now: 100)
        XCTAssertEqual(map.domains(for: "1.2.3.4"), ["other.example.com"])
    }
}
