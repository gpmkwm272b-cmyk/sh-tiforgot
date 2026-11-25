import Foundation

enum Horizon: String, Codable, CaseIterable {
    case near, later
    var title: String { self == .near ? "Yakın zamanda" : "Uzun vadede" }
}

struct Reminder: Identifiable, Codable, Equatable {
    var id = UUID()
    var title = ""
    var horizon = Horizon.near
    var start = Date()
    var end: Date?
    var important = false
    var minutes = 60
    var done = false
    var meeting: Bool?
    var link: URL?
    var photoID: UUID?

    // Optional fields keep archives from earlier versions readable.
    var meetingAt: Date?
    var alertAt: Date?
    var snoozedUntil: Date?
    var undoUntil: Date?

    var eventTime: Date { meetingAt ?? start }
    var alertTime: Date { max(alertAt ?? start, snoozedUntil ?? .distantPast) }

    func canUndo(at date: Date) -> Bool {
        done && (undoUntil ?? .distantPast) > date && (end ?? .distantFuture) > date
    }

    func active(at date: Date) -> Bool {
        !done && start <= date && (end.map { date < $0 } ?? true)
    }
}

struct Invitation {
    var dates: [Date] = []
    var links: [URL] = []
    var day: Date?
    var dayChoices: [Date] = []

    init(_ text: String) {
        let full = NSRange(text.startIndex..., in: text)
        let source = NSMutableString(string: text)
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for match in detector.matches(in: text, range: full).reversed() {
                if let url = match.url, ["https", "http"].contains(url.scheme?.lowercased() ?? ""), !links.contains(url) {
                    links.insert(url, at: 0)
                }
                source.replaceCharacters(in: match.range, with: " ")
            }
        }
        let words = (source as String).lowercased(with: Locale(identifier: "tr_TR"))
        let range = NSRange(words.startIndex..., in: words)
        let ns = words as NSString
        let calendar = TurkeyCalendar.cal
        let now = Date()
        var anchors: [(NSRange, Date)] = []
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
        let detected = detector?.matches(in: words, range: range) ?? []
        // ICU reads "[:" as the start of a property class, so keep ":" out of first place in sets.
        let dayPattern = #"\b(bugün|yarın|\d{1,2}[./\-]\d{1,2}[./\-]\d{4})\b"#
        let clockPattern = #"(?<![\d./:])([01]?\d|2[0-3])[.:]([0-5]\d)(?![./:]\d|\d)"#
        guard let days = try? NSRegularExpression(pattern: dayPattern),
              let clocks = try? NSRegularExpression(pattern: clockPattern) else { return }
        for match in days.matches(in: words, range: range) {
            let token = ns.substring(with: match.range)
            var date: Date?
            if token == "bugün" || token == "yarın" {
                date = calendar.date(byAdding: .day, value: token == "yarın" ? 1 : 0, to: now)
            } else {
                let n = token.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
                if n.count == 3 {
                    let parts = DateComponents(year: n[2], month: n[1], day: n[0])
                    if parts.isValidDate(in: calendar) { date = calendar.date(from: parts) }
                }
            }
            if let date { anchors.append((match.range, date)) }
        }
        for match in detected where match.date != nil {
            let fragment = ns.substring(with: match.range)
            // A clock on its own must inherit the day from the invitation.
            let remainder = clocks.stringByReplacingMatches(in: fragment, range: NSRange(fragment.startIndex..., in: fragment), withTemplate: "")
            if remainder.range(of: #"\d|pazartesi|salı|çarşamba|perşembe|cuma|cumartesi|pazar|today|tomorrow|monday|tuesday|wednesday|thursday|friday|saturday|sunday"#, options: .regularExpression) != nil,
               !anchors.contains(where: { NSIntersectionRange($0.0, match.range).length > 0 }),
               let date = match.date {
                anchors.append((match.range, date))
            }
        }
        anchors.sort { $0.0.location < $1.0.location }
        dayChoices = Array(Set(anchors.map { calendar.startOfDay(for: $0.1) })).sorted()
        day = anchors.first?.1 ?? detected.first?.date
        for clock in clocks.matches(in: words, range: range) {
            guard let h = Int(ns.substring(with: clock.range(at: 1))),
                  let m = Int(ns.substring(with: clock.range(at: 2))) else { continue }
            let base = anchors.last(where: { $0.0.location <= clock.range.location })?.1 ?? day ?? now
            var date = calendar.date(bySettingHour: h, minute: m, second: 0, of: base)
            if let explicit = detected.first(where: {
                NSIntersectionRange($0.range, clock.range).length > 0 &&
                ns.substring(with: $0.range).range(of: #"\b(am|pm|utc|gmt)\b"#, options: .regularExpression) != nil
            })?.date { date = explicit }
            if let date, !dates.contains(date) { dates.append(date) }
        }
        if dates.isEmpty {
            for match in detected {
                guard let date = match.date,
                      ns.substring(with: match.range).range(of: #"\b\d{1,2}\s*(am|pm)\b"#, options: .regularExpression) != nil else { continue }
                if !dates.contains(date) { dates.append(date) }
            }
        }
    }
}

struct AlertPlan {
    struct Event {
        let item: Reminder
        var date: Date
        let repeating: Bool
        var key: String {
            let when = repeating ? "repeat" : String(Int(date.timeIntervalSince1970))
            return ["v2", item.id.uuidString, when, String(item.minutes), item.horizon.rawValue,
                    String(Int(item.eventTime.timeIntervalSince1970)), item.link == nil ? "task" : "join", item.title].joined(separator: "|")
        }
        var following: Event? {
            guard !repeating, item.important, item.minutes > 0 else { return nil }
            let next = date.addingTimeInterval(Double(item.minutes * 60))
            guard next < (item.end ?? .distantFuture) else { return nil }
            return Event(item: item, date: next, repeating: false)
        }
    }

    var events: [Event] = []
    var missedFirst: [String] = []
    var limitedRepeats: [String] = []

    static func make(_ items: [Reminder], now: Date, capacity: Int = 64) -> AlertPlan {
        var result = AlertPlan()
        var first: [Event] = []
        for item in items where !item.done && (item.end ?? .distantFuture) > now {
            let anchor = item.alertTime
            var next = anchor
            var repeating = false
            if next <= now {
                guard item.important && item.minutes > 0 else { continue }
                let interval = Double(item.minutes * 60)
                repeating = item.end == nil
                next = repeating ? now.addingTimeInterval(interval) :
                    anchor.addingTimeInterval((floor(now.timeIntervalSince(anchor) / interval) + 1) * interval)
            }
            if next < (item.end ?? .distantFuture) {
                first.append(Event(item: item, date: next, repeating: repeating))
            }
        }
        func ordered(_ a: Event, _ b: Event) -> Bool {
            a.date == b.date ? a.item.id.uuidString < b.item.id.uuidString : a.date < b.date
        }
        first.sort(by: ordered)
        result.events = Array(first.prefix(capacity))
        result.missedFirst = first.dropFirst(capacity).map { $0.item.title }
        var repeats = result.events.compactMap(\.following)
        while result.events.count < capacity && !repeats.isEmpty {
            repeats.sort(by: ordered)
            let event = repeats.removeFirst()
            result.events.append(event)
            if let next = event.following { repeats.append(next) }
        }
        result.limitedRepeats = Array(Set(repeats.map { $0.item.title })).sorted()
        return result
    }

}
