import XCTest
@testable import GuardCore

final class ConfigStoreTests: XCTestCase {
    func testDecodeSpecExample() throws {
        let json = """
        {"config_version":1,"calibrated_at":"2026-12-xx","wechat_version":"8.0.xx",
         "channels_domains":["finder.video.qq.com","channels.weixin.qq.com"],
         "ambiguous_domains":[{"domain":"mpvideo.qpic.cn","note":"公众号视频，默认不计"}],
         "byte_threshold_per_min":204800}
        """
        let c = try GuardConfig.decode(Data(json.utf8))
        XCTAssertEqual(c.configVersion, 1)
        XCTAssertEqual(c.channelsDomains, ["finder.video.qq.com", "channels.weixin.qq.com"])
        XCTAssertEqual(c.ambiguousDomains.first?.domain, "mpvideo.qpic.cn")
        XCTAssertEqual(c.byteThresholdPerMin, 204800)
    }

    func testDecodeMissingFieldsUseDefaults() throws {
        let c = try GuardConfig.decode(Data("{\"config_version\":3,\"channels_domains\":[\"a.example.com\"]}".utf8))
        XCTAssertEqual(c.configVersion, 3)
        XCTAssertEqual(c.channelsDomains, ["a.example.com"])
        XCTAssertEqual(c.byteThresholdPerMin, 204800)
        XCTAssertTrue(c.ambiguousDomains.isEmpty)
    }

    func testLoadBundledConfigFile() throws {
        let data = try TestSupport.fixtureData("finder_domains", ext: "json")
        let c = try GuardConfig.decode(data)
        XCTAssertEqual(c.channelsDomains, ["finder.video.qq.com", "channels.weixin.qq.com"])
        XCTAssertEqual(c.byteThresholdPerMin, 204800)
    }

    func testHotUpdateVersionRollback() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("guardcore_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let v1 = GuardConfig(configVersion: 1, calibratedAt: "d1", wechatVersion: "8.0.1", channelsDomains: ["a.example.com"], ambiguousDomains: [], byteThresholdPerMin: 1000)
        let v2 = GuardConfig(configVersion: 2, calibratedAt: "d2", wechatVersion: "8.0.2", channelsDomains: ["b.example.com"], ambiguousDomains: [], byteThresholdPerMin: 1000)
        let store = ConfigStore(initial: v1, storageURL: tmp)
        if case .applied = store.apply(v1) { XCTFail("同版本应被拒绝") } else {}
        guard case .applied(let c2) = store.apply(v2) else { return XCTFail("v2 应通过") }
        XCTAssertEqual(c2.configVersion, 2)
        XCTAssertEqual(store.previous, v1)
        // 旧版本（<= 当前）被拒
        if case .rejectedOlder = store.apply(v1) {} else { XCTFail("旧版本应被拒绝") }
        // 回滚
        XCTAssertTrue(store.rollback())
        XCTAssertEqual(store.current.configVersion, 1)
        XCTAssertEqual(store.previous?.configVersion, 2)
        XCTAssertFalse(store.rollback() == false && store.current.configVersion != 2)
    }

    func testInvalidConfigRejected() {
        let store = ConfigStore(initial: .defaultConfig)
        let bad1 = GuardConfig(configVersion: 5, calibratedAt: "", wechatVersion: "", channelsDomains: [], ambiguousDomains: [], byteThresholdPerMin: 1000)
        if case .rejectedInvalid = store.apply(bad1) {} else { XCTFail("空域名应被拒绝") }
        let bad2 = GuardConfig(configVersion: 5, calibratedAt: "", wechatVersion: "", channelsDomains: ["evil.com/path"], ambiguousDomains: [], byteThresholdPerMin: 1000)
        if case .rejectedInvalid = store.apply(bad2) {} else { XCTFail("非法域名应被拒绝") }
        let bad3 = GuardConfig(configVersion: 5, calibratedAt: "", wechatVersion: "", channelsDomains: ["a.com"], ambiguousDomains: [], byteThresholdPerMin: 0)
        if case .rejectedInvalid = store.apply(bad3) {} else { XCTFail("阈值 0 应被拒绝") }
        if case .rejectedInvalid = store.apply(json: Data("not json".utf8)) {} else { XCTFail("坏 JSON 应被拒绝") }
        XCTAssertEqual(store.current.configVersion, 1)
    }

    func testPersistenceAcrossRestart() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("guardcore_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let a = ConfigStore(initial: .defaultConfig, storageURL: tmp)
        let v2 = GuardConfig(configVersion: 2, calibratedAt: "d2", wechatVersion: "8.0.2", channelsDomains: ["b.example.com"], ambiguousDomains: [], byteThresholdPerMin: 500)
        _ = a.apply(v2)
        let b = ConfigStore(initial: .defaultConfig, storageURL: tmp)
        XCTAssertEqual(b.current.configVersion, 2)
        XCTAssertEqual(b.current.channelsDomains, ["b.example.com"])
    }
}
