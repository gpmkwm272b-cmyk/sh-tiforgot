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
            try Board.shared.complete(id)
            await Board.shared.settle()
        }
        #endif
        return .result()
    }
}
