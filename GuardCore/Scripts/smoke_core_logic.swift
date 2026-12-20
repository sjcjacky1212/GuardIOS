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
print(fails == 0 ? "ALL OK" : "FAILS=\(fails)")
if fails > 0 { exit(1) }
