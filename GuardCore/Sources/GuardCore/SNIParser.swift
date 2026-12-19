import Foundation

/// TLS ClientHello → SNI（Server Name Indication）纯字节解析。
/// 覆盖：TLS record 头（5 字节）→ Handshake type=1 (ClientHello) → 版本 2 字节 → Random 32 字节
/// → session_id（1+len）→ cipher_suites（2+len）→ compression_methods（1+len）→ extensions（2+len）
/// → 遍历扩展找 type 0x0000（server_name）：server_name_list(2) → name_type(1)=0 host_name + len(2) + 主机名。
/// 注意：ECH（Encrypted Client Hello）会把 SNI 换成外层 "public_name"，此解析器仍返回外层域名；
/// 解析失败/TLS 明文记录（0x14/0x15/0x16 但非 ClientHello）返回 nil。
public enum SNIParser {
    public struct Result: Equatable, Sendable {
        public let serverName: String?
        public let isClientHello: Bool
        public init(serverName: String?, isClientHello: Bool) {
            self.serverName = serverName
            self.isClientHello = isClientHello
        }
    }

    /// 解析一段 TCP payload（从 TLS record 头开始）。不是 ClientHello 或解析失败返回 nil。
    public static func parse(_ data: Data) -> Result? {
        let b = [UInt8](data)
        guard b.count >= 5 else { return nil }
        // TLS record: contentType(1) version(2) length(2)
        guard b[0] == 0x16 else { return nil }            // handshake
        let version = (UInt16(b[1]) << 8) | UInt16(b[2])
        guard version == 0x0301 || version == 0x0302 || version == 0x0303 || version == 0x0304 else { return nil }
        let recordLen = Int(b[3]) << 8 | Int(b[4])
        let recordEnd = min(b.count, 5 + recordLen)
        var pos = 5
        guard pos + 4 <= recordEnd else { return nil }
        guard b[pos] == 0x01 else { return nil }          // ClientHello
        let hsLen = Int(b[pos + 1]) << 16 | Int(b[pos + 2]) << 8 | Int(b[pos + 3])
        let hsEnd = min(recordEnd, pos + 4 + hsLen)
        pos += 4
        guard pos + 34 <= hsEnd else { return nil }       // version(2) + random(32)
        pos += 34
        // session_id
        guard pos + 1 <= hsEnd else { return nil }
        pos += 1 + Int(b[pos])
        // cipher_suites
        guard pos + 2 <= hsEnd else { return nil }
        pos += 2 + Int((UInt16(b[pos]) << 8) | UInt16(b[pos + 1]))
        // compression_methods
        guard pos + 1 <= hsEnd else { return nil }
        pos += 1 + Int(b[pos])
        guard pos + 2 <= hsEnd else { return Result(serverName: nil, isClientHello: true) }
        let extLen = Int((UInt16(b[pos]) << 8) | UInt16(b[pos + 1]))
        pos += 2
        let extEnd = min(hsEnd, pos + extLen)
        while pos + 4 <= extEnd {
            let extType = (UInt16(b[pos]) << 8) | UInt16(b[pos + 1])
            let len = Int((UInt16(b[pos + 2]) << 8) | UInt16(b[pos + 3]))
            pos += 4
            guard pos + len <= extEnd else { break }
            if extType == 0x0000 {
                if let name = parseServerNameExtension(b, pos, len) {
                    return Result(serverName: name, isClientHello: true)
                }
                return Result(serverName: nil, isClientHello: true)
            }
            pos += len
        }
        return Result(serverName: nil, isClientHello: true)
    }

    public static func parseServerName(from data: Data) -> String? {
        parse(data)?.serverName
    }

    public static func isClientHello(_ data: Data) -> Bool {
        parse(data)?.isClientHello ?? false
    }

    private static func parseServerNameExtension(_ b: [UInt8], _ off: Int, _ len: Int) -> String? {
        guard len >= 2 else { return nil }
        let listLen = Int((UInt16(b[off]) << 8) | UInt16(b[off + 1]))
        var p = off + 2
        let end = min(off + len, p + listLen)
        while p + 3 <= end {
            let nameType = b[p]
            let nameLen = Int((UInt16(b[p + 1]) << 8) | UInt16(b[p + 2]))
            p += 3
            guard p + nameLen <= end else { return nil }
            if nameType == 0x00 {
                let bytes = Array(b[p..<(p + nameLen)])
                let s = String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .ascii)
                return s?.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            }
            p += nameLen
        }
        return nil
    }
}
