import XCTest
@testable import GuardCore

final class DNSParserTests: XCTestCase {
    func testParseQuery() throws {
        let q = TestSupport.dnsQuery(id: 0x1234, name: "finder.video.qq.com")
        let m = try XCTUnwrap(DNSParser.parse(q))
        XCTAssertEqual(m.id, 0x1234)
        XCTAssertFalse(m.isResponse)
        XCTAssertEqual(m.questionName, "finder.video.qq.com")
        XCTAssertEqual(m.questions.first?.type, 1)
    }

    func testParseAnswerWithCompression() throws {
        let a = TestSupport.dnsAnswer(id: 7, questionName: "video.example.com", records: [("video.example.com", [10, 0, 0, 8], 300)])
        let m = try XCTUnwrap(DNSParser.parse(a))
        XCTAssertTrue(m.isResponse)
        XCTAssertEqual(m.answers.count, 1)
        XCTAssertEqual(m.answers.first?.ipv4, [10, 0, 0, 8])
        XCTAssertEqual(m.answers.first?.ttl, 300)
    }

    func testParseFixtureAnswer() throws {
        let data = try TestSupport.fixtureData("answer", ext: "bin")
        let m = try XCTUnwrap(DNSParser.parse(data))
        XCTAssertTrue(m.isResponse)
        XCTAssertEqual(m.questionName, "finder.video.qq.com")
        XCTAssertTrue(m.answers.contains { $0.ipv4 == [101, 32, 0, 1] })
    }

    func testBuildNXDomain() throws {
        let q = TestSupport.dnsQuery(id: 0xBEEF, name: "channels.weixin.qq.com")
        let reply = try XCTUnwrap(DNSParser.buildNXDomain(for: q))
        let m = try XCTUnwrap(DNSParser.parse(reply))
        XCTAssertTrue(m.isResponse)
        XCTAssertEqual(m.id, 0xBEEF)
        XCTAssertEqual(m.rcode, 3)
        XCTAssertEqual(m.questionName, "channels.weixin.qq.com")
        XCTAssertTrue(m.answers.isEmpty)
        // 保留 RD 位
        XCTAssertEqual(m.flags & 0x0100, 0x0100)
    }

    func testNXDomainRejectsResponse() {
        let a = TestSupport.dnsAnswer(id: 1, questionName: "x.com", records: [])
        XCTAssertNil(DNSParser.buildNXDomain(for: a))
        XCTAssertNil(DNSParser.buildNXDomain(for: Data([1, 2, 3])))
    }

    func testBuildAnswer() throws {
        let q = TestSupport.dnsQuery(id: 9, name: "video.example.com")
        let d = try XCTUnwrap(DNSParser.buildAnswer(for: q, ipv4: [0, 0, 0, 0], nxdomain: false))
        let m = try XCTUnwrap(DNSParser.parse(d))
        XCTAssertEqual(m.rcode, 0)
        XCTAssertEqual(m.answers.first?.ipv4, [0, 0, 0, 0])
    }

    func testCorruptReturnsNil() {
        XCTAssertNil(DNSParser.parse(Data([0, 1, 2])))
        XCTAssertNil(DNSParser.parse(Data(repeating: 0xFF, count: 40)))
    }
}
