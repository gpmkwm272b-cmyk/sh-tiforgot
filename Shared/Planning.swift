import Foundation

enum Horizon: String, Codable, CaseIterable {
    case near, later
    var title: String { self == .near ? "Bugün" : "Bir ara" }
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
    var repeats: Recurrence?
    var place: Place?
    var onLeave: Bool?
    var pinned: Bool?
    var repeatDays: Int?
    /// Routine extras: what it is, its times (minutes after midnight), steps, and when it was done.
    var kind: RoutineKind?
    var times: [Int]?
    var steps: String?
    var doneLog: [Date]?
    /// A routine without a set time: it sits pinned all day and sends no timed reminder
    /// (unless marked important, which nags from 09.00).
    var allDay: Bool?

    /// Days in the last week on which this routine was done at least once.
    func doneDays(lastDays: Int = 7, now: Date = .now) -> Int {
        let cal = TurkeyCalendar.cal
        let from = cal.date(byAdding: .day, value: -(lastDays - 1), to: cal.startOfDay(for: now))!
        return Set((doneLog ?? []).filter { $0 >= from }.map { cal.startOfDay(for: $0) }).count
    }

    var repeatTitle: String? {
        guard let rule = repeats else { return nil }
        return rule == .everyDays ? "\(repeatDays ?? 2) günde bir" : rule.title
    }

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
        for item in items where !item.done && item.place == nil && (item.end ?? .distantFuture) > now
            && !(item.allDay == true && !item.important) {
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

enum Recurrence: String, Codable, CaseIterable {
    case daily, everyDays, weekdays, weekly, monthly, yearly
    var title: String {
        switch self {
        case .daily: "Her gün"
        case .weekdays: "Hafta içi her gün"
        case .weekly: "Her hafta"
        case .monthly: "Her ay"
        case .yearly: "Her yıl"
        case .everyDays: "Ara sıra (birkaç günde bir)"
        }
    }
    func next(after date: Date, days: Int = 2) -> Date {
        let cal = TurkeyCalendar.cal
        switch self {
        case .daily: return cal.date(byAdding: .day, value: 1, to: date)!
        case .everyDays: return cal.date(byAdding: .day, value: max(1, days), to: date)!
        case .weekly: return cal.date(byAdding: .weekOfYear, value: 1, to: date)!
        case .monthly: return cal.date(byAdding: .month, value: 1, to: date)!
        case .yearly: return cal.date(byAdding: .year, value: 1, to: date)!
        case .weekdays:
            var day = cal.date(byAdding: .day, value: 1, to: date)!
            while cal.isDateInWeekend(day) { day = cal.date(byAdding: .day, value: 1, to: day)! }
            return day
        }
    }
}

extension Reminder {
    /// Moves a repeating task to its next occurrence after `now`, keeping its offsets.
    /// "30 dakikada bir", "Saatte bir", "Günde bir" for the important-reminder interval.
    static func everyText(_ minutes: Int) -> String {
        switch minutes {
        case 60: "Saatte bir"
        case 1440: "Günde bir"
        case let m where m % 60 == 0: "\(m / 60) saatte bir"
        default: "\(minutes) dakikada bir"
        }
    }

    func advanced(after now: Date) -> Reminder? {
        guard let rule = repeats else { return nil }
        var event = eventTime
        if let slots = times?.sorted(), !slots.isEmpty, meeting != true {
            // Several times a day: take the next slot, moving to the next repeat day when the day runs out.
            let cal = TurkeyCalendar.cal
            var day = cal.startOfDay(for: eventTime)
            var found: Date?
            for _ in 0..<800 {
                for minutes in slots {
                    let slot = day.addingTimeInterval(Double(minutes * 60))
                    if slot > eventTime && slot > now { found = slot; break }
                }
                if found != nil { break }
                day = cal.startOfDay(for: rule.next(after: day, days: repeatDays ?? 2))
            }
            guard let found else { return nil }
            event = found
        } else {
            // An all-day routine missed yesterday is due today (from midnight), not tomorrow.
            let dayStart = TurkeyCalendar.cal.startOfDay(for: now)
            repeat { event = rule.next(after: event, days: repeatDays ?? 2) } while allDay == true ? event < dayStart : event <= now
        }
        let delta = event.timeIntervalSince(eventTime)
        var copy = self
        copy.start = start.addingTimeInterval(delta)
        copy.meetingAt = meetingAt?.addingTimeInterval(delta)
        copy.alertAt = alertAt?.addingTimeInterval(delta)
        copy.end = end?.addingTimeInterval(delta)
        copy.snoozedUntil = nil
        copy.done = false
        copy.undoUntil = nil
        return copy
    }
}

/// Reads a command out of free text. Order and commas don't matter:
/// "yarın 15.00 dişçi", "akşam 9 spor sabitle", "yarın saat 7 alarm", "her gün 22.00 cilt bakımı önemli",
/// "30 dk sonra çamaşır", "cuma 9:30 toplantı".
struct QuickParse {
    var title: String
    var date: Date?
    var isAlarm = false
    var pinned = false
    var important = false
    var repeats: Recurrence?

    init(_ text: String, now: Date = .now) {
        let cal = TurkeyCalendar.cal
        let lower = text.lowercased(with: Locale(identifier: "tr_TR"))
        let source = (lower as NSString).length == (text as NSString).length ? lower : text.lowercased()
        let ns = source as NSString
        var cut: [NSRange] = []
        func taken(_ r: NSRange) -> Bool { cut.contains { NSIntersectionRange($0, r).length > 0 } }
        func find(_ pattern: String) -> NSTextCheckingResult? {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
            return re.matches(in: source, range: NSRange(location: 0, length: ns.length)).first { !taken($0.range) }
        }
        func int(_ m: NSTextCheckingResult, _ i: Int) -> Int? {
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : Int(ns.substring(with: r))
        }
        func word(_ m: NSTextCheckingResult, _ i: Int) -> String? {
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
        let suffix = #"(?:'?(?:de|da|te|ta|e|a|ye|ya))?"#
        let weekdays = ["pazar", "pazartesi", "salı", "çarşamba", "perşembe", "cuma", "cumartesi"]
        let months = ["ocak", "şubat", "mart", "nisan", "mayıs", "haziran", "temmuz", "ağustos", "eylül", "ekim", "kasım", "aralık"]
        let dayWords = #"bugün|yarın|öbür gün|"# + weekdays.sorted { $0.count > $1.count }.joined(separator: "|")

        // Keywords.
        if let m = find(#"\b(beni uyandır|uyandır|alarmı|alarm)\b"#) { isAlarm = true; cut.append(m.range) }
        if let m = find(#"\b(sabitle|sabit)\b"#) { pinned = true; cut.append(m.range) }
        if let m = find(#"\bönemli\b"#) { important = true; cut.append(m.range) }
        for (pattern, rule) in [(#"\bher ?gün\b"#, Recurrence.daily), (#"\bhafta ?içi( her gün)?\b"#, .weekdays),
                                (#"\bher hafta\b"#, .weekly), (#"\bher ay\b"#, .monthly), (#"\bher yıl\b"#, .yearly)] {
            if repeats == nil, let m = find(pattern) { repeats = rule; cut.append(m.range) }
        }

        var result: Date?
        if let m = find(#"\b(\d{1,3})\s*(dk|dakika|sa|saat)\s*sonra\b"#), let n = int(m, 1) {
            let unit = ns.substring(with: m.range(at: 2))
            result = now.addingTimeInterval(Double(n) * (unit.hasPrefix("d") ? 60 : 3600))
            cut.append(m.range)
        } else {
            var day: Date?
            var hour: Int?
            var minute = 0
            var period: String?
            // "11.30" is written as a 24-hour clock: it means 11.30 in the day, not 23.30.
            var exact = false
            var leadingZero = false
            func setDay(_ token: String) {
                let start = cal.startOfDay(for: now)
                switch token {
                case "bugün": day = start
                case "yarın": day = cal.date(byAdding: .day, value: 1, to: start)
                case "öbür gün": day = cal.date(byAdding: .day, value: 2, to: start)
                default:
                    if let index = weekdays.firstIndex(of: token) {
                        let today = cal.component(.weekday, from: now)
                        day = cal.date(byAdding: .day, value: (index + 1 - today + 7) % 7, to: start)
                    }
                }
            }
            // "yarın 8", "yarın saat 7", "cuma 9.30" — a number right after the day is the hour.
            if let m = find(#"\b("# + dayWords + #")\s+(?:saat\s*)?(\d{1,2})(?:[.:](\d{2}))?(?!\s*(?:dk|dakika|sa\b|saat\s+sonra|adet|tane|kg|kilo|gr|gram|lt|litre|tl|lira|paket|kutu|şişe|kişi|sayfa))\b"# + suffix),
               let h = int(m, 2), h <= 23 {
                setDay(word(m, 1)!)
                hour = h; minute = int(m, 3) ?? 0
                exact = m.range(at: 3).location != NSNotFound
                leadingZero = word(m, 2)?.hasPrefix("0") == true
                cut.append(m.range)
            } else if let m = find(#"\b("# + dayWords + #")\b"# + suffix) {
                setDay(word(m, 1)!)
                cut.append(m.range)
            } else if let m = find(#"\b(\d{1,2})[./](\d{1,2})(?:[./](\d{4}))?\b"#), let d = int(m, 1), let mo = int(m, 2), (1...12).contains(mo), (1...31).contains(d) {
                var parts = DateComponents(year: int(m, 3) ?? cal.component(.year, from: now), month: mo, day: d)
                if let found = cal.date(from: parts), int(m, 3) == nil, found < cal.startOfDay(for: now) { parts.year! += 1 }
                day = cal.date(from: parts)
                cut.append(m.range)
            } else if let m = find(#"\b(\d{1,2})\s+("# + months.joined(separator: "|") + #")\b"#), let d = int(m, 1) {
                let mo = months.firstIndex(of: word(m, 2)!)! + 1
                var parts = DateComponents(year: cal.component(.year, from: now), month: mo, day: d)
                if let found = cal.date(from: parts), found < cal.startOfDay(for: now) { parts.year! += 1 }
                day = cal.date(from: parts)
                cut.append(m.range)
            }
            // "akşam 9", "sabah 7.30", "öğleden sonra 3", or just "akşam".
            if let m = find(#"\b(sabah|öğleden sonra|öğlen|öğle|akşam|gece)\b(?:\s+(?:saat\s*)?(\d{1,2})(?:[.:](\d{2}))?\b"# + suffix + ")?") {
                period = word(m, 1)
                if hour == nil, let h = int(m, 2), h <= 23 { hour = h; minute = int(m, 3) ?? 0 }
                cut.append(m.range)
            }
            if hour == nil, let m = find(#"(?:\bsaat\s*)?(?<![\d.:/])([01]?\d|2[0-3])[.:]([0-5]\d)(?![\d.:/])"# + suffix) {
                hour = int(m, 1); minute = int(m, 2) ?? 0; cut.append(m.range)
                exact = true
                leadingZero = word(m, 1)?.hasPrefix("0") == true
            } else if hour == nil, let m = find(#"\bsaat\s*([01]?\d|2[0-3])\b"# + suffix) {
                hour = int(m, 1); cut.append(m.range)
            } else if hour == nil, let m = find(#"(?<![\d.:/])\b([01]?\d|2[0-3])'?(?:de|da|te|ta)\b"#) {
                hour = int(m, 1); cut.append(m.range)
            }

            // "yarın elma 8": with a day or time of day present, a lone number anywhere is the hour
            // (but not quantities like "2 kg", "3 tane").
            if hour == nil, day != nil || period != nil,
               let re = try? NSRegularExpression(pattern: #"(?<![\d.:/,])\b([01]?\d|2[0-3])\b(?![.:,]\d)(?!\s*(?:adet|tane|kg|kilo|gr|gram|lt|litre|tl|lira|paket|kutu|şişe|dk|dakika|kişi|sayfa))"#),
               let m = re.matches(in: source, range: NSRange(location: 0, length: ns.length)).last(where: { !taken($0.range) }),
               let h = int(m, 1) {
                hour = h
                cut.append(m.range)
            }
            if var h = hour {
                switch period {
                case "sabah": if h == 12 { h = 0 }
                case "öğle", "öğlen": if h < 6 { h += 12 }
                case "öğleden sonra", "akşam": if h < 12 { h += 12 }
                case "gece": if h >= 7 && h < 12 { h += 12 }
                default: if (1...6).contains(h) && !leadingZero { h += 12 }   // "saat 3" is almost always the afternoon; "05.30" is not.
                }
                var base = day ?? cal.startOfDay(for: now)
                var date = cal.date(bySettingHour: h, minute: minute, second: 0, of: base)!
                if day == nil && date <= now {
                    if period == nil, h < 12, !exact, let later = cal.date(bySettingHour: h + 12, minute: minute, second: 0, of: base), later > now {
                        date = later
                    } else {
                        base = cal.date(byAdding: .day, value: 1, to: base)!
                        date = cal.date(bySettingHour: h, minute: minute, second: 0, of: base)!
                    }
                }
                result = date
            } else if day != nil || period != nil {
                let defaults = ["sabah": 9, "öğle": 12, "öğlen": 12, "öğleden sonra": 15, "akşam": 19, "gece": 22]
                let h = period.flatMap { defaults[$0] } ?? 9
                var base = day ?? cal.startOfDay(for: now)
                var date = cal.date(bySettingHour: h, minute: 0, second: 0, of: base)!
                if day == nil && date <= now { base = cal.date(byAdding: .day, value: 1, to: base)!; date = cal.date(bySettingHour: h, minute: 0, second: 0, of: base)! }
                result = date
            }
        }
        let cleaned = NSMutableString(string: text)
        for range in cut.sorted(by: { $0.location > $1.location }) { cleaned.replaceCharacters(in: range, with: " ") }
        title = (cleaned as String).replacingOccurrences(of: ",", with: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " .;:-"))
        date = result
    }
}

/// A saved spot for arrive/leave reminders.
struct Place: Codable, Equatable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var latitude: Double
    var longitude: Double
    var radius: Double = 150
}

/// A list of free-form notes, such as a shopping list.
struct NoteList: Codable, Equatable, Identifiable {
    var id = UUID()
    var title = ""
    var body = ""
    var updated = Date()
    var remindAt: Date?
    var place: Place?
    var onLeave: Bool?
}

/// Where the car was left.
struct ParkSpot: Codable, Equatable {
    var latitude: Double?
    var longitude: Double?
    var note = ""
    var hasPhoto = false
    var saved = Date()
    var remindAt: Date?
}

enum RoutineKind: String, Codable, CaseIterable {
    case medicine, skin, sport, other
    var emoji: String {
        switch self { case .medicine: "💊"; case .skin: "🧴"; case .sport: "💪"; case .other: "📌" }
    }
    var title: String {
        switch self { case .medicine: "İlaç"; case .skin: "Cilt bakımı"; case .sport: "Spor"; case .other: "Diğer" }
    }
}

/// A project or submission with a due date and optional milestones.
struct Deadline: Codable, Equatable, Identifiable {
    struct Step: Codable, Equatable, Identifiable {
        var id = UUID()
        var title = ""
        var due: Date?
        var done = false
    }
    var id = UUID()
    var title = ""
    var due = Date()
    var steps: [Step] = []
    var note = ""
    var finished: Date?

    func daysLeft(now: Date = .now) -> Int {
        let cal = TurkeyCalendar.cal
        return cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: due)).day ?? 0
    }
    var progress: Double {
        steps.isEmpty ? 0 : Double(steps.filter(\.done).count) / Double(steps.count)
    }
    /// 09.00 heads-ups a week, three days and a day before, and on the morning itself.
    func alertDates(now: Date = .now) -> [(Date, String)] {
        let cal = TurkeyCalendar.cal
        let day = cal.startOfDay(for: due)
        var result: [(Date, String)] = []
        for (lead, text) in [(7, "1 hafta kaldı"), (3, "3 gün kaldı"), (1, "Yarın son gün"), (0, "Bugün son gün")] {
            let at = cal.date(bySettingHour: 9, minute: 0, second: 0, of: cal.date(byAdding: .day, value: -lead, to: day)!)!
            if at > now && at < due { result.append((at, text)) }
        }
        for step in steps where !step.done {
            guard let stepDue = step.due else { continue }
            let at = cal.date(bySettingHour: 9, minute: 0, second: 0, of: cal.startOfDay(for: stepDue))!
            if at > now { result.append((at, "Adım: " + step.title)) }
        }
        return result
    }
}

/// Menstrual cycle log and an on-device estimate. Not a contraceptive method.
struct CycleLog: Codable, Equatable {
    struct Period: Codable, Equatable, Identifiable {
        var id = UUID()
        var start: Date
        var end: Date?
        var flow: Int?          // 1 light … 3 heavy
        var note = ""
    }
    enum Flow: Int, Codable, CaseIterable {
        case spotting, light, medium, heavy
        var title: String { ["Lekelenme", "Hafif", "Orta", "Yoğun"][rawValue] }
    }
    enum Symptom: String, Codable, CaseIterable {
        case cramps, headache, acne, bloating, breasts, backPain, fatigue, mood, anxiety, cravings, nausea, sleep
        var title: String {
            switch self {
            case .cramps: "Kramp"; case .headache: "Baş ağrısı"; case .acne: "Sivilce"; case .bloating: "Şişkinlik"
            case .breasts: "Göğüs hassasiyeti"; case .backPain: "Bel ağrısı"; case .fatigue: "Yorgunluk"; case .mood: "Ruh hali değişimi"
            case .anxiety: "Kaygı"; case .cravings: "Tatlı krizi / iştah"; case .nausea: "Bulantı"; case .sleep: "Uyku sorunu"
            }
        }
        var emoji: String {
            switch self {
            case .cramps: "🌀"; case .headache: "🤕"; case .acne: "🔴"; case .bloating: "🎈"; case .breasts: "💗"; case .backPain: "🦴"
            case .fatigue: "😴"; case .mood: "🎭"; case .anxiety: "😟"; case .cravings: "🍫"; case .nausea: "🤢"; case .sleep: "🌙"
            }
        }
    }
    /// One day's notes: bleeding, symptoms and free text.
    struct DayLog: Codable, Equatable, Identifiable {
        var date: Date
        var flow: Flow?
        var symptoms: [Symptom] = []
        var note = ""
        var id: Date { date }
        var isEmpty: Bool { flow == nil && symptoms.isEmpty && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    /// Situations that change what a cycle looks like; predictions and warnings adapt to them.
    enum Factor: String, Codable, CaseIterable {
        case pregnant, breastfeeding, hormonal
        var title: String {
            switch self { case .pregnant: "Hamileyim"; case .breastfeeding: "Emziriyorum"; case .hormonal: "Hormonal doğum kontrolü" }
        }
    }

    var enabled = false
    var forPartner = false
    var faceID = false
    var periods: [Period] = []
    // Optional so that logs saved by earlier versions still load.
    var days: [DayLog]?
    var factor: Factor?
    var healthSync: Bool?
    /// "Kendim / Partnerim" was chosen on the cycle screen (asked once, up front).
    var whoChosen: Bool?
    /// Where the last Apple Health read stopped, per record type; later reads only take records
    /// added since, so something deleted here does not come back from Health.
    var healthAnchors: [String: Data]?

    /// Period dates are not expected while pregnant or breastfeeding.
    var predictsPeriods: Bool { factor != .pregnant && factor != .breastfeeding }
    /// Fertile days mean nothing on hormonal birth control, pregnancy or breastfeeding.
    var showsFertility: Bool { factor == nil }

    func day(_ date: Date) -> DayLog? {
        let d = TurkeyCalendar.cal.startOfDay(for: date)
        return days?.first { $0.date == d }
    }

    /// Saves a day's notes (an empty entry removes it). Bleeding on a day outside any period
    /// starts or extends one, so logging day by day builds the period history.
    mutating func setDay(_ entry: DayLog, now: Date = .now) {
        let cal = TurkeyCalendar.cal
        var e = entry
        e.date = cal.startOfDay(for: entry.date)
        let wasBleeding = day(e.date)?.flow.map { $0 != .spotting } ?? false
        var all = (days ?? []).filter { $0.date != e.date }
        if !e.isEmpty { all.append(e) }
        days = all.sorted { $0.date < $1.date }
        let isBleeding = e.flow.map { $0 != .spotting } ?? false
        if isBleeding { markBleeding(e.date, now: now) }
        else if wasBleeding { unmarkBleeding(e.date) }
    }

    /// Undoes `markBleeding` for a day whose bleeding was taken back: a one-day period goes away,
    /// and a period that starts or ends on that day shrinks by it. A day in the middle stays.
    mutating func unmarkBleeding(_ day: Date) {
        let cal = TurkeyCalendar.cal
        let d = cal.startOfDay(for: day)
        guard let i = periods.firstIndex(where: { cal.startOfDay(for: $0.start) <= d && d <= cal.startOfDay(for: $0.end ?? $0.start) }) else { return }
        let s = cal.startOfDay(for: periods[i].start)
        let e = cal.startOfDay(for: periods[i].end ?? periods[i].start)
        if s == d && e == d { periods.remove(at: i) }
        else if s == d { periods[i].start = cal.date(byAdding: .day, value: 1, to: d)! }
        else if e == d { periods[i].end = cal.date(byAdding: .day, value: -1, to: d)! }
    }

    /// A period never marked over ends at its usual length once more than 12 days have passed,
    /// so it does not run on for weeks, swallow next month's bleeding or keep "Regl bitti" up.
    mutating func closeForgotten(before day: Date = .now) {
        let cal = TurkeyCalendar.cal
        let d = cal.startOfDay(for: day)
        guard periods.contains(where: { $0.end == nil }) else { return }
        let usual = max(1, Int(CyclePrediction(self, now: day).averagePeriod.rounded()))
        for i in periods.indices where periods[i].end == nil {
            let s = cal.startOfDay(for: periods[i].start)
            if let limit = cal.date(byAdding: .day, value: 11, to: s), d > limit {
                periods[i].end = cal.date(byAdding: .day, value: usual - 1, to: s)
            }
        }
    }

    mutating func markBleeding(_ day: Date, now: Date = .now) {
        let cal = TurkeyCalendar.cal
        let d = cal.startOfDay(for: day)
        func dayOf(_ x: Date) -> Date { cal.startOfDay(for: x) }
        closeForgotten(before: d)
        // Already inside a period (an ongoing one counts up to today).
        if periods.contains(where: { dayOf($0.start) <= d && d <= dayOf($0.end ?? now) }) { return }
        if let i = periods.firstIndex(where: { $0.end.map { cal.date(byAdding: .day, value: 1, to: dayOf($0))! == d } ?? false }) {
            periods[i].end = d; return
        }
        if let i = periods.firstIndex(where: { cal.date(byAdding: .day, value: -1, to: dayOf($0.start))! == d }) {
            periods[i].start = d; return
        }
        periods.append(Period(start: d, end: cal.isDate(d, inSameDayAs: now) ? nil : d))
        periods.sort { $0.start < $1.start }
    }
}

/// Patterns learned from the log: symptoms that usually come before a period, and signs worth
/// mentioning to a doctor. Thresholds follow the kinds of checks Apple Health describes.
struct CycleInsights {
    struct Pattern: Equatable {
        let symptom: CycleLog.Symptom
        let lead: Int        // typical days before the period
        let cycles: Int      // in how many cycles it showed up
    }
    enum Deviation: String, CaseIterable {
        case irregular, infrequent, prolonged, spotting
        var title: String {
            switch self {
            case .irregular: "Düzensiz döngüler"
            case .infrequent: "Seyrek regl"
            case .prolonged: "Uzun süren regl"
            case .spotting: "Tekrarlayan lekelenme"
            }
        }
        var detail: String {
            switch self {
            case .irregular: "Son 6 ayda döngü uzunlukların arasında 17 günden fazla fark var."
            case .infrequent: "Son 6 ayda en fazla 2 regl kaydın var."
            case .prolonged: "Son 6 ayda en az 2 regl 10 gün ya da daha uzun sürdü."
            case .spotting: "Son 6 ayda en az 2 döngüde regl dışında lekelenme kaydettin."
            }
        }
    }

    var pms: [Pattern] = []
    var deviations: [Deviation] = []

    init(_ log: CycleLog, now: Date = .now) {
        let cal = TurkeyCalendar.cal
        let today = cal.startOfDay(for: now)
        let starts = log.periods.map { cal.startOfDay(for: $0.start) }.sorted()
        let days = log.days ?? []
        func dayDiff(_ a: Date, _ b: Date) -> Int { cal.dateComponents([.day], from: a, to: b).day ?? 0 }

        // PMS: symptoms logged 1–5 days before a period, in at least 2 cycles and half of the
        // cycles that have any notes in that stretch.
        var leads: [CycleLog.Symptom: [Int]] = [:]
        var observed = 0
        for start in starts where start <= today {
            let before = days.filter { let d = dayDiff($0.date, start); return (1...5).contains(d) }
            if !before.isEmpty { observed += 1 }
            var earliest: [CycleLog.Symptom: Int] = [:]
            for entry in before {
                for s in entry.symptoms { earliest[s] = max(earliest[s] ?? 0, dayDiff(entry.date, start)) }
            }
            for (s, lead) in earliest { leads[s, default: []].append(lead) }
        }
        pms = leads.compactMap { s, list in
            guard list.count >= 2, list.count * 2 >= observed else { return nil }
            let sorted = list.sorted()
            return Pattern(symptom: s, lead: sorted[sorted.count / 2], cycles: list.count)
        }.sorted { ($0.cycles, $0.lead) > ($1.cycles, $1.lead) }

        // Deviations: only from the last 6 months, and not while a factor explains them.
        guard log.factor == nil else { return }
        let from = cal.date(byAdding: .day, value: -182, to: today)!
        let recent = starts.filter { $0 >= from }
        var lengths: [Int] = []
        for (a, b) in zip(starts, starts.dropFirst()) where b >= from {
            let d = dayDiff(a, b)
            if (10...120).contains(d) { lengths.append(d) }
        }
        if lengths.count >= 3, let lo = lengths.min(), let hi = lengths.max(), hi - lo >= 17 { deviations.append(.irregular) }
        if let first = starts.first, first <= from, recent.count <= 2 { deviations.append(.infrequent) }
        let long = log.periods.filter { p in
            guard let end = p.end, cal.startOfDay(for: p.start) >= from else { return false }
            return dayDiff(cal.startOfDay(for: p.start), cal.startOfDay(for: end)) + 1 >= 10
        }
        if long.count >= 2 { deviations.append(.prolonged) }
        let inPeriod: (Date) -> Bool = { d in
            log.periods.contains { cal.startOfDay(for: $0.start) <= d && d <= cal.startOfDay(for: $0.end ?? now) }
        }
        let spottingCycles = Set(days.filter { $0.flow == .spotting && $0.date >= from && !inPeriod($0.date) }
            .map { d in starts.last(where: { $0 <= d.date }) ?? .distantPast })
        if spottingCycles.count >= 2 { deviations.append(.spotting) }
    }

    /// Days before the next predicted period when the usual symptoms tend to start.
    func pmsWindow(before next: Date) -> (from: Date, to: Date)? {
        guard let lead = pms.map(\.lead).max() else { return nil }
        let cal = TurkeyCalendar.cal
        return (cal.date(byAdding: .day, value: -lead, to: next)!, cal.date(byAdding: .day, value: -1, to: next)!)
    }
}

struct CyclePrediction {
    enum Level: Int { case low, medium, high, peak }
    var averageCycle: Double
    var averagePeriod: Double
    var spread: Double              // standard deviation in days
    var cycleCount: Int
    var nextStarts: [Date]          // most likely start of the next cycles
    var lastStart: Date?

    var confidence: String {
        if cycleCount >= 5 && spread <= 2 { return "Yüksek" }
        if cycleCount >= 3 && spread <= 5 { return "Orta" }
        return "Düşük"
    }
    var regular: Bool { cycleCount >= 3 && spread <= 3 }
    /// Half-width of the window around each predicted start.
    var window: Int { cycleCount < 2 ? 3 : min(7, max(1, Int((spread * 1.2).rounded()))) }

    init(_ log: CycleLog, now: Date = .now) {
        let cal = TurkeyCalendar.cal
        let starts = log.periods.map { cal.startOfDay(for: $0.start) }.sorted()
        var lengths: [Double] = []
        for (a, b) in zip(starts, starts.dropFirst()) {
            let d = Double(cal.dateComponents([.day], from: a, to: b).day ?? 0)
            if (15...60).contains(d) { lengths.append(d) }
        }
        let recent = Array(lengths.suffix(12))
        // Recent cycles count more.
        let weights = recent.indices.map { Double($0 + 1) }
        let total = weights.reduce(0, +)
        averageCycle = recent.isEmpty ? 28 : zip(recent, weights).map { $0 * $1 }.reduce(0, +) / total
        let mean = recent.isEmpty ? 28 : recent.reduce(0, +) / Double(recent.count)
        spread = recent.count < 2 ? 0 : sqrt(recent.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(recent.count - 1))
        cycleCount = recent.count
        let periodLengths = log.periods.compactMap { p in p.end.map { Double((cal.dateComponents([.day], from: cal.startOfDay(for: p.start), to: cal.startOfDay(for: $0)).day ?? 4) + 1) } }
            .filter { (1...12).contains($0) }
        averagePeriod = periodLengths.isEmpty ? 5 : periodLengths.reduce(0, +) / Double(periodLengths.count)
        lastStart = starts.last
        var next: [Date] = []
        let window = recent.count < 2 ? 3 : min(7, max(1, Int((spread * 1.2).rounded())))
        if let last = starts.last {
            var k = 1.0
            while next.count < 6 {
                let d = cal.date(byAdding: .day, value: Int((averageCycle * k).rounded()), to: last)!
                if d >= cal.date(byAdding: .day, value: -window, to: cal.startOfDay(for: now))! { next.append(d) }
                k += 1
                if k > 40 { break }
            }
        }
        nextStarts = next
    }

    /// The period going on today: started, not marked over, and not past its usual length.
    /// `left` is the days still expected after today (0 = expected to end today).
    func ongoing(_ log: CycleLog, now: Date = .now) -> (day: Int, left: Int)? {
        let cal = TurkeyCalendar.cal
        let today = cal.startOfDay(for: now)
        guard let open = log.periods.last(where: { $0.end == nil }) else { return nil }
        let s = cal.startOfDay(for: open.start)
        guard s <= today else { return nil }
        let day = (cal.dateComponents([.day], from: s, to: today).day ?? 0) + 1
        let length = max(1, Int(averagePeriod.rounded()))
        guard day <= length else { return nil }
        return (day, length - day)
    }

    /// Headline for the home card and widget: the ongoing period's end, else the next start.
    func headline(_ log: CycleLog, now: Date = .now) -> (title: String, sub: String?)? {
        let cal = TurkeyCalendar.cal
        if let now = ongoing(log, now: now) {
            return ("Regl · \(now.day). gün", now.left == 0 ? "Bugün bitmesi bekleniyor" : "~\(now.left) gün sonra bitmesi bekleniyor")
        }
        guard let next = nextStarts.first else { return nil }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: next).day ?? 0
        return (days <= 0 ? "Regl bugün bekleniyor" : "Regl ~\(days) gün sonra", nil)
    }

    /// Day of the current cycle (1 = first day of the last period).
    func cycleDay(_ now: Date = .now) -> Int? {
        guard let last = lastStart else { return nil }
        return (TurkeyCalendar.cal.dateComponents([.day], from: last, to: TurkeyCalendar.cal.startOfDay(for: now)).day ?? 0) + 1
    }

    func isPredictedPeriod(_ day: Date) -> Bool {
        let cal = TurkeyCalendar.cal
        let d = cal.startOfDay(for: day)
        return nextStarts.contains { s in
            let diff = cal.dateComponents([.day], from: s, to: d).day ?? 99
            return diff >= 0 && Double(diff) < averagePeriod
        }
    }

    func ovulation(before start: Date) -> Date { TurkeyCalendar.cal.date(byAdding: .day, value: -14, to: start)! }

    /// Estimated chance of conception for a day, widened when cycles are irregular.
    func fertility(_ day: Date) -> Level {
        let cal = TurkeyCalendar.cal
        let d = cal.startOfDay(for: day)
        var best = Level.low
        var cycleStarts = nextStarts
        if let last = lastStart { cycleStarts.insert(cal.date(byAdding: .day, value: Int(averageCycle.rounded()), to: last)!, at: 0) }
        for start in Set(cycleStarts) {
            let ov = ovulation(before: start)
            let diff = cal.dateComponents([.day], from: ov, to: d).day ?? 99   // day relative to ovulation
            // Peak around ovulation, high across the usual fertile window, and a lighter "medium"
            // band either side (wider when cycles vary), so the calendar shows a gradient.
            let extra = cycleCount < 2 ? 2 : Int((spread).rounded())
            let level: Level
            if (-2...0).contains(diff) { level = .peak }
            else if (-5...1).contains(diff) { level = .high }
            else if (-8 - extra...3 + extra).contains(diff) { level = .medium }
            else { level = .low }
            if level.rawValue > best.rawValue { best = level }
        }
        return best
    }
}

/// "Anahtar, cüzdan, telefon?" — asked when leaving a place (Home by default) and/or at set times.
struct ExitCheck: Codable, Equatable {
    static let phone = "Telefon"
    var enabled = false
    var place: Place?
    var radius: Double = 100
    var items: [String] = ["Anahtar", "Cüzdan", ExitCheck.phone]
    var timeOn = false
    var hour = 8
    var minute = 15
    /// Calendar weekdays (1 = Sunday … 7 = Saturday).
    var days: [Int] = [2, 3, 4, 5, 6]
    /// Items ticked today; ticks reset on a new day.
    var checked: [String] = []
    var checkedDay: Date?
    /// The saved "Ev" place was already suggested (so removing it sticks).
    var homeOffered: Bool?

    static func label(_ item: String) -> String {
        item == phone ? "Telefon — bunu okuyorsan tamamdır 😌" : item
    }
    /// The phone is always "checked": you are reading this on it.
    func isChecked(_ item: String, now: Date = .now) -> Bool {
        if item == Self.phone { return true }
        guard let day = checkedDay, TurkeyCalendar.cal.isDate(day, inSameDayAs: now) else { return false }
        return checked.contains(item)
    }
    mutating func toggle(_ item: String, now: Date = .now) {
        if checkedDay.map({ !TurkeyCalendar.cal.isDate($0, inSameDayAs: now) }) ?? true { checked = []; checkedDay = now }
        if checked.contains(item) { checked.removeAll { $0 == item } } else { checked.append(item) }
    }
}

// MARK: - YGWB (You Gotta Work B.tch): workout and study timers

struct Exercise: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var sets = 3
    var reps = ""
    /// Rest after each set, in seconds.
    var rest = 90
}

enum WorkoutText {
    /// Common rest choices: 45 s, 1, 1.5, 2 and 3 minutes.
    static let restChoices = [45, 60, 90, 120, 180]
    /// Study presets as (work, rest) minutes.
    static let studyChoices = [(25, 5), (45, 15), (50, 10), (60, 10), (90, 20)]

    static func restTitle(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) sn" }
        if seconds % 60 == 0 { return "\(seconds / 60) dk" }
        return String(format: "%.1f dk", Double(seconds) / 60).replacingOccurrences(of: ".", with: ",")
    }

    /// Turns a pasted program into exercises: one per line, "4x10" style sets and reps, and a
    /// rest time such as "90 sn", "1.5 dk" or "2 min" (else the default rest).
    static func parse(_ text: String, defaultRest: Int) -> [Exercise] {
        var out: [Exercise] = []
        let lines = text.replacingOccurrences(of: ";", with: "\n").components(separatedBy: .newlines)
        for raw in lines {
            var line = raw.trimmingCharacters(in: .whitespaces)
            line = line.replacingOccurrences(of: #"^(?:[\-•*]|\d+[.)])\s+"#, with: "", options: .regularExpression)
            guard !line.isEmpty, !line.hasSuffix(":") else { continue }
            let lower = line.lowercased(with: Locale(identifier: "tr_TR"))
            let ns = lower as NSString
            var cut: [NSRange] = []
            var sets = 3, reps = "", rest = defaultRest
            if let re = try? NSRegularExpression(pattern: #"(\d+)\s*[x×\*]\s*(\d+(?:-\d+)?(?:\s*(?:sn|saniye|s|sec)\b)?)"#),
               let m = re.firstMatch(in: lower, range: NSRange(location: 0, length: ns.length)) {
                sets = Int(ns.substring(with: m.range(at: 1))) ?? 3
                reps = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                cut.append(m.range)
            }
            if let re = try? NSRegularExpression(pattern: #"(\d+(?:[.,]\d+)?)\s*(sn|saniye|sec|s|dk|dakika|min|dakka)\b"#) {
                let matches = re.matches(in: lower, range: NSRange(location: 0, length: ns.length))
                    .filter { m in !cut.contains { NSIntersectionRange($0, m.range).length > 0 } }
                if let m = matches.last {
                    let value = Double(ns.substring(with: m.range(at: 1)).replacingOccurrences(of: ",", with: ".")) ?? 0
                    let unit = ns.substring(with: m.range(at: 2))
                    rest = Int((unit.hasPrefix("d") || unit == "min" ? value * 60 : value).rounded())
                    cut.append(m.range)
                }
            }
            let name = NSMutableString(string: line)
            for r in cut.sorted(by: { $0.location > $1.location }) { name.replaceCharacters(in: r, with: " ") }
            let cleaned = (name as String)
                .replacingOccurrences(of: #"(?i)\b(dinlenme|dinlen|mola|rest|set|tekrar)\b"#, with: " ", options: .regularExpression)
                .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
                .trimmingCharacters(in: CharacterSet(charactersIn: " -–,:()"))
            guard !cleaned.isEmpty else { continue }
            out.append(Exercise(name: cleaned, sets: max(1, sets), reps: reps, rest: max(10, rest)))
        }
        return out
    }
}

/// A hash that stays the same across launches (Swift's hashValue changes every run), for
/// notification identifiers that must not change unless their content does.
func stableHash(_ text: String) -> String {
    var h: UInt64 = 0xcbf29ce484222325
    for byte in text.utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
    return String(h, radix: 36)
}

// MARK: - Çalışma programı (study plan by days and weeks)

/// A topic for one day or a range of days, with sub-topics to tick off.
struct StudyBlock: Codable, Equatable, Identifiable {
    struct Item: Codable, Equatable, Identifiable {
        var id = UUID()
        var title = ""
        var done = false
    }
    var id = UUID()
    var start: Date
    var end: Date
    var topic = ""
    var items: [Item] = []
    var note = ""
    /// Minutes studied on this topic (from YGWB later on).
    var minutes: Int?
    /// A chosen colour (index into the palette); without one the topic picks its own.
    var color: Int?
    /// Pages for the whole topic, spread over its days; what is left is spread again each day.
    var pages: Int?
    /// Or a fixed number of pages for every day of the topic.
    var dailyPages: Int?
    /// Pages read, per day ("2027-01-05" → 40).
    var pagesRead: [String: Int]?

    static func dayKey(_ date: Date) -> String {
        let c = TurkeyCalendar.cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    var dayCount: Int { (TurkeyCalendar.cal.dateComponents([.day], from: start, to: end).day ?? 0) + 1 }
    var hasPages: Bool { (pages ?? 0) > 0 || (dailyPages ?? 0) > 0 }
    /// The whole goal: the total, or the daily amount on every day.
    var pageGoal: Int? {
        if let pages, pages > 0 { return pages }
        if let dailyPages, dailyPages > 0 { return dailyPages * dayCount }
        return nil
    }
    var readTotal: Int { (pagesRead ?? [:]).values.reduce(0, +) }
    func read(on day: Date) -> Int { pagesRead?[Self.dayKey(day)] ?? 0 }
    mutating func addRead(_ count: Int, on day: Date) {
        let key = Self.dayKey(day)
        let value = max(0, read(on: day) + count)
        var all = pagesRead ?? [:]
        all[key] = value == 0 ? nil : value
        pagesRead = all.isEmpty ? nil : all
    }
    /// Pages to read on a day (today or later): the fixed daily amount, or what is still left of
    /// the total spread evenly over the days left, so a short day makes the next ones a bit longer.
    func target(on day: Date, today: Date = .now) -> Int? {
        let cal = TurkeyCalendar.cal
        let d = cal.startOfDay(for: day)
        guard covers(d) else { return nil }
        if let dailyPages, dailyPages > 0 { return dailyPages }
        guard let pages, pages > 0, d >= cal.startOfDay(for: today) else { return nil }
        let key = Self.dayKey(d)
        let readBefore = (pagesRead ?? [:]).filter { $0.key < key }.values.reduce(0, +)
        let daysLeft = (cal.dateComponents([.day], from: d, to: end).day ?? 0) + 1
        return Int((Double(max(0, pages - readBefore)) / Double(max(1, daysLeft))).rounded(.up))
    }

    /// Same topic, same colour: taken from the topic's name unless one was chosen.
    var colorIndex: Int {
        if let color { return color }
        let key = topic.lowercased(with: Locale(identifier: "tr_TR")).trimmingCharacters(in: .whitespaces)
        var h: UInt64 = 1469598103934665603
        for b in key.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return Int(h % 8)
    }

    var progress: Double { items.isEmpty ? 0 : Double(items.filter(\.done).count) / Double(items.count) }
    var isEmpty: Bool { topic.trimmingCharacters(in: .whitespaces).isEmpty && items.isEmpty && note.isEmpty }
    var isSingleDay: Bool { TurkeyCalendar.cal.isDate(start, inSameDayAs: end) }
    func covers(_ day: Date) -> Bool {
        let d = TurkeyCalendar.cal.startOfDay(for: day)
        return start <= d && d <= end
    }
}

/// The whole study plan: the single source of truth that the calendar and notifications only read.
struct StudyPlan: Codable, Equatable {
    var blocks: [StudyBlock] = []
    var examTitle: String?
    var examDate: Date?

    /// Monday 00.00 of the week that contains the date (Turkish calendar, weeks start on Monday).
    static func weekStart(_ date: Date) -> Date {
        let cal = TurkeyCalendar.cal
        return cal.dateInterval(of: .weekOfYear, for: date)?.start ?? cal.startOfDay(for: date)
    }

    /// Topics on a given day.
    func blocks(on day: Date) -> [StudyBlock] { blocks.filter { $0.covers(day) } }

    /// Topics that touch the week starting on `weekStart`.
    func blocks(inWeek weekStart: Date) -> [StudyBlock] {
        let cal = TurkeyCalendar.cal
        let last = cal.date(byAdding: .day, value: 6, to: weekStart)!
        return blocks.filter { $0.start <= last && $0.end >= weekStart }.sorted { $0.start < $1.start }
    }

    /// Saves a block (dates cut to whole days, end never before start); an emptied block is removed.
    mutating func set(_ block: StudyBlock) {
        let cal = TurkeyCalendar.cal
        var b = block
        b.start = cal.startOfDay(for: block.start)
        b.end = max(b.start, cal.startOfDay(for: block.end))
        blocks.removeAll { $0.id == b.id }
        if !b.isEmpty { blocks.append(b) }
        blocks.sort { $0.start < $1.start }
    }

    func daysToExam(now: Date = .now) -> Int? {
        guard let examDate else { return nil }
        let cal = TurkeyCalendar.cal
        return cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: examDate)).day
    }
}

/// Reads a written (or photographed) schedule: "1-5 ocak farma", "6 – 10 Ocak: Mikrobiyoloji",
/// "12.01-18.01 Patoloji", "15 Ocak Biyokimya", "28 Şubat - 3 Mart Dahiliye". Several on one line work too.
enum StudyText {
    static let months = ["ocak", "şubat", "mart", "nisan", "mayıs", "haziran", "temmuz", "ağustos", "eylül", "ekim", "kasım", "aralık"]
    static let short = ["oca", "şub", "mar", "nis", "may", "haz", "tem", "ağu", "eyl", "eki", "kas", "ara"]

    static func month(_ word: String) -> Int? {
        let w = word.lowercased(with: Locale(identifier: "tr_TR"))
        if let i = months.firstIndex(of: w) { return i + 1 }
        if let i = short.firstIndex(where: { w.hasPrefix($0) }) { return i + 1 }
        return nil
    }

    static func parse(_ text: String, now: Date = .now) -> [StudyBlock] {
        let cal = TurkeyCalendar.cal
        let monthWord = "(" + (months + short).joined(separator: "|") + ")[a-zçğıöşü]*\\.?"
        let patterns = [
            // 28 şubat - 3 mart
            #"(\d{1,2})\s+"# + monthWord + #"\s*[-–—]\s*(\d{1,2})\s+"# + monthWord,
            // 1-5 ocak
            #"(\d{1,2})\s*[-–—]\s*(\d{1,2})\s+"# + monthWord,
            // 12.01-18.01(.2027)
            #"(\d{1,2})[./](\d{1,2})(?:[./](\d{2,4}))?\s*[-–—]\s*(\d{1,2})[./](\d{1,2})(?:[./](\d{2,4}))?"#,
            // 15 ocak
            #"(\d{1,2})\s+"# + monthWord,
            // 15.01(.2027)
            #"(?<![\d.])(\d{1,2})[./](\d{1,2})(?:[./](\d{2,4}))?(?![\d])"#,
        ]
        func year(_ month: Int, _ day: Int, given: String?) -> Int {
            if let given, let y = Int(given) { return y < 100 ? 2000 + y : y }
            var y = cal.component(.year, from: now)
            // A date well in the past (e.g. "ocak" written in December) means next year.
            if let d = cal.date(from: DateComponents(year: y, month: month, day: day)),
               d < cal.date(byAdding: .day, value: -60, to: cal.startOfDay(for: now))! { y += 1 }
            return y
        }
        func date(_ y: Int, _ m: Int, _ d: Int) -> Date? {
            let parts = DateComponents(year: y, month: m, day: d)
            return parts.isValidDate(in: cal) ? cal.date(from: parts) : nil
        }

        var out: [StudyBlock] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let lower = line.lowercased(with: Locale(identifier: "tr_TR"))
            let ns = lower as NSString
            // Find date matches left to right, most specific pattern first, without overlaps.
            var found: [(range: NSRange, start: Date, end: Date)] = []
            for (k, pattern) in patterns.enumerated() {
                guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
                for m in re.matches(in: lower, range: NSRange(location: 0, length: ns.length)) {
                    if found.contains(where: { NSIntersectionRange($0.range, m.range).length > 0 }) { continue }
                    func g(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
                    var s: Date?, e: Date?
                    switch k {
                    case 0:
                        if let d1 = Int(g(1) ?? ""), let m1 = month(g(2) ?? ""), let d2 = Int(g(3) ?? ""), let m2 = month(g(4) ?? "") {
                            let y1 = year(m1, d1, given: nil)
                            s = date(y1, m1, d1); e = date(m2 < m1 ? y1 + 1 : y1, m2, d2)
                        }
                    case 1:
                        if let d1 = Int(g(1) ?? ""), let d2 = Int(g(2) ?? ""), let mo = month(g(3) ?? "") {
                            let y = year(mo, d1, given: nil)
                            s = date(y, mo, d1); e = date(y, mo, d2)
                        }
                    case 2:
                        if let d1 = Int(g(1) ?? ""), let m1 = Int(g(2) ?? ""), let d2 = Int(g(4) ?? ""), let m2 = Int(g(5) ?? "") {
                            let y1 = year(m1, d1, given: g(3) ?? g(6))
                            s = date(y1, m1, d1); e = date(m2 < m1 ? y1 + 1 : (Int(g(6) ?? "") ?? y1), m2, d2)
                        }
                    case 3:
                        if let d = Int(g(1) ?? ""), let mo = month(g(2) ?? "") { let y = year(mo, d, given: nil); s = date(y, mo, d); e = s }
                    default:
                        if let d = Int(g(1) ?? ""), let mo = Int(g(2) ?? ""), (1...12).contains(mo) { let y = year(mo, d, given: g(3)); s = date(y, mo, d); e = s }
                    }
                    if let s, let e, e >= s, cal.dateComponents([.day], from: s, to: e).day ?? 0 <= 92 {
                        found.append((m.range, s, e))
                    }
                }
            }
            found.sort { $0.range.location < $1.range.location }
            // The topic is the text after a date (up to the next date), or before it when nothing follows.
            let trim = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":-–—,;|•*()"))
            for (i, f) in found.enumerated() {
                let after = f.range.location + f.range.length
                let nextStart = i + 1 < found.count ? found[i + 1].range.location : ns.length
                var topic = (line as NSString).substring(with: NSRange(location: after, length: max(0, nextStart - after))).trimmingCharacters(in: trim)
                if topic.isEmpty {
                    let prevEnd = i > 0 ? found[i - 1].range.location + found[i - 1].range.length : 0
                    topic = (line as NSString).substring(with: NSRange(location: prevEnd, length: max(0, f.range.location - prevEnd))).trimmingCharacters(in: trim)
                }
                // "farma 250 sayfa" / "farma 250 s": the pages go to the topic's total, not its name.
                var pageCount: Int?
                if let re = try? NSRegularExpression(pattern: #"(\d{1,5})\s*(?:sayfa|sf|s\.?)(?=\s|$)"#, options: .caseInsensitive),
                   let m = re.firstMatch(in: topic, range: NSRange(location: 0, length: (topic as NSString).length)) {
                    pageCount = Int((topic as NSString).substring(with: m.range(at: 1)))
                    topic = (topic as NSString).replacingCharacters(in: m.range, with: "").trimmingCharacters(in: trim)
                }
                guard !topic.isEmpty else { continue }
                var block = StudyBlock(start: f.start, end: f.end, topic: topic)
                block.pages = pageCount
                out.append(block)
            }
        }
        return out
    }
}
