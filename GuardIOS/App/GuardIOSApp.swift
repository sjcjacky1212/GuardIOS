import SwiftUI
import UIKit
import UserNotifications

/// SwiftUI App 的代理桥：SwiftUI 的 `App` 协议本身不提供 applicationDidBecomeActive，
/// 必须通过 `@UIApplicationDelegateAdaptor` 挂一个 UIApplicationDelegate 才能收到。
final class GuardAppDelegate: NSObject, UIApplicationDelegate {
    /// 由 GuardIOSApp 在 body 组装时注入，用于把「回到前台」事件转给 AppModel。
    var model: AppModel?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // 本地通知授权（Monitor/Tunnel 扩展用 UNUserNotificationCenter 发预警/到额/日报，需要主 App 先授权）
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        return true
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        model?.onSceneActive()
    }
}

@main
struct GuardIOSApp: App {
    @UIApplicationDelegateAdaptor(GuardAppDelegate.self) private var appDelegate
    /// 全局 AppModel：启动时创建，生命周期内唯一。
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .task {
                    await MainActor.run {
                        appDelegate.model = model
                        model.refreshAuthorizationStatus()
                    }
                    await model.bootstrapTunnel()
                    // 首次启动时 applicationDidBecomeActive 可能早于 appDelegate.model 注入而丢掉，
                    // 这里补一次前台刷新（幂等：授权态/隧道状态/账本/事件/补报推送）。
                    await MainActor.run { model.onSceneActive() }
                    // 启动时若隧道为期望开启但系统未连接（如重启后），尝试重连。
                    let shouldReconnect = await MainActor.run { model.tunnelEnabled && !TunnelControl.isConnected(model.tunnelStatus) }
                    if shouldReconnect {
                        await model.setTunnelEnabled(true)
                    }
                    await model.registerMonitoring()
                }
        }
    }
}
