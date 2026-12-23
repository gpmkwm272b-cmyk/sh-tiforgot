import SwiftUI
import ActivityKit
import UserNotifications
import WidgetKit

@MainActor
final class Board: ObservableObject {
    static let shared = Board()
    @Published private(set) var items: [Reminder] = []
    @Published var tab = 0
    @Published var calendarDate = Date()
    @Published private(set) var calendarPrefs = CalendarPreferences()
    @Published var openedItem: Reminder?
    @Published var message: String?
    @Published var notificationNote: String?
    @Published private(set) var notes: [NoteList] = []
    @Published var quickAction: String?
    @Published var openedNote: UUID?
    @Published private(set) var deadlines: [Deadline] = []
    @Published var openedDeadline: UUID?
    @Published var openExit = false
    @Published var openGym = false
    @Published var openSettings = false
    @Published private(set) var studyPlan = StudyStore.read()
    @Published var cycle = CycleStore.read()
    /// The last reason the day card could not be shown (also listed in Settings).
    @Published private(set) var cardProblem: String?
    private var worker: Task<Void, Never>?
    private var dirty = false

    func load() {
        do {
            // A repeating task missed on an earlier day moves on, so tomorrow still reminds.
            let today = TurkeyCalendar.cal.startOfDay(for: .now)
            items = try Archive.change { all in
                for i in all.indices where !all[i].done && all[i].repeats != nil && all[i].eventTime < today {
                    if let next = all[i].advanced(after: .now) { all[i] = next }
                }
                return nil
            }
            calendarPrefs = try CalendarPreferences.read(); refresh()
            notes = (try? NoteStore.read()) ?? []
            deadlines = DeadlineStore.read()
            studyPlan = StudyStore.read()
            if let action = QuickLaunch.take() { quickAction = action; tab = 0 }
        }
        catch { message = "Görevler okunamadı. Paylaşılan uygulama grubu ayarını kontrol et." }
    }

    @discardableResult
    func changeCalendar(_ change: (inout CalendarPreferences) -> Void) -> Bool {
        do {
            var prefs = try CalendarPreferences.read()
            change(&prefs)
            try prefs.save()
            calendarPrefs = prefs
            refresh()
            return true
        } catch { message = "Takvim kaydedilemedi. " + error.localizedDescription; return false }
    }

    func save(_ item: Reminder) throws {
        items = try Archive.save(item)
        WidgetCenter.shared.reloadAllTimelines()
        refresh()
        if item.horizon == .near { askForAlerts() }
        // Put a pinned task on the card right away; a failure is reported, not swallowed.
        if item.pinned == true { Task { await settle(); refresh(); await settle() } }
    }

    /// A routine that was just marked done, kept for 15 seconds so it can be taken back.
    struct RoutineUndo: Equatable { let before: Reminder; let until: Date }
    @Published private(set) var routineUndo: RoutineUndo?

