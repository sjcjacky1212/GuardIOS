import XCTest
@testable import GuardCore

enum TestSupport {
    static func fixtureData(_ name: String, ext: String, subdir: String = "Fixtures") throws -> Data {
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(subdir)
        let url = base.appendingPathComponent("\(name).\(ext)")
        return try Data(contentsOf: url)
    }

    /// 构造一条 TLS ClientHello record（带 SNI host_name），含随机与扩展。
    static func clientHello(host: String, includeECH: Bool = false, extraPadding: Int = 0) -> Data {
        guard let hostBytes = host.data(using: .ascii) else { return Data() }
        var extensions = Data()
        // server_name extension
        var sniEntry = Data()
        sniEntry.append(0x00) // name_type host_name
        sniEntry.append(UInt8(hostBytes.count >> 8)); sniEntry.append(UInt8(hostBytes.count & 0xFF))
        sniEntry.append(hostBytes)
        var sniList = Data()
        sniList.append(UInt8(sniEntry.count >> 8)); sniList.append(UInt8(sniEntry.count & 0xFF))
        sniList.append(sniEntry)
        extensions.append(0x00); extensions.append(0x00)
        extensions.append(UInt8(sniList.count >> 8)); extensions.append(UInt8(sniList.count & 0xFF))
        extensions.append(sniList)
        // supported_versions (0x002b) marker for realism
        extensions.append(contentsOf: [0x00, 0x2b, 0x00, 0x03, 0x02, 0x03, 0x04])
        if includeECH {
            let blob = Data(repeating: 0xAB, count: 16)
            extensions.append(contentsOf: [0xfe, 0x0d])
            extensions.append(UInt8(blob.count >> 8)); extensions.append(UInt8(blob.count & 0xFF))
            extensions.append(blob)
        }
        if extraPadding > 0 {
            extensions.append(contentsOf: [0x00, 0x15])
            extensions.append(UInt8(extraPadding >> 8)); extensions.append(UInt8(extraPadding & 0xFF))
            extensions.append(Data(repeating: 0x00, count: extraPadding))
        }
        var body = Data()
        body.append(contentsOf: [0x03, 0x03])               // client_version TLS1.2
        body.append(Data(repeating: 0x42, count: 32))       // random
        body.append(0x20); body.append(Data(repeating: 0x11, count: 32)) // session_id
        body.append(contentsOf: [0x00, 0x04, 0x13, 0x01, 0x13, 0x02])    // cipher suites
        body.append(contentsOf: [0x01, 0x00])               // compression
        let extLen = UInt16(extensions.count)
        body.append(UInt8(extLen >> 8)); body.append(UInt8(extLen & 0xFF))
        body.append(extensions)
        var hs = Data()
        hs.append(0x01)
        let len = body.count
        hs.append(UInt8((len >> 16) & 0xFF)); hs.append(UInt8((len >> 8) & 0xFF)); hs.append(UInt8(len & 0xFF))
        hs.append(body)
        var rec = Data()
        rec.append(0x16); rec.append(0x03); rec.append(0x01)
        rec.append(UInt8(hs.count >> 8)); rec.append(UInt8(hs.count & 0xFF))
        rec.append(hs)
        return rec
    }

    /// 构造 DNS 查询报文。
    static func dnsQuery(id: UInt16, name: String, type: UInt16 = 1) -> Data {
        var d = Data()
        d.append(UInt8(id >> 8)); d.append(UInt8(id & 0xFF))
        d.append(contentsOf: [0x01, 0x00])          // flags RD
        d.append(contentsOf: [0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        for label in name.split(separator: ".") {
            let b = Array(label.utf8)
            d.append(UInt8(b.count)); d.append(contentsOf: b)
        }
        d.append(0x00)
        d.append(UInt8(type >> 8)); d.append(UInt8(type & 0xFF))
        d.append(contentsOf: [0x00, 0x01])
        return d
    }

    /// 构造 DNS 应答：给定查询标签和 A 记录列表 (name, ipv4, ttl)。
    static func dnsAnswer(id: UInt16, questionName: String, records: [(String, [UInt8], UInt32)]) -> Data {
        var d = Data()
        d.append(UInt8(id >> 8)); d.append(UInt8(id & 0xFF))
        d.append(contentsOf: [0x81, 0x80])
        d.append(contentsOf: [0x00, 0x01])
        let an = UInt16(records.count)
        d.append(UInt8(an >> 8)); d.append(UInt8(an & 0xFF))
        d.append(contentsOf: [0x00, 0x00, 0x00, 0x00])
        func encode(name: String) -> Data {
            var out = Data()
            for label in name.split(separator: ".") { out.append(UInt8(label.utf8.count)); out.append(contentsOf: Array(label.utf8)) }
            out.append(0x00)
            return out
        }
        // question (无压缩)
        d.append(encode(name: questionName))
        d.append(contentsOf: [0x00, 0x01, 0x00, 0x01])
        for (name, ip, ttl) in records {
            // 名称：若与 question 相同用压缩指针 0xC00C
            if name == questionName {
                d.append(contentsOf: [0xC0, 0x0C])
            } else {
                d.append(encode(name: name))
            }
            d.append(contentsOf: [0x00, 0x01, 0x00, 0x01]) // A IN
            d.append(UInt8((ttl >> 24) & 0xFF)); d.append(UInt8((ttl >> 16) & 0xFF)); d.append(UInt8((ttl >> 8) & 0xFF)); d.append(UInt8(ttl & 0xFF))
            d.append(contentsOf: [0x00, 0x04])
            d.append(contentsOf: ip)
        }
        return d
    }
}
