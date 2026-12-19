import Foundation
import NetworkExtension

/// NETunnelProviderManager 的 Swift async 封装（带 completionHandler 的官方 API 包成 async/await）。
/// - VPN 授权弹窗由系统在首次 saveToPreferences 时处理（“允许添加 VPN 配置”）。
/// - 首次 startVPNTunnel 可能返回错误（用户拒绝 / 无网络扩展权限），错误文本由 AppModel 展示。
enum TunnelError: LocalizedError {
    case noManager
    case notConfigured(String)
    case noManagerLoaded

    var errorDescription: String? {
        switch self {
        case .noManager:
            return "未找到隧道配置"
        case .notConfigured(let status):
            return "隧道尚未配置成功（当前状态：\(status)）"
        case .noManagerLoaded:
            return "隧道配置尚未加载完成，请稍后重试"
        }
    }
}

final class TunnelControl: @unchecked Sendable {
    static let shared = TunnelControl()

    /// 与 project.yml 中 TunnelExt 的 PRODUCT_BUNDLE_IDENTIFIER 保持一致。
    static let providerBundleIdentifier = "com.sjcj.guard.GuardIOS.TunnelExt"
    static let serverAddress = "GuardApp"
    static let tunnelDescription = "视频号计量隧道"

    /// manager 在 async 延续线程（loadManager）写、在 UI 线程读：用锁保护引用本身。
    /// （NETunnelProviderManager 对象的跨线程内部访问由 NetworkExtension 自己保证。）
    private let lock = NSLock()
    private var _manager: NETunnelProviderManager?
    var manager: NETunnelProviderManager? {
        get { lock.lock(); defer { lock.unlock() }; return _manager }
        set { lock.lock(); _manager = newValue; lock.unlock() }
    }

    // MARK: - 封装 completionHandler API

    /// 加载全部 VPN 配置并挑出本扩展对应的 manager（找不到时 manager = nil，不抛错）。
    func loadManager() async throws {
        let managers: [NETunnelProviderManager] = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[NETunnelProviderManager], Error>) in
            NETunnelProviderManager.loadAllFromPreferences { managers, error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: managers ?? [])
                }
            }
        }
        if let existing = managers.first(where: { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == TunnelControl.providerBundleIdentifier }) {
            manager = existing
        } else {
            manager = nil
        }
    }

    /// 确保 manager 存在：优先复用已保存的配置，否则新建并设置协议、描述、开关。
    @discardableResult
    func ensureManager() async throws -> NETunnelProviderManager {
        do {
            try await loadManager()
        } catch {
            // 读取失败（如首次没有 VPN 配置）时继续尝试新建。
            print("[TunnelControl] loadManager failed: \(error.localizedDescription)")
        }
        if let existing = manager {
            configure(existing)
            return existing
        }
        let fresh = NETunnelProviderManager()
        configure(fresh)
        return fresh
    }

    /// 设置 protocolConfiguration / serverAddress / localizedDescription / isEnabled。
    func configure(_ manager: NETunnelProviderManager) {
        let proto = (manager.protocolConfiguration as? NETunnelProviderProtocol) ?? NETunnelProviderProtocol()
        proto.providerBundleIdentifier = TunnelControl.providerBundleIdentifier
        proto.serverAddress = TunnelControl.serverAddress
        manager.protocolConfiguration = proto
        manager.localizedDescription = TunnelControl.tunnelDescription
        manager.isEnabled = true
    }

    /// saveToPreferences 回调版包成 async。
    func save(_ manager: NETunnelProviderManager) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            manager.saveToPreferences { error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    /// 加载/新建 → saveToPreferences → 重新加载 → startVPNTunnel。
    /// 注意：save 之后必须重新 loadFromPreferences 再连接（这里用 loadAllFromPreferences 重新取实例）。
    func connect(enableRuleBlock: Bool = false) async throws {
        // 先写规则模式：即使后续 save 失败，App Group 里的模式也与本次意图一致（隧道扩展读取；meter=只计量，block=超额封禁）。
        AppGroupStore.shared.setString(enableRuleBlock ? SharedKeys.ruleModeBlock : SharedKeys.ruleModeMeter, forKey: SharedKeys.ruleMode)
        let manager = try await ensureManager()
        try await save(manager)
        try await loadManager()
        guard let loaded = self.manager else {
            throw TunnelError.noManagerLoaded
        }
        try startVPNTunnel(loaded)
    }

    /// startVPNTunnel 是同步 throws 方法（配置未保存/被禁用时抛 NEVPNError）。
    func startVPNTunnel(_ manager: NETunnelProviderManager) throws {
        try manager.connection.startVPNTunnel()
    }

    /// 停止隧道（同步调用，无 completionHandler）。
    func disconnect() {
        manager?.connection.stopVPNTunnel()
    }

    // MARK: - 状态读取

    /// 当前 NEVPNStatus；manager 未加载时返回 nil（显示“未配置”）。只在主线程调用（刷新 @Published / UI）。
    func currentStatus() -> NEVPNStatus? {
        return manager?.connection.status
    }

    /// 刷新系统偏好设置中的 manager（页面出现 / NEVPNStatusDidChange 时调用）。
    func refreshManager() async {
        do {
            try await loadManager()
        } catch {
            print("[TunnelControl] refreshManager failed: \(error.localizedDescription)")
        }
    }

    // MARK: - 状态中文名

    static func statusText(_ status: NEVPNStatus?) -> String {
        guard let status = status else { return "未配置" }
        switch status {
        case .invalid: return "无效"
        case .disconnected: return "未连接"
        case .connecting: return "连接中…"
        case .connected: return "已连接"
        case .reasserting: return "重新连接中…"
        case .disconnecting: return "断开中…"
        @unknown default: return "未知"
        }
    }

    static func isConnected(_ status: NEVPNStatus?) -> Bool {
        status == .connected
    }

    static func isBusy(_ status: NEVPNStatus?) -> Bool {
        status == .connecting || status == .reasserting || status == .disconnecting
    }
}
