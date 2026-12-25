import XCTest
@testable import GuardCore

final class PoolQuotaTests: XCTestCase {
    func testDefaultsFollowAndroidDecember25() {
        XCTAssertEqual(GuardQuotaDefaults.sharedOtherMinutes, 30)
        XCTAssertEqual(GuardQuotaDefaults.gamesMinutes, 30)
        XCTAssertEqual(PoolQuota(limitMinutes: 30, usedMinutes: 0).state, .normal)
        XCTAssertEqual(PoolQuota(limitMinutes: 30, usedMinutes: 23).state, .normal)
        XCTAssertEqual(PoolQuota(limitMinutes: 30, usedMinutes: 24).state, .warning)
        XCTAssertEqual(PoolQuota(limitMinutes: 30, usedMinutes: 30).state, .exceeded)
        XCTAssertEqual(PoolQuota(limitMinutes: 0, usedMinutes: 1000, reachedInSource: true).state, .normal)
    }

    func testSourceCannotDoubleChargeOrMissAfterThrottledEstimate() {
        // 视频号到额和短视频到额是两个证据；不能展示/判定成 60 分钟，也不能在额度调到 40 时仍按 30 封。
        let a = PoolQuota(limitMinutes: 40, usedMinutes: 0, reachedInSource: true)
        XCTAssertEqual(a.state, .exceeded)
        XCTAssertEqual(PoolQuota(limitMinutes: 30, usedMinutes: 0, reachedInSource: true).state, .exceeded)
        XCTAssertEqual(PoolQuota(limitMinutes: 40, usedMinutes: 30, reachedInSource: false).state, .normal)
        let confirmed = PoolQuota(limitMinutes: 40, usedMinutes: 32, minimumExceeded: 30)
        XCTAssertEqual(confirmed.state(finderMinutes: 15), .exceeded)
        let adjusted = PoolQuota(limitMinutes: 40, usedMinutes: 30, reachedInSource: false, minimumExceeded: 30)
        XCTAssertEqual(adjusted.state(finderMinutes: 0), .exceeded)
        XCTAssertEqual(adjusted.state(finderMinutes: 10), .exceeded)
        let b = PoolQuota(limitMinutes: 40, usedMinutes: 30, reachedInSource: false)
        XCTAssertEqual(b.state(finderMinutes: 0), .normal)
        XCTAssertEqual(b.state(finderMinutes: 10), .exceeded)
        XCTAssertEqual(PoolQuota(limitMinutes: 0, usedMinutes: 1000, minimumExceeded: 30).state, .normal)
        XCTAssertEqual(PoolQuota.legacyShare(short: 2, finder: 20), 2)
        XCTAssertEqual(PoolQuota.legacyShare(short: 0, finder: 20), 0)
        XCTAssertEqual(PoolQuota.legacyShare(short: nil, finder: nil), 30)
        XCTAssertEqual(PoolQuota.display(minutes: 100, limit: 30), 30)
        XCTAssertEqual(PoolQuota.display(minutes: 40, limit: 0), 40)
    }

    func testManualPrecedenceAndDayRollover() {
        var e = GuardEnforcement(day: "2026-12-25")
        XCTAssertEqual(e.decide(today: "2026-12-25", videoExceeded: true, gamesExceeded: true), [.video, .games])
        e.video = .release; e.games = .forceBlock
        XCTAssertEqual(e.decide(today: "2026-12-25", videoExceeded: true, gamesExceeded: false), [.games])
        e.games = .release
        XCTAssertEqual(e.decide(today: "2026-12-25", videoExceeded: true, gamesExceeded: true), [])
        e.video = .forceBlock; e.games = .follow
        XCTAssertEqual(e.decide(today: "2026-12-26", videoExceeded: false, gamesExceeded: false), [])
        XCTAssertEqual(e.video, .follow)
        XCTAssertEqual(e.decide(today: "2026-12-26", videoExceeded: false, gamesExceeded: true), [.games])
    }

    func testRemoteParserAndStrictAckIdentity() throws {
        XCTAssertEqual(RemoteCommandPolicy.normalize("Video_Block"), "youtube_block")
        XCTAssertNil(RemoteCommandPolicy.normalize("unknown"))
        XCTAssertNil(RemoteServerConfig(base: "https://example.com?x=1", token: "abc"))
        XCTAssertNil(RemoteServerConfig(base: "file:///tmp/a", token: "abc"))
        XCTAssertNil(RemoteServerConfig(base: "https://example.com", token: "abc&task=unlock"))
        let cfg = try XCTUnwrap(RemoteServerConfig(base: "https://guard-pi.tail6d4b80.ts.net/", token: "secret"))
        XCTAssertEqual(cfg.pullRequest()?.url.absoluteString, "https://guard-pi.tail6d4b80.ts.net/pull?token=secret")
        XCTAssertEqual(cfg.ackRequest(command: "unlock")?.url.absoluteString, "https://guard-pi.tail6d4b80.ts.net/ack?token=secret&cmd=unlock")
        XCTAssertEqual(RemoteCommandPolicy.decodePull(Data("{\"cmd\":null,\"ts\":100}".utf8))?.ts, 100)
        XCTAssertNil(RemoteCommandPolicy.decodePull(Data("{\"cmd\":null}".utf8)))
        XCTAssertNil(RemoteCommandPolicy.decodePull(Data("{\"cmd\":\"unknown\",\"ts\":100}".utf8)))
        XCTAssertEqual(RemoteCommandPolicy.decodePull(Data("{\"cmd\":\"game_block\",\"ts\":101}".utf8))?.cmd, "game_block")
    }

    func testReceiptCannotLoseLaterCommandAndRetriesBounded() {
        var p = CommandLease()
        XCTAssertTrue(p.receive(cmd: "youtube_block", ts: 100))
        XCTAssertFalse(p.receive(cmd: "youtube_block", ts: 100))
        p.markProcessed()
        // Pi 暂不可达：幂等重放不再次应用，但保留未确认状态。
        XCTAssertTrue(p.ackRequired)
        XCTAssertFalse(p.receive(cmd: "youtube_block", ts: 100))
        p.failed(); p.failed(); p.failed()
        XCTAssertEqual(p.status, .blocked)
        p.clearFailed(pendingRaw: "video_block", ts: 100)
        XCTAssertEqual(p.status, .idle)
        XCTAssertTrue(p.receive(cmd: "game_block", ts: 101))
        p.markProcessed(); p.acked()
        XCTAssertTrue(p.receive(cmd: "unlock", ts: 102))
        XCTAssertFalse(p.receive(cmd: "youtube_block", ts: 90))
    }
}
