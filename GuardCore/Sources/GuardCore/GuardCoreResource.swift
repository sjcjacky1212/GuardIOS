import Foundation

/// 跨平台资源定位：SwiftPM 包内用 Bundle.module；Xcode 各 target 直接编译源文件时用 `Bundle(for:)`/Bundle.main。
/// 注意：`Bundle.module` 只有在包被作为 SwiftPM 包构建时才存在；在 iOS 工程里源码直接入 target 时「没有」该符号会导致编译失败。
/// 因此这里不引用 Bundle.module，改写为在多个 bundle 中探测 finder_domains.json。
public enum GuardCoreResource {
    /// 返回 finder_domains.json 数据（按 bundle 顺序探测）；都找不到返回 nil。
    public static func finderDomainsData(bundles: [Bundle] = [Bundle.main]) -> Data? {
        for b in bundles {
            if let url = b.url(forResource: "finder_domains", withExtension: "json") {
                if let d = try? Data(contentsOf: url) { return d }
            }
        }
        return nil
    }
}