    func complete(_ id: UUID) throws {
        var before: Reminder?
        items = try Archive.change { items in
            if let i = items.firstIndex(where: { $0.id == id && !$0.done }) {
                if var next = items[i].advanced(after: .now) {
                    before = items[i]
                    // A missed all-day routine done now is done for today: it waits for tomorrow.
                    let cal = TurkeyCalendar.cal
                    if next.allDay == true, cal.isDate(next.eventTime, inSameDayAs: .now),
                       let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: .now)),
                       let later = next.advanced(after: tomorrow) { next = later }
                    next.doneLog = Array(((items[i].doneLog ?? []) + [Date.now]).suffix(120))
                    items[i] = next
                }
                else {
                    items[i].done = true
                    items[i].undoUntil = Date.now.addingTimeInterval(15)
                }
            }
            return nil
        }
        if let before {
            let undo = RoutineUndo(before: before, until: .now.addingTimeInterval(15))
            routineUndo = undo
            Task {
                try? await Task.sleep(for: .seconds(15))
                if routineUndo == undo { routineUndo = nil }
            }
        }
        // Its notification has nothing left to say.
        removeDelivered("task", id)
        WidgetCenter.shared.reloadAllTimelines()
        refresh()
    }

    func undo(_ id: UUID) throws {
        let routine = routineUndo.flatMap { $0.before.id == id && $0.until > .now ? $0.before : nil }
        items = try Archive.change { items in
            if let routine, let i = items.firstIndex(where: { $0.id == id }) {
                // A routine goes back to the time it had before "Yapıldı".
                items[i] = routine
            } else if let i = items.firstIndex(where: { $0.id == id && $0.canUndo(at: .now) }) {
                items[i].done = false
                items[i].undoUntil = nil
            }
            return nil
        }
        if routine != nil { routineUndo = nil }
        WidgetCenter.shared.reloadAllTimelines()
        refresh()
    }

    /// Takes back today's "Yapıldı" of a routine at any time of the day: the tick goes, and the
    /// routine is due today again (back on the day card).
    func uncomplete(_ id: UUID) throws {
        let cal = TurkeyCalendar.cal
        let now = Date.now
        items = try Archive.change { items in
            guard let i = items.firstIndex(where: { $0.id == id }), var log = items[i].doneLog,
                  let last = log.last, cal.isDate(last, inSameDayAs: now) else { return nil }
            log.removeAll { cal.isDate($0, inSameDayAs: now) }   // several times a day: all of today's
            items[i].doneLog = log
            let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: items[i].eventTime)).day ?? 0
            if days > 0, let back = cal.date(byAdding: .day, value: -days, to: items[i].eventTime) {
                let delta = back.timeIntervalSince(items[i].eventTime)
                items[i].start = items[i].start.addingTimeInterval(delta)
                items[i].meetingAt = items[i].meetingAt?.addingTimeInterval(delta)
                items[i].alertAt = items[i].alertAt?.addingTimeInterval(delta)
                items[i].end = items[i].end?.addingTimeInterval(delta)
            }
            return nil
        }
        if routineUndo?.before.id == id { routineUndo = nil }
        WidgetCenter.shared.reloadAllTimelines()
        refresh()
    }

    func handle(_ response: UNNotificationResponse) async {
        if response.notification.request.content.userInfo["study"] != nil {
            tab = 2
            return
        }
        if response.notification.request.content.userInfo["backup"] != nil {
            tab = 0
            openSettings = true
            return
        }
        if response.notification.request.content.userInfo["ygwb"] != nil {
            tab = 0
            openGym = true
            return
        }
        if response.notification.request.content.userInfo["exit"] != nil {
            tab = 0
            openExit = true
            return
        }
        if let value = response.notification.request.content.userInfo["deadline"] as? String, let id = UUID(uuidString: value) {
            tab = 0
            openedDeadline = id
            return
        }
        if let value = response.notification.request.content.userInfo["note"] as? String, let id = UUID(uuidString: value) {
            tab = 0
            openedNote = id
            return
        }
        if let stamp = response.notification.request.content.userInfo["calendarDay"] as? NSNumber {
            calendarDate = Date(timeIntervalSince1970: stamp.doubleValue)
            tab = 1
            return
        }
        guard let value = response.notification.request.content.userInfo["task"] as? String,
              let id = UUID(uuidString: value) else { return }
        do {
            guard let item = try Archive.read().first(where: { $0.id == id && !$0.done && ($0.end ?? .distantFuture) > .now }) else { return }
            if [AlertAction.join, UNNotificationDefaultActionIdentifier].contains(response.actionIdentifier) { tab = 0 }
            switch response.actionIdentifier {
            case AlertAction.done: try complete(id)
            case AlertAction.snooze, AlertAction.snoozeHour, AlertAction.snoozeEvening, AlertAction.snoozeMorning:
                let until = AlertAction.snoozeDate(response.actionIdentifier) ?? Date.now.addingTimeInterval(600)
                items = try Archive.change { all in
                    if let i = all.firstIndex(where: { $0.id == id && !$0.done }) {
                        if all[i].place != nil && all[i].repeats == nil {
                            // A place reminder snoozed by time becomes a timed reminder.
                            all[i].place = nil
                            all[i].start = until
                            all[i].alertAt = until
                        }
                        all[i].snoozedUntil = until
                    }
                    return nil
                }
                let center = UNUserNotificationCenter.current()
                let notifications = await center.deliveredNotifications()
                center.removeDeliveredNotifications(withIdentifiers: notifications.filter {
                    ($0.request.content.userInfo["task"] as? String) == value
                }.map { $0.request.identifier })
                refresh()
            case AlertAction.join:
                if let url = item.link, await UIApplication.shared.open(url) { return }
                openedItem = item
            case UNNotificationDefaultActionIdentifier: openedItem = item
            default: return
            }
            await settle()
        } catch { message = error.localizedDescription }
    }

    func refresh() {
        dirty = true
        guard worker == nil else { return }
        worker = Task {
            while dirty {
                dirty = false
                await syncCards()
                await syncNotifications()
            }
            worker = nil
        }
    }

    func settle() async { await worker?.value }

    func showCard(_ item: Reminder) async {
        // Pinned tasks live on the shared day card.
        if item.pinned == true { refresh(); await settle(); return }
        await settle()
        guard items.contains(where: { $0.id == item.id && !$0.done && ($0.end ?? .distantFuture) > .now }) else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            message = "Canlı Etkinlikleri iPhone ayarlarından açabilirsin."
            return
        }
        for card in Activity<TaskCard>.activities {
            if card.attributes.id == item.id { return }
        }
        do {
            let content = ActivityContent(state: TaskCard.ContentState(title: item.title, start: item.eventTime, allDay: item.allDay), staleDate: item.end)
            _ = try Activity.request(attributes: TaskCard(id: item.id), content: content, pushType: nil)
        } catch { message = "Canlı kart başlatılamadı. " + error.localizedDescription }
    }

    /// A pinned task belongs in Notification Center from the start of its day (or up to a day
    /// ahead, until it is done for today) until it is done. iOS lets the app start a card only while it is
    /// open and ends a card after about 8 hours, so every launch puts back what is missing.
    private func pinnedNow(_ item: Reminder, at now: Date) -> Bool {
        guard item.pinned == true, !item.done, (item.end ?? .distantFuture) > now,
              item.place == nil, item.horizon == .near else { return false }
        let cal = TurkeyCalendar.cal
        // Untimed routines wait for the chosen start of the day (midnight unless set in Settings).
        if item.allDay == true { return item.allDayStart(calendarPrefs) <= now }
        if cal.startOfDay(for: item.start) <= cal.startOfDay(for: now) { return true }
        // A routine just added after today's time (or not yet done today) is pinned right away,
        // showing its next time; one already done today waits for its own day.
        let doneToday = item.doneLog?.last.map { cal.isDate($0, inSameDayAs: now) } ?? false
        return !doneToday && item.start.timeIntervalSince(now) < 24 * 3600
    }

    /// iOS lets an app keep only about five cards, and cards that were swiped away or timed out
    /// still count until the app ends them. So every pinned task goes into one "day card" and
    /// only tasks pinned by hand get a card of their own.
    private func syncCards() async {
        let now = Date.now
        for card in Activity<TaskCard>.activities where card.activityState != .active {
            await card.end(nil, dismissalPolicy: .immediate)
        }
        // Single cards: kept for hand-pinned tasks; ended when the task is done, gone or on the day card.
        for card in Activity<TaskCard>.activities where card.activityState == .active && card.attributes.id != TaskCard.dayCardID {
            if let item = items.first(where: { $0.id == card.attributes.id && !$0.done && ($0.end ?? .distantFuture) > now }), item.pinned != true {
                let state = TaskCard.ContentState(title: item.title, start: item.eventTime, allDay: item.allDay)
                if card.content.state != state || card.content.staleDate != item.end {
                    await card.update(ActivityContent(state: state, staleDate: item.end))
                }
            } else { await card.end(nil, dismissalPolicy: .immediate) }
        }
        // The day card.
        let pinned = items.filter { pinnedNow($0, at: now) }.sorted {
            ($0.allDay == true ? 0 : 1, $0.eventTime) < ($1.allDay == true ? 0 : 1, $1.eventTime)
        }
        let dayCard = Activity<TaskCard>.activities.first { $0.attributes.id == TaskCard.dayCardID && $0.activityState == .active }
        guard let first = pinned.first else {
            if let dayCard { await dayCard.end(nil, dismissalPolicy: .immediate) }
            return
        }
        let rows = pinned.prefix(6).map { TaskCard.Row(id: $0.id, title: $0.title, start: $0.eventTime, allDay: $0.allDay == true) }
        let state = TaskCard.ContentState(title: pinned.count == 1 ? first.title : "Bugün \(pinned.count) iş", start: first.eventTime,
                                          allDay: first.allDay, rows: Array(rows), more: max(0, pinned.count - rows.count))
        if let dayCard {
            if dayCard.content.state != state { await dayCard.update(ActivityContent(state: state, staleDate: nil, relevanceScore: 10)) }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            reportCard("Canlı Etkinlikler kapalı. iPhone Ayarlar > Shoot, I Forgot > Canlı Etkinlikler’i aç.")
            return
        }
        // iOS starts a card only while the app is fully in front. During launch, or when this runs
        // from a notification or a card button in the background, wait: becoming active syncs again.
        guard UIApplication.shared.applicationState == .active else { return }
        do {
            _ = try Activity.request(attributes: TaskCard(id: TaskCard.dayCardID), content: ActivityContent(state: state, staleDate: nil, relevanceScore: 10), pushType: nil)
            cardProblem = nil
        } catch {
            if case .visibility? = error as? ActivityAuthorizationError { return }   // not in front: retried on activation
            reportCard("Bildirim merkezine kart konamadı: " + error.localizedDescription)
        }
    }

    /// Ends every card and builds them again (Settings button for when something looks stuck).
    func resetCards() async {
        await settle()
        for card in Activity<TaskCard>.activities { await card.end(nil, dismissalPolicy: .immediate) }
        cardProblem = nil
        refresh()
        await settle()
    }

    /// Shows a card problem once instead of failing silently.
    private func reportCard(_ text: String) {
        guard cardProblem != text else { return }
        cardProblem = text
        message = text
    }

    private func syncNotifications() async {
        do { notificationNote = try await AlertPlan.synchronize() }
        catch { notificationNote = "Bildirimler planlanamadı. " + error.localizedDescription }
    }
}

