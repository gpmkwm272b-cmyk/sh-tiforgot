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
        for item in items where !item.done && item.place == nil && (item.end ?? .distantFuture) > now {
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
        case .everyDays: "Birkaç günde bir"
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
            repeat { event = rule.next(after: event, days: repeatDays ?? 2) } while event <= now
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
    var enabled = false
    var forPartner = false
    var faceID = false
    var periods: [Period] = []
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
            let extra = cycleCount < 2 ? 2 : Int((spread).rounded())
            let level: Level
            if (-2...0).contains(diff) { level = .peak }
            else if (-5...1).contains(diff) { level = .high }
            else if (-5 - extra...1 + extra).contains(diff) { level = .medium }
            else { level = .low }
            if level.rawValue > best.rawValue { best = level }
        }
        return best
    }
}
