import Foundation
import Testing

@testable import Optra

@Suite struct LegacyDefaultsMigrationTests {
    @Test func copiesLegacyValuesOnFirstLaunch() {
        let legacy: [String: Any] = ["showMenuBarIcon": false, "fixedAppLetters": true, "settingsTab": "shortcuts"]
        let values = LegacyDefaultsMigration.valuesToCopy(legacy: legacy, current: [:])
        #expect(Set(values.keys) == ["showMenuBarIcon", "fixedAppLetters", "settingsTab"])
        #expect(values["showMenuBarIcon"] as? Bool == false)
    }

    @Test func keepsValuesAlreadySetInNewDomain() {
        let legacy: [String: Any] = ["showMenuBarIcon": false, "settingsTab": "shortcuts"]
        let values = LegacyDefaultsMigration.valuesToCopy(legacy: legacy, current: ["settingsTab": "general"])
        #expect(Set(values.keys) == ["showMenuBarIcon"])
    }

    @Test func runsOnlyOnce() {
        let legacy: [String: Any] = ["showMenuBarIcon": false]
        let current: [String: Any] = [LegacyDefaultsMigration.doneKey: true]
        #expect(LegacyDefaultsMigration.valuesToCopy(legacy: legacy, current: current).isEmpty)
    }

    @Test func nothingToCopyWithoutLegacyDomain() {
        #expect(LegacyDefaultsMigration.valuesToCopy(legacy: nil, current: [:]).isEmpty)
    }

    @Test func identifiers() {
        #expect(LegacyDefaultsMigration.legacyDomain == "app.unmouse.Unmouse")
        #expect(LegacyDefaultsMigration.bundleIdentifier == "dev.dh.optra")
    }

    /// 개발 빌드(번들 ID 없음)나 다른 번들에서는 아무것도 쓰지 않는다.
    @Test func skipsOtherBundles() {
        let suite = "OptraTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        LegacyDefaultsMigration.runAtLaunch(bundleIdentifier: nil, defaults: defaults)
        LegacyDefaultsMigration.runAtLaunch(bundleIdentifier: "com.example.other", defaults: defaults)
        #expect(defaults.object(forKey: LegacyDefaultsMigration.doneKey) == nil)
    }
}
