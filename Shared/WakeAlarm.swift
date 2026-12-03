import SwiftUI
import AppIntents
#if canImport(AlarmKit)
import AlarmKit

@available(iOS 26.0, *)
struct WakeMeta: AlarmMetadata {}

@available(iOS 26.0, *)
struct GymMeta: AlarmMetadata {}
#endif

/// Hands a Control Center / Lock Screen tap over to the app through the shared group.
enum QuickLaunch {
    private static var defaults: UserDefaults? {
        (Bundle.main.object(forInfoDictionaryKey: "SharedGroup") as? String).flatMap { UserDefaults(suiteName: $0) }
    }
    static func request(_ action: String) { defaults?.set(action, forKey: "quickAction") }
    static func take() -> String? {
        guard let action = defaults?.string(forKey: "quickAction") else { return nil }
        defaults?.removeObject(forKey: "quickAction")
        return action
    }
}

struct OpenAddTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "Hızlı görev ekle"
    static var openAppWhenRun = true
    func perform() async throws -> some IntentResult {
        QuickLaunch.request("add")
        return .result()
    }
}

struct OpenWakeIntent: AppIntent {
    static var title: LocalizedStringResource = "Alarm kur"
    static var openAppWhenRun = true
    func perform() async throws -> some IntentResult {
        QuickLaunch.request("wake")
        return .result()
    }
}

struct OpenListsIntent: AppIntent {
    static var title: LocalizedStringResource = "Listelerim"
    static var openAppWhenRun = true
    func perform() async throws -> some IntentResult {
        QuickLaunch.request("lists")
        return .result()
    }
}
