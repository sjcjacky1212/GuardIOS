import Foundation

/// 60 秒桶 × 字节阈值 → 活跃分钟。核心骨架来自技术路线 §3.3，补全了边界语义：
/// - 桶号 = ts / 60（Unix 秒，UTC 对齐到整分钟）；
/// - 进入新桶时结算上一个桶：bytes ≥ bytesPerBucket 则 activeMinutes += 1；
/// - 空桶（0 字节）不计；
/// - 乱序（ts 小于当前桶）时累加到当前桶（幂等、不丢数据）；
/// - 单次 len ≤ 0 忽略。
public struct ActiveMinuteBucket: Equatable, Sendable {
    public let bytesPerBucket: Int
    private var bucketStart: Int64 = 0
    private var bytes: Int = 0
    private var started: Bool = false
    public private(set) var activeMinutes: Int = 0
    /// 进入当前桶以来累计的全部字节（含未结算的当前桶）。
    public private(set) var totalBytes: Int = 0

    public init(bytesPerBucket: Int = 204800) {
        self.bytesPerBucket = max(1, bytesPerBucket)
    }

    /// 当前桶内已累计的字节数。
    public var currentBucketBytes: Int { bytes }
    public var currentBucketStart: Int64 { bucketStart }

    public mutating func feed(ts: Int64, len: Int) {
        guard len > 0 else { return }
        let bucket = ts >= 0 ? ts / 60 : (ts - 59) / 60
        if !started {
            started = true
            bucketStart = bucket
        } else if bucket > bucketStart {
            if bytes >= bytesPerBucket { activeMinutes += 1 }
            bucketStart = bucket
            bytes = 0
        }
        bytes += len
        totalBytes += len
    }

    /// 结算当前桶但不结束会话（会话结束时调用，使最后一分钟立刻计入）。
    public mutating func flush() {
        guard started else { return }
        if bytes >= bytesPerBucket { activeMinutes += 1 }
        bytes = 0
    }

    /// 重置为初始状态（跨日/新会话）。
    public mutating func reset() {
        bucketStart = 0
        bytes = 0
        started = false
        activeMinutes = 0
        totalBytes = 0
    }
}
