// ShieldConfigurationExtension.swift
// GuardApp-iOS — ShieldConfiguration 扩展（ManagedSettingsUI，iOS 16+，盲写）
//
// 被 Shield 遮罩的 App/类别/网域打开时，系统会调用这里的 configuration(...) 取自定义文案与按钮。
// ShieldConfiguration 初始化器参数顺序严格按 docs/API_NOTES.md §4：
//   (backgroundBlurStyle, backgroundColor, icon, title, subtitle, primaryButtonLabel,
//    primaryButtonBackgroundColor, secondaryButtonLabel)
// NSExtension 只声明本类为 principal class；ShieldActionExtension 类只保留文件，不挂 Info.plist。
// 不 import FamilyControls（ShieldExt 没有 family-controls entitlement）。

import ManagedSettingsUI
import ManagedSettings
import UIKit

final class ShieldConfigurationExtension: ShieldConfigurationDataSource {

    // MARK: - 共享配置

    /// 生成遮罩配置；可选字段（primaryButtonLabel / secondaryButtonLabel / icon）也显式传值。
    private func makeConfiguration() -> ShieldConfiguration {
        let title = ShieldConfiguration.Label(text: "今日额度已用完", color: .black)
        let subtitle = ShieldConfiguration.Label(text: "明天 0 点自动解锁，或联系管理员",
                                                color: UIColor(white: 0.3, alpha: 1))
        let primaryLabel = ShieldConfiguration.Label(text: "知道了", color: .white)
        return ShieldConfiguration(
            backgroundBlurStyle: .systemMaterial,
            backgroundColor: UIColor(white: 1, alpha: 0.95),
            icon: UIImage(systemName: "hourglass"),
            title: title,
            subtitle: subtitle,
            primaryButtonLabel: primaryLabel,
            primaryButtonBackgroundColor: .systemBlue,
            secondaryButtonLabel: nil
        )
    }

    // MARK: - ShieldConfigurationDataSource

    override func configuration(shielding application: Application) -> ShieldConfiguration {
        makeConfiguration()
    }

    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration {
        makeConfiguration()
    }

    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration {
        makeConfiguration()
    }

    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration {
        makeConfiguration()
    }
}
