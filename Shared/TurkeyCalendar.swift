import Foundation

struct AnnualDay: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var kind = "Doğum günü"
    var date = Date()
    var notify = true
}

struct CalendarPreferences: Codable, Equatable {
    var annual: [AnnualDay] = []
    var overrides: [String: Bool] = [:]
}

struct CalendarDay: Identifiable {
    let title: String
    let kind: String
    let date: Date
    let last: Date
    let defaultAlert: Bool
    var annualID: UUID?
    var preferenceKey: String { annualID?.uuidString ?? title }
    var id: String { preferenceKey + String(date.timeIntervalSince1970) }
    func alerts(_ prefs: CalendarPreferences) -> Bool { prefs.overrides[preferenceKey] ?? defaultAlert }
}

enum TurkeyCalendar {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "tr_TR")
        c.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        c.firstWeekday = 2
        return c
    }()
    static func formatted(_ date: Date, includeTime: Bool = true) -> String {
        let formatter = DateFormatter()
        formatter.locale = cal.locale
        formatter.calendar = cal
        formatter.timeZone = cal.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = includeTime ? .short : .none
        return formatter.string(from: date)
    }
    static func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        cal.date(from: DateComponents(year: year, month: month, day: day))!
    }
    static func offset(_ day: Date, _ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: day)! }
    static func nth(_ year: Int, _ month: Int, weekday: Int, number: Int) -> Date {
        let first = date(year, month, 1)
        return offset(first, (weekday - cal.component(.weekday, from: first) + 7) % 7 + 7 * (number - 1))
    }
    static func alertTime(for day: Date) -> Date {
        cal.date(bySettingHour: 9, minute: 0, second: 0, of: offset(day, -1))!
    }

    static func days(_ year: Int, preferences: CalendarPreferences) -> [CalendarDay] {
        var result = year >= 2022 ? publicDays(year) : []
        for item in preferences.annual {
            let parts = cal.dateComponents([.year, .month, .day], from: item.date)
            guard let first = parts.year, year >= first, let month = parts.month, let day = parts.day else { continue }
            let lastDay = cal.range(of: .day, in: .month, for: date(year, month, 1))!.count
            let annualDate = date(year, month, min(day, lastDay))
            result.append(CalendarDay(title: item.name, kind: item.kind, date: annualDate, last: annualDate,
                                      defaultAlert: item.notify, annualID: item.id))
        }
        return result.sorted { ($0.date, $0.title) < ($1.date, $1.title) }
    }

    private static func publicDays(_ year: Int) -> [CalendarDay] {
        var result: [CalendarDay] = []
        func add(_ day: Date, _ title: String, _ kind: String, _ alert: Bool = false, length: Int = 1) {
            result.append(CalendarDay(title: title, kind: kind, date: day, last: offset(day, length - 1), defaultAlert: alert))
        }
        for (month, day, title) in holidays {
            add(date(year, month, day), title, month == 10 && day == 28 ? "Yarım gün · 13.00’ten itibaren" : "Resmî tatil", !(month == 10 && day == 28))
        }
        for (month, day, title, post) in commemorations { add(date(year, month, day), title, "Özel gün", post) }
        add(nth(year, 5, weekday: 1, number: 2), "Anneler Günü", "Özel gün", true)
        add(nth(year, 6, weekday: 1, number: 3), "Babalar Günü", "Özel gün", true)
        add(nth(year, 9, weekday: 7, number: 2), "Dünya İlk Yardım Günü", "Özel gün")
        add(offset(nth(year, 10, weekday: 2, number: 1), 3), "Dünya Disleksi Günü", "Özel gün")
        for (month, day, length, title) in weeks {
            add(date(year, month, day), title, "Belirli hafta", length: length)
        }
        for (month, n, title) in mondayWeeks {
            add(nth(year, month, weekday: 2, number: n), title, "Belirli hafta", length: 7)
        }
        for (month, day, title) in containingWeeks {
            let anchor = date(year, month, day)
            add(offset(anchor, -((cal.component(.weekday, from: anchor) + 5) % 7)), title, "Belirli hafta", length: 7)
        }
        for (month, title) in [(2, "Vergi Haftası"), (3, "Kütüphaneler Haftası")] {
            let end = offset(date(year, month + 1, 1), -1)
            add(offset(end, -((cal.component(.weekday, from: end) + 5) % 7)), title, "Belirli hafta", length: 7)
        }
        add(offset(nth(year, 9, weekday: 2, number: 3), 4), "Öğrenciler Günü", "Özel gün")
        for row in religious[year] ?? [] {
            let eve = row.title.contains("arifesi")
            let feast = row.title.contains("Bayramı ·")
            add(date(year, row.month, row.day), row.title,
                eve ? "Yarım gün · 13.00’ten itibaren" : (feast ? "Resmî tatil" : "Dinî gün"),
                feast ? row.title.hasSuffix("1. gün") : !eve)
        }
        return result
    }

    static let holidays = [(1,1,"Yılbaşı"), (4,23,"Ulusal Egemenlik ve Çocuk Bayramı"),
        (5,1,"Emek ve Dayanışma Günü"), (5,19,"Atatürk’ü Anma, Gençlik ve Spor Bayramı"),
        (7,15,"Demokrasi ve Millî Birlik Günü"), (8,30,"Zafer Bayramı"),
        (10,28,"Cumhuriyet Bayramı başlangıcı"), (10,29,"Cumhuriyet Bayramı")]

    static let commemorations = [(2,14,"Sevgililer Günü",true), (3,8,"Dünya Kadınlar Günü",true),
        (3,12,"İstiklâl Marşı’nın Kabulü ve Mehmet Akif Ersoy’u Anma Günü",true), (3,14,"Tıp Bayramı",true),
        (3,18,"Çanakkale Zaferi ve Şehitleri Anma Günü",true), (3,21,"Nevruz",true),
        (3,22,"Dünya Su Günü",false), (3,27,"Dünya Tiyatrolar Günü",false),
        (4,2,"Dünya Otizm Farkındalık Günü",false), (4,7,"Kişisel Verileri Koruma Günü",false),
        (4,7,"Dünya Sağlık Günü",false), (4,26,"Dünya Fikrî Mülkiyet Günü",false),
        (4,29,"Kût’ül Amâre Zaferi",false), (5,25,"Etik Günü",false), (5,29,"İstanbul’un Fethi",true),
        (9,7,"Uluslararası Temiz Hava Günü",false), (9,19,"Gaziler Günü",true),
        (9,28,"Dünya Okul Sütü Günü",false), (10,4,"Hayvanları Koruma Günü",true),
        (10,13,"Dünya Afet Azaltma Günü",false), (10,24,"Birleşmiş Milletler Günü",false),
        (11,10,"Atatürk’ü Anma Günü",true), (11,12,"Afet Eğitimi Hazırlık Günü",false),
        (11,14,"Dünya Diyabet Günü",false), (11,20,"Dünya Çocuk Hakları Günü",true),
        (11,20,"Dünya Felsefe Günü (MEB)",false), (11,24,"Öğretmenler Günü",true),
        (12,3,"Dünya Engelliler Günü",true), (12,4,"Dünya Madenciler Günü",false),
        (12,5,"Türk Kadınına Seçme ve Seçilme Hakkının Verilişi",true), (12,10,"İnsan Hakları Günü",false)]

    static let weeks = [(3,8,7,"Bilim ve Teknoloji Haftası"), (3,15,7,"Tüketiciyi Koruma Haftası"),
        (3,18,7,"Yaşlılar Haftası"), (3,21,6,"Orman Haftası"), (4,1,7,"Kanser Haftası"),
        (4,7,7,"Dünya Sağlık Haftası"), (4,15,8,"Turizm Haftası"), (5,4,7,"İş Sağlığı ve Güvenliği Haftası"),
        (5,10,7,"Engelliler Haftası"), (5,18,7,"Müzeler Haftası"), (10,8,5,"Ahilik Kültürü Haftası"),
        (10,29,7,"Kızılay Haftası"), (11,2,7,"Lösemili Çocuklar Haftası"), (11,3,7,"Organ Bağışı ve Nakli Haftası"),
        (11,10,7,"Atatürk Haftası"), (11,21,7,"Ağız ve Diş Sağlığı Haftası"), (12,7,11,"Mevlana Haftası"),
        (12,12,7,"Tutum, Yatırım ve Türk Malları Haftası"), (12,20,8,"Mehmet Akif Ersoy’u Anma Haftası")]
    static let mondayWeeks = [(1,2,"Enerji Tasarrufu Haftası"), (3,1,"Girişimcilik Haftası"),
        (5,1,"Bilişim Haftası"), (5,1,"Trafik ve İlkyardım Haftası"), (5,2,"Vakıflar Haftası"),
        (6,1,"Hayat Boyu Öğrenme Haftası"), (6,2,"Çevre ve İklim Değişikliği Haftası"),
        (9,3,"İlköğretim Haftası"), (10,1,"Disleksi Haftası")]
    static let containingWeeks = [(3,1,"Yeşilay Haftası"), (3,21,"Türk Dünyası ve Toplulukları Haftası"),
        (12,10,"İnsan Hakları ve Demokrasi Haftası")]

    struct ReligiousDate { var month: Int; var day: Int; var title: String }
    // Published civil dates. For a night spanning two dates use the evening it begins.
    static let religious: [Int: [ReligiousDate]] = {
        var result: [Int: [ReligiousDate]] = [:]
        for row in religiousRows.split(separator: "\n") {
            let parts = row.split(separator: "|")
            let date = parts[0].split(separator: "-").map { Int($0)! }
            result[date[0], default: []].append(ReligiousDate(month: date[1], day: date[2], title: String(parts[1])))
        }
        return result
    }()
    private static let religiousRows = """
2022-02-02|Üç Ayların Başlangıcı
2022-02-03|Regaip Kandili
2022-02-27|Miraç Kandili
2022-03-17|Berat Kandili
2022-04-02|Ramazan Başlangıcı
2022-04-27|Kadir Gecesi
2022-05-01|Ramazan Bayramı arifesi
2022-05-02|Ramazan Bayramı · 1. gün
2022-05-03|Ramazan Bayramı · 2. gün
2022-05-04|Ramazan Bayramı · 3. gün
2022-07-08|Kurban Bayramı arifesi
2022-07-09|Kurban Bayramı · 1. gün
2022-07-10|Kurban Bayramı · 2. gün
2022-07-11|Kurban Bayramı · 3. gün
2022-07-12|Kurban Bayramı · 4. gün
2022-07-30|Hicri Yılbaşı
2022-08-08|Aşure Günü
2022-10-07|Mevlit Kandili
2023-01-23|Üç Ayların Başlangıcı
2023-01-26|Regaip Kandili
2023-02-17|Miraç Kandili
2023-03-06|Berat Kandili
2023-03-23|Ramazan Başlangıcı
2023-04-17|Kadir Gecesi
2023-04-20|Ramazan Bayramı arifesi
2023-04-21|Ramazan Bayramı · 1. gün
2023-04-22|Ramazan Bayramı · 2. gün
2023-04-23|Ramazan Bayramı · 3. gün
2023-06-27|Kurban Bayramı arifesi
2023-06-28|Kurban Bayramı · 1. gün
2023-06-29|Kurban Bayramı · 2. gün
2023-06-30|Kurban Bayramı · 3. gün
2023-07-01|Kurban Bayramı · 4. gün
2023-07-19|Hicri Yılbaşı
2023-07-28|Aşure Günü
2023-09-26|Mevlit Kandili
2024-01-11|Regaip Kandili
2024-01-12|Üç Ayların Başlangıcı
2024-02-06|Miraç Kandili
2024-02-24|Berat Kandili
2024-03-11|Ramazan Başlangıcı
2024-04-05|Kadir Gecesi
2024-04-09|Ramazan Bayramı arifesi
2024-04-10|Ramazan Bayramı · 1. gün
2024-04-11|Ramazan Bayramı · 2. gün
2024-04-12|Ramazan Bayramı · 3. gün
2024-06-15|Kurban Bayramı arifesi
2024-06-16|Kurban Bayramı · 1. gün
2024-06-17|Kurban Bayramı · 2. gün
2024-06-18|Kurban Bayramı · 3. gün
2024-06-19|Kurban Bayramı · 4. gün
2024-07-07|Hicri Yılbaşı
2024-07-16|Aşure Günü
2024-09-14|Mevlit Kandili
2025-01-01|Üç Ayların Başlangıcı
2025-01-02|Regaip Kandili
2025-01-26|Miraç Kandili
2025-02-13|Berat Kandili
2025-03-01|Ramazan Başlangıcı
2025-03-26|Kadir Gecesi
2025-03-29|Ramazan Bayramı arifesi
2025-03-30|Ramazan Bayramı · 1. gün
2025-03-31|Ramazan Bayramı · 2. gün
2025-04-01|Ramazan Bayramı · 3. gün
2025-06-05|Kurban Bayramı arifesi
2025-06-06|Kurban Bayramı · 1. gün
2025-06-07|Kurban Bayramı · 2. gün
2025-06-08|Kurban Bayramı · 3. gün
2025-06-09|Kurban Bayramı · 4. gün
2025-06-26|Hicri Yılbaşı
2025-07-05|Aşure Günü
2025-09-03|Mevlit Kandili
2025-12-21|Üç Ayların Başlangıcı
2025-12-25|Regaip Kandili
2026-01-15|Miraç Kandili
2026-02-02|Berat Kandili
2026-02-19|Ramazan Başlangıcı
2026-03-16|Kadir Gecesi
2026-03-19|Ramazan Bayramı arifesi
2026-03-20|Ramazan Bayramı · 1. gün
2026-03-21|Ramazan Bayramı · 2. gün
2026-03-22|Ramazan Bayramı · 3. gün
2026-05-26|Kurban Bayramı arifesi
2026-05-27|Kurban Bayramı · 1. gün
2026-05-28|Kurban Bayramı · 2. gün
2026-05-29|Kurban Bayramı · 3. gün
2026-05-30|Kurban Bayramı · 4. gün
2026-06-16|Hicri Yılbaşı
2026-06-25|Aşure Günü
2026-08-24|Mevlit Kandili
2026-12-10|Üç Ayların Başlangıcı
2026-12-10|Regaip Kandili
2027-01-04|Miraç Kandili
2027-01-22|Berat Kandili
2027-02-08|Ramazan Başlangıcı
2027-03-05|Kadir Gecesi
2027-03-08|Ramazan Bayramı arifesi
2027-03-09|Ramazan Bayramı · 1. gün
2027-03-10|Ramazan Bayramı · 2. gün
2027-03-11|Ramazan Bayramı · 3. gün
2027-05-15|Kurban Bayramı arifesi
2027-05-16|Kurban Bayramı · 1. gün
2027-05-17|Kurban Bayramı · 2. gün
2027-05-18|Kurban Bayramı · 3. gün
2027-05-19|Kurban Bayramı · 4. gün
2027-06-06|Hicri Yılbaşı
2027-06-15|Aşure Günü
2027-08-13|Mevlit Kandili
2027-11-29|Üç Ayların Başlangıcı
2027-12-02|Regaip Kandili
2027-12-24|Miraç Kandili
2028-01-11|Berat Kandili
2028-01-28|Ramazan Başlangıcı
2028-02-22|Kadir Gecesi
2028-02-25|Ramazan Bayramı arifesi
2028-02-26|Ramazan Bayramı · 1. gün
2028-02-27|Ramazan Bayramı · 2. gün
2028-02-28|Ramazan Bayramı · 3. gün
2028-05-04|Kurban Bayramı arifesi
2028-05-05|Kurban Bayramı · 1. gün
2028-05-06|Kurban Bayramı · 2. gün
2028-05-07|Kurban Bayramı · 3. gün
2028-05-08|Kurban Bayramı · 4. gün
2028-05-25|Hicri Yılbaşı
2028-06-03|Aşure Günü
2028-08-02|Mevlit Kandili
2028-11-18|Üç Ayların Başlangıcı
2028-11-23|Regaip Kandili
2028-12-13|Miraç Kandili
2028-12-30|Berat Kandili
2029-01-16|Ramazan Başlangıcı
2029-02-10|Kadir Gecesi
2029-02-13|Ramazan Bayramı arifesi
2029-02-14|Ramazan Bayramı · 1. gün
2029-02-15|Ramazan Bayramı · 2. gün
2029-02-16|Ramazan Bayramı · 3. gün
2029-04-23|Kurban Bayramı arifesi
2029-04-24|Kurban Bayramı · 1. gün
2029-04-25|Kurban Bayramı · 2. gün
2029-04-26|Kurban Bayramı · 3. gün
2029-04-27|Kurban Bayramı · 4. gün
2029-05-14|Hicri Yılbaşı
2029-05-23|Aşure Günü
2029-07-23|Mevlit Kandili
2029-11-07|Üç Ayların Başlangıcı
2029-11-08|Regaip Kandili
2029-12-02|Miraç Kandili
2029-12-20|Berat Kandili
2030-01-05|Ramazan Başlangıcı
2030-01-30|Kadir Gecesi
2030-02-03|Ramazan Bayramı arifesi
2030-02-04|Ramazan Bayramı · 1. gün
2030-02-05|Ramazan Bayramı · 2. gün
2030-02-06|Ramazan Bayramı · 3. gün
2030-04-12|Kurban Bayramı arifesi
2030-04-13|Kurban Bayramı · 1. gün
2030-04-14|Kurban Bayramı · 2. gün
2030-04-15|Kurban Bayramı · 3. gün
2030-04-16|Kurban Bayramı · 4. gün
2030-05-03|Hicri Yılbaşı
2030-05-12|Aşure Günü
2030-07-12|Mevlit Kandili
2030-10-28|Üç Ayların Başlangıcı
2030-10-31|Regaip Kandili
2030-11-22|Miraç Kandili
2030-12-09|Berat Kandili
2030-12-26|Ramazan Başlangıcı
2031-01-20|Kadir Gecesi
2031-01-23|Ramazan Bayramı arifesi
2031-01-24|Ramazan Bayramı · 1. gün
2031-01-25|Ramazan Bayramı · 2. gün
2031-01-26|Ramazan Bayramı · 3. gün
2031-04-01|Kurban Bayramı arifesi
2031-04-02|Kurban Bayramı · 1. gün
2031-04-03|Kurban Bayramı · 2. gün
2031-04-04|Kurban Bayramı · 3. gün
2031-04-05|Kurban Bayramı · 4. gün
2031-04-23|Hicri Yılbaşı
2031-05-02|Aşure Günü
2031-07-01|Mevlit Kandili
2031-10-16|Regaip Kandili
2031-10-17|Üç Ayların Başlangıcı
2031-11-11|Miraç Kandili
2031-11-29|Berat Kandili
2031-12-15|Ramazan Başlangıcı
2032-01-09|Kadir Gecesi
2032-01-13|Ramazan Bayramı arifesi
2032-01-14|Ramazan Bayramı · 1. gün
2032-01-15|Ramazan Bayramı · 2. gün
2032-01-16|Ramazan Bayramı · 3. gün
2032-03-21|Kurban Bayramı arifesi
2032-03-22|Kurban Bayramı · 1. gün
2032-03-23|Kurban Bayramı · 2. gün
2032-03-24|Kurban Bayramı · 3. gün
2032-03-25|Kurban Bayramı · 4. gün
2032-04-11|Hicri Yılbaşı
2032-04-20|Aşure Günü
2032-06-19|Mevlit Kandili
2032-10-06|Üç Ayların Başlangıcı
2032-10-07|Regaip Kandili
2032-10-31|Miraç Kandili
2032-11-17|Berat Kandili
2032-12-04|Ramazan Başlangıcı
2032-12-29|Kadir Gecesi
"""
}
