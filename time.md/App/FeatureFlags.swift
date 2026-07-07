import Foundation

struct FeatureFlags {
    var enableInspector: Bool
    var enableAdvancedInteractions: Bool
    var enableExperimentalCategoryMapping: Bool
    var enableHerdrIntegration: Bool

    static let `default` = FeatureFlags(
        enableInspector: true,
        enableAdvancedInteractions: true,
        enableExperimentalCategoryMapping: false,
        enableHerdrIntegration: isDebugBuild
    )

    private static var isDebugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }
}
