import ActivityKit
import AppIntents

struct CompleteIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Yapıldı"
    @Parameter(title: "Görev") var identifier: String
    init() {}
    init(id: UUID) { self.identifier = id.uuidString }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if MAIN_APP
        if let id = UUID(uuidString: identifier) {
            // The app may have been launched just for this tap: read settings and tasks first.
            Board.shared.load()
            try Board.shared.complete(id)
            await Board.shared.settle()
        }
        #endif
        return .result()
    }
}

/// YGWB card buttons: "cooldown" starts the rest, "work" ends it early, "finish" stops the session.
struct GymIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "YGWB"
    @Parameter(title: "Eylem") var action: String
    init() {}
    init(_ action: String) { self.action = action }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if MAIN_APP
        await Gym.shared.perform(action)
        #endif
        return .result()
    }
}
