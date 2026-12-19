import Foundation

public struct DNSQuestion: Equatable, Sendable {
    public let name: String
    public let type: UInt16
    public let klass: UInt16
    public init(name: String, type: UInt16, klass: UInt16) {
        self.name = name; self.type = type; self.klass = klass
    }
}

public struct DNSAnswer: Equatable, Sendable {
    public let name: String
    public let type: UInt16
    public let klass: UInt16
    public let ttl: UInt32
    /// A 记录（type=1）解析出的 IPv4 地址（4 字节）；非 A 记录为 nil。
    public let ipv4: [UInt8]?
    public let cname: String?
    public init(name: String, type: UInt16, klass: UInt16, ttl: UInt32, ipv4: [UInt8]?, cname: String?) {
        self.name = name; self.type = type; self.klass = klass; self.ttl = ttl; self.ipv4 = ipv4; self.cname = cname
    }
}

public struct DNSMessage: Equatable, Sendable {
    public let id: UInt16
    public let flags: UInt16
    public let isResponse: Bool
    public let rcode: UInt8
    public let questions: [DNSQuestion]
    public let answers: [DNSAnswer]
    public var questionName: String? { questions.first?.name }
    public var isTruncated: Bool { (flags & 0x0200) != 0 }
    public init(id: UInt16, flags: UInt16, questions: [DNSQuestion], answers: [DNSAnswer]) {
        self.id = id; self.flags = flags
        self.isResponse = (flags & 0x8000) != 0
        self.rcode = UInt8(flags & 0x000F)
        self.questions = questions; self.answers = answers
    }
}

/// DNS 报文解析（RFC 1035）：支持名称压缩指针、A/AAAA/CNAME 答案，容忍损坏报文（返回 nil）。
public enum DNSParser {
    public static func parse(_ packet: Data) -> DNSMessage? {
        let b = [UInt8](packet)
        guard b.count >= 12 else { return nil }
        let id = UInt16(b[0]) << 8 | UInt16(b[1])
        let flags = UInt16(b[2]) << 8 | UInt16(b[3])
        let qd = Int(b[4]) << 8 | Int(b[5])
        let an = Int(b[6]) << 8 | Int(b[7])
        var pos = 12
        var questions: [DNSQuestion] = []
        for _ in 0..<min(qd, 16) {
            guard let (name, next) = readName(b, pos) else { return nil }
            pos = next
            guard pos + 4 <= b.count else { return nil }
            let type = UInt16(b[pos]) << 8 | UInt16(b[pos + 1])
            let klass = UInt16(b[pos + 2]) << 8 | UInt16(b[pos + 3])
            pos += 4
            questions.append(DNSQuestion(name: name, type: type, klass: klass))
        }
        var answers: [DNSAnswer] = []
        for _ in 0..<min(an, 64) {
            guard let (name, next) = readName(b, pos) else { break }
            pos = next
            guard pos + 10 <= b.count else { break }
            let type = UInt16(b[pos]) << 8 | UInt16(b[pos + 1])
            let klass = UInt16(b[pos + 2]) << 8 | UInt16(b[pos + 3])
            let ttl = UInt32(b[pos + 4]) << 24 | UInt32(b[pos + 5]) << 16 | UInt32(b[pos + 6]) << 8 | UInt32(b[pos + 7])
            let rdlen = Int(b[pos + 8]) << 8 | Int(b[pos + 9])
            pos += 10
            guard pos + rdlen <= b.count else { break }
            var ipv4: [UInt8]? = nil
            var cname: String? = nil
            if type == 1, rdlen == 4 {
                ipv4 = Array(b[pos..<(pos + 4)])
            } else if type == 5 {
                cname = readName(b, pos)?.0
            }
            answers.append(DNSAnswer(name: name, type: type, klass: klass, ttl: ttl, ipv4: ipv4, cname: cname))
            pos += rdlen
        }
        return DNSMessage(id: id, flags: flags, questions: questions, answers: answers)
    }

    /// 读取一个（可能被压缩的）域名；返回 (小写域名, 游标前进后的位置)。
    public static func readName(_ b: [UInt8], _ start: Int) -> (String, Int)? {
        var labels: [String] = []
        var pos = start
        var jumped = false
        var end = start
        var jumps = 0
        let total = b.count
        while pos < total {
            let len = Int(b[pos])
            if len == 0 {
                if !jumped { end = pos + 1 }
                return (labels.joined(separator: ".").lowercased(), end)
            }
            if (len & 0xC0) == 0xC0 {
                guard pos + 1 < total else { return nil }
                let ptr = Int(((UInt16(b[pos]) & 0x3F) << 8) | UInt16(b[pos + 1]))
                if !jumped { end = pos + 2 }
                jumped = true
                jumps += 1
                if jumps > 32 { return nil }
                pos = ptr
                continue
            }
            guard (len & 0xC0) == 0 else { return nil }
            guard pos + 1 + len <= total else { return nil }
            let bytes = Array(b[(pos + 1)..<(pos + 1 + len)])
            labels.append(String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .ascii) ?? "")
            pos += 1 + len
        }
        return nil
    }

    /// 以查询报文构造 NXDOMAIN 应答（回显 ID 与 question，RD 位保留，RA=1，RCODE=3）。
    /// 输入不是合法查询（<12 字节或 QR=1）返回 nil。
    public static func buildNXDomain(for query: Data) -> Data? {
        let q = [UInt8](query)
        guard q.count >= 12 else { return nil }
        guard (q[2] & 0x80) == 0 else { return nil }
        let qd = Int(q[4]) << 8 | Int(q[5])
        guard qd >= 1 else { return nil }
        // 找到 question 结束位置（不用解析名字，读标签直到 0 再 +4）
        var pos = 12
        var labels = 0
        while pos < q.count, labels < 128 {
            let l = Int(q[pos])
            if l == 0 { pos += 1; break }
            if (l & 0xC0) != 0 { return nil }
            pos += 1 + l
            labels += 1
        }
        guard pos + 4 <= q.count else { return nil }
        let qEnd = pos + 4
        var out = Array(q[0..<qEnd])
        // flags: QR=1, AA=0, TC=0, RD=(原), RA=1, RCODE=3
        out[2] = 0x80 | (q[2] & 0x01) | 0x00
        out[3] = 0x80 | 0x03
        // 只保留 1 个 question（多 question 极罕见，截断到第一个）
        out[4] = 0x00; out[5] = 0x01          // QDCOUNT = 1
        out[6] = 0; out[7] = 0; out[8] = 0; out[9] = 0
        return Data(out)
    }

    /// 构造一个标准的「人为应答」（可选：视频号域名回 NXDOMAIN，或回 0.0.0.0 的 A 记录）。
    public static func buildAnswer(for query: Data, ipv4: [UInt8]?, nxdomain: Bool) -> Data? {
        guard let base = buildNXDomain(for: query) else { return nil }
        guard !nxdomain, let ip = ipv4, ip.count == 4 else { return base }
        var out = [UInt8](base)
        out[3] = 0x80 | 0x00                              // RCODE=0 (NOERROR)
        out[6] = 0; out[7] = 1                            // ANCOUNT=1
        // 答案：指针 0xC00C 指向第一个 question 名字 + A + IN + TTL 60 + RDLEN 4 + IP
        out.append(contentsOf: [0xC0, 0x0C, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x3C, 0x00, 0x04])
        out.append(contentsOf: ip)
        return Data(out)
    }
}
