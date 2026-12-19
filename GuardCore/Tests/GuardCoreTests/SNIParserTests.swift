import XCTest
@testable import GuardCore

final class SNIParserTests: XCTestCase {
    func testBasicClientHello() throws {
        let hello = TestSupport.clientHello(host: "finder.video.qq.com")
        let r = try XCTUnwrap(SNIParser.parse(hello))
        XCTAssertTrue(r.isClientHello)
        XCTAssertEqual(r.serverName, "finder.video.qq.com")
        XCTAssertEqual(SNIParser.parseServerName(from: hello), "finder.video.qq.com")
    }

    func testUppercaseAndTrailingDotNormalized() {
        let hello = TestSupport.clientHello(host: "Channels.Weixin.QQ.com.")
        XCTAssertEqual(SNIParser.parseServerName(from: hello), "channels.weixin.qq.com")
    }

    func testPaddingAndECHStillParse() {
        let hello = TestSupport.clientHello(host: "finder-api.weixin.qq.com", includeECH: true, extraPadding: 200)
        XCTAssertEqual(SNIParser.parseServerName(from: hello), "finder-api.weixin.qq.com")
    }

    func testNonTLSReturnsNil() {
        XCTAssertNil(SNIParser.parseServerName(from: Data("GET / HTTP/1.1\r\nHost: finder.video.qq.com\r\n".utf8)))
        XCTAssertNil(SNIParser.parseServerName(from: Data()))
        XCTAssertFalse(SNIParser.isClientHello(Data([0x16, 0x03, 0x01, 0x00, 0x05, 0x02, 0x00, 0x00, 0x01, 0x00]))) // ServerHello -> 非 ClientHello
        XCTAssertFalse(SNIParser.isClientHello(Data([0x17, 0x03, 0x03, 0x00, 0x05, 0x01, 0x00, 0x00, 0x00, 0x00]))) // application data
    }

    func testTruncatedRecordReturnsNil() {
        let hello = TestSupport.clientHello(host: "finder.video.qq.com")
        let truncated = hello.prefix(20)
        XCTAssertNil(SNIParser.parseServerName(from: Data(truncated)))
    }

    func testFixtureClientHello() throws {
        // 夹具来自 tshark 导出 / 合成（见 Fixtures/README.md）：真实 WireGuard 握手字节（WireGuard 不是 TLS？）——
        // 文件名 hello_finder.bin 为真实客户端 Hello 样本（从抓包导出 tcp payload）
        let data = try TestSupport.fixtureData("hello_finder", ext: "bin")
        XCTAssertEqual(SNIParser.parseServerName(from: data), "finder.video.qq.com")
    }

    func testFixtureRealClientHello() throws {
        let data = try TestSupport.fixtureData("hello_wechat", ext: "bin")
        XCTAssertEqual(SNIParser.parseServerName(from: data), "channels.weixin.qq.com")
    }
}
