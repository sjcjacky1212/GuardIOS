import Foundation
import GuardCore

var fails = 0
func check(_ cond: Bool, _ msg: String) { if !cond { fails += 1; print("FAIL: \(msg)") } else { print("ok: \(msg)") } }

// 1. QuotaEngine state machine
let e = QuotaEngine(limitMinutes: 40)
check(e.state(usedMinutes: 31) == .normal, "31/40 normal")
check(e.state(usedMinutes: 32) == .warning, "32/40 warning (80%)")
check(e.state(usedMinutes: 40) == .exceeded, "40/40 exceeded")
check(QuotaEngine(limitMinutes: 0).state(usedMinutes: 999) == .normal, "limit 0 unlimited")
check(QuotaEngine(limitMinutes: -5).state(usedMinutes: 999) == .normal, "negative limit unlimited")
check(QuotaEngine(limitMinutes: 2).warningMinutes == 1, "warningMinutes 2->1")
check(QuotaEngine(limitMinutes: 0).warningMinutes == nil, "warningMinutes nil for unlimited")
check(QuotaEngine.state(usedSeconds: 480, limitSeconds: 600) == .warning, "seconds 480/600 warning")
check(QuotaEngine.state(usedSeconds: 600, limitSeconds: 600) == .exceeded, "seconds 600/600 exceeded")
check(QuotaEngine.state(usedSeconds: 100, limitSeconds: 0) == .normal, "seconds unlimited")

// 2. ActiveMinuteBucket: 60s buckets, threshold 1 byte
var b = ActiveMinuteBucket(bytesPerBucket: 1)
b.feed(ts: 0, len: 1)          // bucket 0
b.feed(ts: 59, len: 1)         // same bucket
b.feed(ts: 60, len: 1)         // bucket 1 -> settles bucket 0 => 1 min
check(b.activeMinutes == 1, "after entering new bucket activeMinutes 1")
b.flush()                      // settle bucket 1 => 2
check(b.activeMinutes == 2, "after flush 2")
check(b.totalBytes == 3, "totalBytes 3")
// empty bucket not counted: jump from bucket 1 to 5 with bytes => settle bucket 1 (1), bucket 5 pending
var b2 = ActiveMinuteBucket(bytesPerBucket: 1)
b2.feed(ts: 0, len: 1); b2.feed(ts: 300, len: 1)
check(b2.activeMinutes == 1, "empty buckets not counted; only bucket0 settled")
b2.flush(); check(b2.activeMinutes == 2, "flush bucket5")
// bytesPerBucket 204800: 10 x 204800 -> 10 min
var b3 = ActiveMinuteBucket(bytesPerBucket: 204800)
for i in 0..<10 { b3.feed(ts: Int64(i*60), len: 204800) }
b3.flush(); check(b3.activeMinutes == 10, "10 full buckets = 10 min")
// small traffic under threshold: 0 min
var b4 = ActiveMinuteBucket(bytesPerBucket: 204800)
for i in 0..<10 { b4.feed(ts: Int64(i*60), len: 100) }
b4.flush(); check(b4.activeMinutes == 0, "small traffic 0 min")

// 3. DomainMatcher with default config
let cfg = GuardConfig.defaultConfig
let m = DomainMatcher(config: cfg)
check(m.matches("finder.video.qq.com"), "finder.video.qq.com matches")
check(m.matches("channels.weixin.qq.com"), "channels.weixin.qq.com matches")
check(m.matches("FINDER.VIDEO.QQ.COM."), "case/trailing dot normalized")
check(!m.matches("wx.qq.com"), "wx.qq.com not matched")
check(!m.matches("channels.weixin.qq.com.evil.com"), "suffix attack not matched")

// 4. PushPayload channels
let pc = PushConfig(barkKey: "k", ntfyTopic: "t", wecomKey: "", ntfyServer: "https://ntfy.sh")
let reqs = PushPayload.requests(config: pc, title: "T", body: "B")
check(reqs.count == 2, "bark+ntfy = 2 requests")

// 5. Config version semantics: higher version accepted, lower/equal rejected
var cs = ConfigStore(initial: cfg, storageURL: URL(fileURLWithPath: "/tmp/guardios_smoke_cfg_\(getpid()).json"))
let v1 = GuardConfig(configVersion: 1, calibratedAt: "x", wechatVersion: "v", channelsDomains: ["a.example"], ambiguousDomains: [], byteThresholdPerMin: 204800)
let v2 = GuardConfig(configVersion: 2, calibratedAt: "x", wechatVersion: "v", channelsDomains: ["b.example"], ambiguousDomains: [], byteThresholdPerMin: 204800)
let r2 = cs.apply(v2)
check(cs.current.configVersion == 2, "apply v2 accepted (result=\(r2))")
let r1 = cs.apply(v1)
check(cs.current.configVersion == 2, "apply v1 rejected after v2 (result=\(r1))")
check(cs.current.channelsDomains == ["b.example"], "v2 domains retained")

