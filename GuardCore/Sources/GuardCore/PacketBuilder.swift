import Foundation

/// 纯字节级 IPv4/UDP 包构造与解析（从 Tunnel 扩展提取，可在 Windows 单测）。
/// Tunnel 扩展（NEPacketTunnelProvider）只负责 socket/隧道 I/O，报文编解码全部走这里。
public enum PacketTools {
    public static func u16(_ b: [UInt8], _ o: Int) -> UInt16 {
        UInt16(b[o]) << 8 | UInt16(b[o + 1])
    }
    public static func u32BE(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3])
    }

    /// 反码部分和（RFC 1071）；奇数长度时最后一字节左移 8 位参与求和。
    public static func checksum(_ bytes: [UInt8], _ start: Int, _ endExclusive: Int) -> UInt16 {
        var sum: UInt32 = 0
        var i = start
        while i + 1 < endExclusive {
            sum &+= UInt32(bytes[i]) << 8 | UInt32(bytes[i + 1])
            i += 2
        }
        if i < endExclusive { sum &+= UInt32(bytes[i]) << 8 }
        while (sum >> 16) != 0 { sum = (sum & 0xffff) &+ (sum >> 16) }
        return UInt16(~sum & 0xffff)
    }

    /// TCP/UDP 伪首部 + 段 的校验和。
    public static func transportChecksum(src: [UInt8], dst: [UInt8], protocolNumber: UInt8, segment: [UInt8]) -> UInt16 {
        var buf = [UInt8]()
        buf.reserveCapacity(12 + segment.count)
        buf.append(contentsOf: src)
        buf.append(contentsOf: dst)
        buf.append(0)
        buf.append(protocolNumber)
        buf.append(UInt8((segment.count >> 8) & 0xff))
        buf.append(UInt8(segment.count & 0xff))
        buf.append(contentsOf: segment)
        return checksum(buf, 0, buf.count)
    }

    /// 构造一个 IPv4 头（无选项、DF 置位）+ payload 的完整 IP 包。
    public static func buildIPv4(src: [UInt8], dst: [UInt8], protocolNumber: UInt8, ttl: UInt8, id: UInt16, payload: [UInt8]) -> [UInt8] {
        let total = 20 + payload.count
        var p = [UInt8](repeating: 0, count: 20)
        p[0] = 0x45
        p[1] = 0
        p[2] = UInt8((total >> 8) & 0xff)
        p[3] = UInt8(total & 0xff)
        p[4] = UInt8((id >> 8) & 0xff)
        p[5] = UInt8(id & 0xff)
        p[6] = 0x40 // DF
        p[7] = 0
        p[8] = ttl
        p[9] = protocolNumber
        for i in 0..<4 {
            p[12 + i] = src[i]
            p[16 + i] = dst[i]
        }
        let sum = checksum(p, 0, 20)
        p[10] = UInt8((sum >> 8) & 0xff)
        p[11] = UInt8(sum & 0xff)
        return p + payload
    }
}

/// 解析出的 IPv4/UDP（或 TCP 头）信息。
public struct ParsedPacket: Equatable, Sendable {
    public let srcIP: [UInt8]
    public let dstIP: [UInt8]
    public let proto: UInt8
    public let srcPort: UInt16
    public let dstPort: UInt16
    public let payload: [UInt8]
    public init(srcIP: [UInt8], dstIP: [UInt8], proto: UInt8, srcPort: UInt16, dstPort: UInt16, payload: [UInt8]) {
        self.srcIP = srcIP; self.dstIP = dstIP; self.proto = proto
        self.srcPort = srcPort; self.dstPort = dstPort; self.payload = payload
    }
}

public enum PacketParser {
    /// 解析 IPv4 包（仅 IPv4；IPv6/分片/非法长度返回 nil）。
    public static func parse(_ data: Data) -> ParsedPacket? {
        let b = [UInt8](data)
        guard b.count >= 20 else { return nil }
        guard (b[0] >> 4) == 4 else { return nil }
        let ihl = Int(b[0] & 0x0f) * 4
        guard ihl >= 20 else { return nil }
        let total = Int(PacketTools.u16(b, 2))
        guard total >= ihl, total <= b.count else { return nil }
        // 分片包（MF 置位或 offset != 0）不处理：丢弃。
        let fragField = PacketTools.u16(b, 6)
        guard (fragField & 0x3fff) == 0 else { return nil }
        let proto = b[9]
        let srcIP = Array(b[12..<16])
        let dstIP = Array(b[16..<20])
        let l4 = ihl
        guard total >= l4 + 8 else { return nil }
        if proto == 6 {
            guard total >= l4 + 20 else { return nil }
            let dataOffset = Int(b[l4 + 12] >> 4) * 4
            guard dataOffset >= 20, l4 + dataOffset <= total else { return nil }
            let payload = Array(b[(l4 + dataOffset)..<total])
            return ParsedPacket(srcIP: srcIP, dstIP: dstIP, proto: proto,
                                srcPort: PacketTools.u16(b, l4), dstPort: PacketTools.u16(b, l4 + 2), payload: payload)
        }
        if proto == 17 {
            let udpLen = Int(PacketTools.u16(b, l4 + 4))
            guard udpLen >= 8, l4 + udpLen <= total else { return nil }
            let payload = Array(b[(l4 + 8)..<(l4 + udpLen)])
            return ParsedPacket(srcIP: srcIP, dstIP: dstIP, proto: proto,
                                srcPort: PacketTools.u16(b, l4), dstPort: PacketTools.u16(b, l4 + 2), payload: payload)
        }
        return ParsedPacket(srcIP: srcIP, dstIP: dstIP, proto: proto, srcPort: 0, dstPort: 0, payload: [])
    }

    /// 构造 IPv4/UDP 包（DNS 响应封装）。id 由调用方提供（隧道侧递增）。
    public static func buildUDP(srcIP: [UInt8], srcPort: UInt16, dstIP: [UInt8], dstPort: UInt16, payload: [UInt8], id: UInt16) -> [UInt8] {
        var seg = [UInt8](repeating: 0, count: 8)
        seg[0] = UInt8((srcPort >> 8) & 0xff)
        seg[1] = UInt8(srcPort & 0xff)
        seg[2] = UInt8((dstPort >> 8) & 0xff)
        seg[3] = UInt8(dstPort & 0xff)
        let udpLen = 8 + payload.count
        seg[4] = UInt8((udpLen >> 8) & 0xff)
        seg[5] = UInt8(udpLen & 0xff)
        seg += payload
        var sum = PacketTools.transportChecksum(src: srcIP, dst: dstIP, protocolNumber: 17, segment: seg)
        if sum == 0 { sum = 0xffff }
        seg[6] = UInt8((sum >> 8) & 0xff)
        seg[7] = UInt8(sum & 0xff)
        return PacketTools.buildIPv4(src: dstIP, dst: srcIP, protocolNumber: 17, ttl: 64, id: id, payload: seg)
    }
}
