import SwiftUI
import ActivityKit
import WidgetKit
import UserNotifications

struct TaskCard: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var start: Date
        /// No set time: the card says "Bugün" instead of a clock time.
        var allDay: Bool?
        /// The day card: every pinned task in one card (iOS allows only ~5 cards per app).
        var rows: [Row]?
        var more: Int?
    }
    struct Row: Codable, Hashable {
        var id: UUID
        var title: String
        var start: Date
        var allDay: Bool
    }
    /// The one card that holds all pinned tasks.
    static let dayCardID = UUID(uuidString: "5A1D0000-0000-4000-8000-00000000DA11")!
    var id: UUID
}

enum Archive {
    static func location() throws -> URL {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "SharedGroup") as? String,
              let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { throw CocoaError(.fileNoSuchFile) }
        return directory.appendingPathComponent("reminders.json")
    }

    static func read() throws -> [Reminder] {
        let url = try location()
        do { return try JSONDecoder().decode([Reminder].self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }

    static func photoURL(_ id: UUID) throws -> URL {
        try location().deletingLastPathComponent().appendingPathComponent(id.uuidString + ".jpg")
    }

    @discardableResult
    static func change(photo: Data? = nil, _ update: @escaping (inout [Reminder]) throws -> UUID?) throws -> [Reminder] {
        let url = try location()
        var coordinationError: NSError?
        var result: Result<[Reminder], Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: [], error: &coordinationError) { _ in
            result = Result {
                let old = try read()
                var items = old
                let photoID = try update(&items)
                for index in items.indices where (items[index].done && !items[index].canUndo(at: .now)) || (items[index].end ?? .distantFuture) <= .now {
                    items[index].photoID = nil
                }
                let retained = Set(items.compactMap(\.photoID))
                if let photoID, let photo, retained.contains(photoID) {
                    try photo.write(to: photoURL(photoID), options: .atomic)
                }
                if items != old {
                    try JSONEncoder().encode(items).write(to: url, options: .atomic)
                }
                // Also retry cleanup after an interrupted write or removal.
                let files = try FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)
                for file in files where file.pathExtension == "jpg" {
                    if let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent), !retained.contains(id) {
                        try FileManager.default.removeItem(at: file)
                    }
                }
                return items
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        return try result.get()
    }

    static func save(_ item: Reminder, photo: Data? = nil) throws -> [Reminder] {
        try change(photo: photo) { items in
            if let index = items.firstIndex(where: { $0.id == item.id }) {
                guard !items[index].done else { throw CocoaError(.userCancelled) }
                var edited = item
                edited.snoozedUntil = items[index].snoozedUntil
                items[index] = edited
            } else { items.append(item) }
            return item.photoID
        }
    }

    static func visible(_ items: [Reminder], _ horizon: Horizon, at date: Date) -> [Reminder] {
        items.filter { $0.horizon == horizon && $0.active(at: date) }.sorted {
            if $0.important != $1.important { return $0.important }
            if $0.start != $1.start { return $0.start < $1.start }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}

#if MAIN_APP || SHARE_EXTENSION
enum ParkStore {
    static func location() throws -> URL {
        try Archive.location().deletingLastPathComponent().appendingPathComponent("parking.json")
    }
    static func photoURL() throws -> URL {
        try Archive.location().deletingLastPathComponent().appendingPathComponent("parking.jpg")
    }
    static func read() -> ParkSpot? {
        guard let url = try? location(), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ParkSpot.self, from: data)
    }
    static func write(_ spot: ParkSpot?, photo: Data? = nil) throws {
        let url = try location()
        if let spot {
            try JSONEncoder().encode(spot).write(to: url, options: .atomic)
            if let photo { try photo.write(to: photoURL(), options: .atomic) }
            else if !spot.hasPhoto { try? FileManager.default.removeItem(at: photoURL()) }
        } else {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: photoURL())
        }
    }
}
enum DeadlineStore {
    static func location() throws -> URL {
        try Archive.location().deletingLastPathComponent().appendingPathComponent("deadlines.json")
    }
    static func read() -> [Deadline] {
        guard let url = try? location(), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Deadline].self, from: data)) ?? []
    }
    static func write(_ all: [Deadline]) throws {
        try JSONEncoder().encode(all).write(to: location(), options: .atomic)
    }
}
enum CycleStore {
    static func location() throws -> URL {
        try Archive.location().deletingLastPathComponent().appendingPathComponent("cycle.json")
    }
    static func read() -> CycleLog {
        guard let url = try? location(), let data = try? Data(contentsOf: url) else { return CycleLog() }
        guard var log = try? JSONDecoder().decode(CycleLog.self, from: data) else { return CycleLog() }
        log.closeForgotten()
        return log
    }
    static func write(_ log: CycleLog) throws {
        try JSONEncoder().encode(log).write(to: location(), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
enum NoteStore {
    static func location() throws -> URL {
        try Archive.location().deletingLastPathComponent().appendingPathComponent("notes.json")
    }
    static func read() throws -> [NoteList] {
        do { return try JSONDecoder().decode([NoteList].self, from: Data(contentsOf: location())) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }
    static func write(_ notes: [NoteList]) throws {
        try JSONEncoder().encode(notes).write(to: location(), options: .atomic)
    }
}
extension CalendarPreferences {
    static func location() throws -> URL {
        try Archive.location().deletingLastPathComponent().appendingPathComponent("calendar.json")
    }
    static func read() throws -> Self {
        do { return try JSONDecoder().decode(Self.self, from: Data(contentsOf: location())) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return Self() }
    }
    func save() throws { try JSONEncoder().encode(self).write(to: Self.location(), options: .atomic) }
}
#endif

#if MAIN_APP || SHARE_EXTENSION
enum ExitStore {
    static func location() throws -> URL {
        try Archive.location().deletingLastPathComponent().appendingPathComponent("exit.json")
    }
    static func read() -> ExitCheck {
        guard let url = try? location(), let data = try? Data(contentsOf: url) else { return ExitCheck() }
        return (try? JSONDecoder().decode(ExitCheck.self, from: data)) ?? ExitCheck()
    }
    static func write(_ check: ExitCheck) throws {
        try JSONEncoder().encode(check).write(to: location(), options: .atomic)
    }
}
#endif

/// The YGWB card: the current set or study block with a running clock.
struct GymCard: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var detail: String
        var resting: Bool
        /// Shown in timer style: counts down to it, then counts up past it.
        var anchor: Date
        var sport: Bool
    }
    var started: Date
}

#if MAIN_APP || SHARE_EXTENSION
enum StudyStore {
    static func location() throws -> URL {
        try Archive.location().deletingLastPathComponent().appendingPathComponent("study.json")
    }
    static func read() -> StudyPlan {
        guard let url = try? location(), let data = try? Data(contentsOf: url) else { return StudyPlan() }
        return (try? JSONDecoder().decode(StudyPlan.self, from: data)) ?? StudyPlan()
    }
    static func write(_ plan: StudyPlan) throws {
        try JSONEncoder().encode(plan).write(to: location(), options: .atomic)
    }
}
#endif
