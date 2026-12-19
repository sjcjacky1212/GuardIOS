import XCTest
@testable import GuardCore

final class ActiveMinuteBucketTests: XCTestCase {
    func testFullBucketCounts() {
        var b = ActiveMinuteBucket(bytesPerBucket: 200_000)
        for _ in 0..<10 { b.feed(ts: 0, len: 20_000) }   // 桶 0: 200_000 满
        b.feed(ts: 61, len: 10)                        // 进入桶 1 → 结算桶 0 = +1
        XCTAssertEqual(b.activeMinutes, 1)
    }

    func testPartialBucketNotCounted() {
        var b = ActiveMinuteBucket(bytesPerBucket: 200_000)
        b.feed(ts: 0, len: 199_999)
        b.feed(ts: 60, len: 1)
        XCTAssertEqual(b.activeMinutes, 0)
    }

    func testChatLikeSmallTraffic() {
        // 纯聊天：每 2 秒 500 字节，持续 10 分钟 = 300KB/600s → 每桶 30KB < 200KB → 0 活跃分钟
        var b = ActiveMinuteBucket(bytesPerBucket: 200_000)
        for i in 0..<300 { b.feed(ts: Int64(i * 2), len: 500) }
        b.flush()
        XCTAssertEqual(b.activeMinutes, 0)
    }

    func testVideoLikeTraffic() {
        // 刷视频：每 0.1 秒 1KB，持续 10 分钟 → 每桶 600KB → 10 活跃分钟
        var b = ActiveMinuteBucket(bytesPerBucket: 200_000)
        for i in 0..<6000 { b.feed(ts: Int64(Double(i) * 0.1), len: 1000) }
        b.flush()
        XCTAssertEqual(b.activeMinutes, 10)
    }

    func testScreenOffGapNotBridged() {
        // 息屏：只有第 0 分钟有流量，之后无流量 → 1 分钟
        var b = ActiveMinuteBucket(bytesPerBucket: 1000)
        b.feed(ts: 0, len: 5000)
        // 10 分钟后才有包
        b.feed(ts: 600, len: 10)
        XCTAssertEqual(b.activeMinutes, 1)
        b.flush()
        XCTAssertEqual(b.activeMinutes, 1)
    }

    func testOutOfOrderTimestampsAccumulate() {
        var b = ActiveMinuteBucket(bytesPerBucket: 1000)
        b.feed(ts: 120, len: 400)  // bucket 2
        b.feed(ts: 10, len: 400)   // bucket 0 < 2 → 累加到当前桶
        XCTAssertEqual(b.currentBucketBytes, 800)
        XCTAssertEqual(b.totalBytes, 800)
    }

    func testNonPositiveLenIgnored() {
        var b = ActiveMinuteBucket(bytesPerBucket: 10)
        b.feed(ts: 0, len: 0)
        b.feed(ts: 0, len: -5)
        XCTAssertEqual(b.totalBytes, 0)
        XCTAssertEqual(b.activeMinutes, 0)
    }

    func testReset() {
        var b = ActiveMinuteBucket(bytesPerBucket: 10)
        b.feed(ts: 0, len: 10); b.flush()
        b.reset()
        XCTAssertEqual(b.activeMinutes, 0); XCTAssertEqual(b.totalBytes, 0)
        b.feed(ts: 0, len: 10); b.flush()
        XCTAssertEqual(b.activeMinutes, 1)
    }

    func testNegativeTimestamp() {
        var b = ActiveMinuteBucket(bytesPerBucket: 10)
        b.feed(ts: -1, len: 10)   // bucket -1
        b.feed(ts: 61, len: 1)    // bucket 1 > -1 → 结算 bucket -1（10 ≥ 10）
        XCTAssertEqual(b.activeMinutes, 1)
    }
}