// 6. config/finder_domains.json on disk decodes and matches GuardConfig.defaultConfig
let repoConfig = URL(fileURLWithPath: "..").appendingPathComponent("config/finder_domains.json")
if let data = try? Data(contentsOf: repoConfig), let disk = try? GuardConfig.decode(data) {
    check(disk.configVersion == GuardConfig.defaultConfig.configVersion, "repo config_version == defaultConfig")
    check(disk.channelsDomains == GuardConfig.defaultConfig.channelsDomains, "repo channels_domains == defaultConfig")
} else { fails += 1; print("FAIL: cannot decode config/finder_domains.json from \(repoConfig.path)") }
// 7. checkFinderQuotaEvents 的等价幂等语义（DailyQuotaLedger.update：同状态只升级一次、notifiedLevel 只升不降）
//    Tunnel.checkFinderQuotaEvents 每秒会重复调用，靠 warningFiredDate / lastFinderEventDate 防抖；
//    这里验证 GuardCore 里的「升级判定」本身也幂等（同一用量反复 update 只返回一次升级）。
var ledger = DailyQuotaLedger(date: "2026-12-21", limits: [.finder: 10])
let firstWarning = ledger.update(category: .finder, used: 8)
check(firstWarning.count == 1 && firstWarning[0].1 == .warning, "8/10 first update -> warning (升级一次)")
check(ledger.update(category: .finder, used: 8).isEmpty, "8/10 repeated update -> no event (幂等)")
check(ledger.update(category: .finder, used: 9).isEmpty, "9/10 still no event (level 不重复)")
let firstExceeded = ledger.update(category: .finder, used: 10)
check(firstExceeded.count == 1 && firstExceeded[0].1 == .exceeded, "10/10 -> exceeded (升级一次)")
check(ledger.update(category: .finder, used: 10).isEmpty && ledger.update(category: .finder, used: 15).isEmpty,
      "exceeded repeated update -> no event (幂等)")
check(ledger.exceedCount == 1, "exceedCount == 1 (exceeded 只计一次)")
check(ledger.update(category: .finder, used: 3).isEmpty, "used 降到 3 也不回落 (notifiedLevel 只升不降)")
check(ledger.level(.finder) == 2, "level stays 2 after drop")

// 7b. 2026-12-22 Android 版共用池：other_shared 35 分钟（80% = 28 分钟）；游戏独立 20 分钟。
var pool = DailyQuotaLedger(date: "2026-12-22", limits: [.sharedOther: 35, .games: 20])
check(pool.update(category: .sharedOther, used: 27).isEmpty, "sharedOther 27/35 -> normal")
check(pool.update(category: .sharedOther, used: 28).map { $0.1 } == [QuotaState.warning], "sharedOther 28/35 -> warning once")
check(pool.update(category: .sharedOther, used: 35).map { $0.1 } == [QuotaState.exceeded], "sharedOther 35/35 -> exceeded once")
check(pool.update(category: .games, used: 16).map { $0.1 } == [QuotaState.warning], "games 16/20 -> warning")
check(pool.exceedCount == 1, "pool exceedCount counts only sharedOther exceeded")

// 8. 并发冒烟：DNSParser / DomainMatcher / ConfigStore.validate / PacketParser 为 Sendable 值语义，
//    多线程并发调用结果一致、不崩溃（Tunnel 的 upstreamQueue 并发 + DNS 查询并发地调用它们）。
let qdata = Data([0x12, 0x34, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]) // 仅 header 的截断查询
check(DNSParser.parse(qdata) == nil, "truncated DNS packet -> nil (no crash)")
let matchM = DomainMatcher(config: cfg)
let concGroup = DispatchGroup()
let concLock = NSLock()
var concOK = true
let concResult = (0..<8).map { _ in matchM.matches("finder.video.qq.com") }
for ok in concResult { if !ok { concOK = false } }
for _ in 0..<8 {
    concGroup.enter()
    DispatchQueue.global().async {
        for _ in 0..<200 {
            if !matchM.matches("channels.weixin.qq.com") { concLock.lock(); concOK = false; concLock.unlock() }
            if DNSParser.parse(qdata) != nil { concLock.lock(); concOK = false; concLock.unlock() }
            if ConfigStore.validate(cfg) != nil { concLock.lock(); concOK = false; concLock.unlock() }
        }
        concGroup.leave()
    }
}
concGroup.wait()
check(concOK, "concurrent matches/parse/validate 8x200 -> consistent")

print(fails == 0 ? "ALL OK" : "FAILS=\(fails)")
if fails > 0 { exit(1) }