extension Board {
    func saveNote(_ note: NoteList) {
        var all = notes.filter { $0.id != note.id }
        var edited = note
        edited.updated = .now
        all.insert(edited, at: 0)
        do {
            try NoteStore.write(all); notes = all; refresh()
            if note.remindAt != nil || note.place != nil { askForAlerts() }
        } catch { message = "Liste kaydedilemedi. " + error.localizedDescription }
    }
    func deleteNote(_ id: UUID) {
        let all = notes.filter { $0.id != id }
        do { try NoteStore.write(all); notes = all; refresh(); removeDelivered("note", id) } catch { message = error.localizedDescription }
    }

    /// Clears already shown notifications of something that was deleted.
    func removeDelivered(_ key: String, _ id: UUID) {
        let center = UNUserNotificationCenter.current()
        Task {
            let shown = await center.deliveredNotifications()
            center.removeDeliveredNotifications(withIdentifiers: shown.filter {
                ($0.request.content.userInfo[key] as? String) == id.uuidString
            }.map(\.request.identifier))
        }
    }
}

extension Board {
    /// Brings a finished or expired task back to the lists.
    func restore(_ id: UUID) {
        do {
            items = try Archive.change { all in
                if let i = all.firstIndex(where: { $0.id == id }) {
                    all[i].done = false
                    all[i].undoUntil = nil
                    if let end = all[i].end, end <= .now { all[i].end = nil }
                }
                return nil
            }
            WidgetCenter.shared.reloadAllTimelines()
            refresh()
        } catch { message = error.localizedDescription }
    }

