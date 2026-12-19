import Foundation

/// App Group UserDefaults 的安全封装。
/// suiteName 返回 nil（entitlements 未生效 / 沙箱受限）时降级为 UserDefaults.standard 并记录警告，避免崩溃。
final class AppGroupStore: @unchecked Sendable {
    static let shared = AppGroupStore()

    let suiteName: String
    /// 实际使用的 UserDefaults（App Group 或降级后的 standard）。
    let defaults: UserDefaults
    /// 目标 suite 是否创建成功；false 表示已降级到 standard。
    let isUsingAppGroup: Bool
    /// 降级时的警告文案，UI 可展示。
    let warning: String?

    init(suiteName: String = SharedKeys.appGroup) {
        self.suiteName = suiteName
        if let group = UserDefaults(suiteName: suiteName) {
            self.defaults = group
            self.isUsingAppGroup = true
            self.warning = nil
        } else {
            self.defaults = UserDefaults.standard
            self.isUsingAppGroup = false
            self.warning = "无法打开 App Group 容器 \(suiteName)，已降级使用本机默认存储（扩展将读不到数据）"
            print("[AppGroupStore] WARNING: \(self.warning!)")
        }
    }

    // MARK: - 基础读写

    func string(forKey key: String) -> String? {
        defaults.string(forKey: key)
    }

    func string(forKey key: String, default fallback: String) -> String {
        defaults.string(forKey: key) ?? fallback
    }

    /// 写入字符串；传 nil 或空字符串时移除该键（便于“清空推送配置”）。
    func setString(_ value: String?, forKey key: String) {
        if let v = value, !v.isEmpty {
            defaults.set(v, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    func bool(forKey key: String, default fallback: Bool = false) -> Bool {
        if defaults.object(forKey: key) == nil { return fallback }
        return defaults.bool(forKey: key)
    }

    func setBool(_ value: Bool, forKey key: String) {
        defaults.set(value, forKey: key)
    }

    /// 读取整数；键不存在时返回 fallback。
    func int(forKey key: String, default fallback: Int) -> Int {
        if defaults.object(forKey: key) == nil { return fallback }
        return defaults.integer(forKey: key)
    }

    func setInt(_ value: Int, forKey key: String) {
        defaults.set(value, forKey: key)
    }

    func data(forKey key: String) -> Data? {
        defaults.data(forKey: key)
    }

    func setData(_ value: Data?, forKey key: String) {
        if let value = value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    func remove(forKey key: String) {
        defaults.removeObject(forKey: key)
    }

    func hasValue(forKey key: String) -> Bool {
        defaults.object(forKey: key) != nil
    }

    // MARK: - JSON 便捷方法

    func decode<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            print("[AppGroupStore] decode \(key) failed: \(error.localizedDescription)")
            return nil
        }
    }

    @discardableResult
    func encode<T: Encodable>(_ value: T, forKey key: String) -> Bool {
        do {
            let data = try JSONEncoder().encode(value)
            defaults.set(data, forKey: key)
            return true
        } catch {
            print("[AppGroupStore] encode \(key) failed: \(error.localizedDescription)")
            return false
        }
    }
}
