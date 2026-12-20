// ShieldActionExtension.swift
// GuardApp-iOS — ShieldAction 扩展（ManagedSettingsUI，iOS 16+，盲写）
//
// 当前 ShieldExt 的 Info.plist 只把 ShieldConfigurationExtension 声明为 principal class，
// 本文件不参与 NSExtension 挂载，仅保留代码以便将来单独建 target：
//   NSExtensionPointIdentifier = com.apple.ManagedSettings.shield-action-service
//   NSExtensionPrincipalClass   = $(PRODUCT_MODULE_NAME).ShieldActionExtension
// 行为：主按钮（知道了）/次按钮（如有）按下都直接关闭遮罩（.close），不做任何延时放行。

import ManagedSettingsUI
import ManagedSettings
import UIKit

// 注：ApplicationToken / ActivityCategoryToken / WebDomainToken 属于 ManagedSettings 模块
// （developer.apple.com/documentation/managedsettings/applicationtoken），不属于 FamilyControls。
// 本文件已 import ManagedSettings，不要 import FamilyControls（ShieldExt 无 family-controls entitlement）。

final class ShieldActionExtension: ShieldActionDelegate {

    /// 主按钮 / 次按钮（以及 iOS 17 新增的动作）都直接关闭遮罩；只比较 iOS 16 已存在的两个成员。
    private func respond(_ action: ShieldAction) -> ShieldActionResponse {
        if action == .primaryButtonPressed || action == .secondaryButtonPressed {
            return .close
        }
        return .close
    }

    override func handle(action: ShieldAction, for application: ApplicationToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        completionHandler(respond(action))
    }

    override func handle(action: ShieldAction, for category: ActivityCategoryToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        completionHandler(respond(action))
    }

    override func handle(action: ShieldAction, for webDomain: WebDomainToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        completionHandler(respond(action))
    }
}