    /// Routines still on the old Rutin-button default: important, every 30 minutes.
    var oldNaggingRoutines: [Reminder] {
        items.filter { $0.repeats != nil && !$0.done && $0.important && $0.minutes == 30 && $0.pinned == true }
    }

    /// Turns the repeat reminders off for those routines (they stay pinned and keep their time).
    func stopNagging(_ ids: Set<UUID>) {
        do {
            items = try Archive.change { all in
                for i in all.indices where ids.contains(all[i].id) { all[i].important = false }
                return nil
            }
            refresh()
        } catch { message = error.localizedDescription }
    }

    /// Permanently removes tasks from the archive.
    func erase(_ ids: Set<UUID>) {
        do {
            items = try Archive.change { all in all.removeAll { ids.contains($0.id) }; return nil }
            WidgetCenter.shared.reloadAllTimelines()
            refresh()
        } catch { message = error.localizedDescription }
    }
}

extension Board {
    func saveDeadline(_ deadline: Deadline) {
        var all = deadlines.filter { $0.id != deadline.id }
        all.append(deadline)
        all.sort { $0.due < $1.due }
        do { try DeadlineStore.write(all); deadlines = all; refresh(); askForAlerts() } catch { message = "Kaydedilemedi. " + error.localizedDescription }
    }
    func deleteDeadline(_ id: UUID) {
        let all = deadlines.filter { $0.id != id }
        do { try DeadlineStore.write(all); deadlines = all; refresh(); removeDelivered("deadline", id) } catch { message = error.localizedDescription }
    }
}

extension Board {
    /// Asks for notifications the first time something that reminds is saved (iOS shows the
    /// question once); without this nothing would ring until the card on the home screen was tapped.
    func askForAlerts() {
        guard !Demo.enabled, UIApplication.shared.applicationState == .active else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            refresh()
        }
    }
}

extension Board {
    func cycleChanged() { cycle = CycleStore.read(); refresh(); WidgetCenter.shared.reloadTimelines(ofKind: "cycle") }
}

extension Board {
    /// The study plan is saved in one place; the calendar and notifications read it from here.
    func saveStudy(_ plan: StudyPlan) {
        do { try StudyStore.write(plan); studyPlan = plan; refresh(); askForAlerts() }
        catch { message = "Çalışma programı kaydedilemedi. " + error.localizedDescription }
    }
}
