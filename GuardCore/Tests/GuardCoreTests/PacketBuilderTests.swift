import XCTest
@testable import GuardCore

final class PacketBuilderTests: XCTestCase {
    // 测试向量由独立实现（Python struct + 反码和）交叉验证：
    // - IPv4 头 450000730000000040110000c0a80001c0a80004（校验和字段置 0）→ f924
    // - UDP 伪首部(10.0.0.1→10.0.0.2, proto 17, len 10) + 段(1234→53, len 10, csum 0, "hi") → 7e67
    func testIPv4HeaderChecksumVector() {
        let header: [UInt8] = [0x45,0x00,0x00,0x73,0x00,0x00,0x00,0x00,0x40,0x11,0x00,0x00,0xC0,0xA8,0x00,0x01,0xC0,0xA8,0x00,0x04]
        XCTAssertEqual(PacketTools.checksum(header, 0, 20), 0xF924)
    }

    func testUDPTransportChecksumVector() {
        let src: [UInt8] = [10,0,0,1], dst: [UInt8] = [10,0,0,2]
        var seg: [UInt8] = [0x04,0xD2, 0x00,0x35, 0x00,0x0A, 0x00,0x00, 0x68,0x69]
        XCTAssertEqual(PacketTools.transportChecksum(src: src, dst: dst, protocolNumber: 17, segment: seg), 0x7E67)
    }

    func testOddLengthChecksum() {
        // 单字节 0x01：和 = 0x0100，取反 = 0xFEFF
        XCTAssertEqual(PacketTools.checksum([0x01], 0, 1), 0xFEFF)
    }

    func testBuildUDPRoundTrip() {
        let src: [UInt8] = [10,8,0,1], dst: [UInt8] = [192,168,1,5]
        let payload: [UInt8] = [0xDE,0xAD,0xBE,0xEF]
        let packet = PacketParser.buildUDP(srcIP: src, srcPort: 53, dstIP: dst, dstPort: 5353, payload: payload, id: 0x1234)
        XCTAssertEqual(packet.count, 20 + 8 + payload.count)
        let parsed = PacketParser.parse(Data(packet))
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.srcIP, dst)      // 回包：源=原目标
        XCTAssertEqual(parsed?.dstIP, src)
        XCTAssertEqual(parsed?.proto, 17)
        XCTAssertEqual(parsed?.srcPort, 53)
        XCTAssertEqual(parsed?.dstPort, 5353)
        XCTAssertEqual(parsed?.payload, payload)
        // IP 头字段
        XCTAssertEqual(packet[0], 0x45)          // IPv4, IHL=5
        XCTAssertEqual(packet[1], 0)
        XCTAssertEqual(Int(PacketTools.u16(packet, 2)), packet.count)  // total length
        XCTAssertEqual(PacketTools.u16(packet, 4), 0x1234)             // id
        XCTAssertEqual(packet[6], 0x40)          // DF
        XCTAssertEqual(packet[8], 64)            // TTL
        XCTAssertEqual(packet[9], 17)            // protocol UDP
    }

    func testBuildUDPChecksumVerifiesToZero() {
        // 标准验证：伪首部 + UDP 段（含已写入的校验和字段）的反码和应为 0。
        let src: [UInt8] = [1,2,3,4], dst: [UInt8] = [5,6,7,8]
        let packet = PacketParser.buildUDP(srcIP: src, srcPort: 1000, dstIP: dst, dstPort: 2000, payload: [1,2,3], id: 1)
        let udpRegion = Array(packet[(20)...])
        let sum = PacketTools.transportChecksum(src: Array(packet[12..<16]), dst: Array(packet[16..<20]), protocolNumber: 17, segment: udpRegion)
        XCTAssertEqual(sum, 0)
    }

    func testParseRejectsInvalidPackets() {
        XCTAssertNil(PacketParser.parse(Data()))
        XCTAssertNil(PacketParser.parse(Data(repeating: 0, count: 19)))
        // IPv6（版本 6）
        var v6 = [UInt8](repeating: 0, count: 40); v6[0] = 0x60
        XCTAssertNil(PacketParser.parse(Data(v6)))
        // 分片：MF 置位
        let frag = PacketParser.buildUDP(srcIP: [1,1,1,1], srcPort: 1, dstIP: [2,2,2,2], dstPort: 2, payload: [9], id: 7)
        var fragPacket = frag; fragPacket[6] = 0x20 // MF
        XCTAssertNil(PacketParser.parse(Data(fragPacket)))
        // 截断的 UDP（长度字段超出总长）
        var trunc = frag; trunc[20 + 4] = 0xFF; trunc[20 + 5] = 0xFF
        XCTAssertNil(PacketParser.parse(Data(trunc)))
    }

    func testParseTCP() {
        // 手工构造一个最小 TCP 包（IHL=5，dataOffset=5，payload "AB"）
        var p = [UInt8](repeating: 0, count: 20 + 20 + 2)
        p[0] = 0x45; p[9] = 6
        let total = 20 + 20 + 2
        p[2] = UInt8(total >> 8); p[3] = UInt8(total & 0xff)
        p[8] = 64
        for i in 0..<4 { p[12 + i] = [10,0,0,1][i] }
        for i in 0..<4 { p[16 + i] = [10,0,0,2][i] }
        p[20] = 0x1F; p[21] = 0x90      // src port 8000
        p[22] = 0x00; p[23] = 0x50      // dst port 80
        p[32] = 0x50                    // data offset 5<<4
        p[40] = 0x41; p[41] = 0x42      // payload
        let parsed = PacketParser.parse(Data(p))
        XCTAssertEqual(parsed?.proto, 6)
        XCTAssertEqual(parsed?.srcPort, 0x1F90)
        XCTAssertEqual(parsed?.dstPort, 80)
        XCTAssertEqual(parsed?.payload, [0x41, 0x42])
    }
}
