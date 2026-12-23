import SwiftUI
import PhotosUI
import ImageIO
import UniformTypeIdentifiers
import UserNotifications
import WidgetKit
import Vision

struct MeetingForm: View {
    @State private var item: Reminder
    @State private var urlText: String
    @State private var until: Date
    @State private var finite: Bool
    @State private var confirmed: Bool
    @State private var selection: PhotosPickerItem?
    @State private var imageData: Data?
    @State private var loading = false
    @State private var saving = false
    @State private var deleting = false
    /// True when this meeting is already saved (opened from a list), so it can be deleted.
    private var exists: Bool { (try? Archive.read())?.contains { $0.id == item.id } ?? false }
    @State private var error: String?
    @State private var savedNotice: String?
    @State private var readNote: String?
    let invitation: Invitation?
    @State private var meetingTime: Date
    @State private var visibleLead: Int
    @State private var alertLead: Int
    @State private var linkConfirmed: Bool
    let finish: () -> Void
    let cancel: () -> Void

    init(item: Reminder, confirmed: Bool, invitation: Invitation? = nil, photo: Data? = nil, finish: @escaping () -> Void, cancel: @escaping () -> Void) {
        var item = item
        if photo != nil { item.photoID = UUID() }
        _imageData = State(initialValue: photo)
        _item = State(initialValue: item)
        _urlText = State(initialValue: item.link?.absoluteString ?? "")
        _finite = State(initialValue: item.end != nil)
        _until = State(initialValue: item.end ?? item.eventTime.addingTimeInterval(3600))
        _confirmed = State(initialValue: confirmed)
        self.invitation = invitation
        _meetingTime = State(initialValue: item.eventTime)
        let lead = max(0, Int(item.eventTime.timeIntervalSince(item.start) / 60))
        // -1 means "from the morning of the meeting day".
        _visibleLead = State(initialValue: item.start == TurkeyCalendar.cal.startOfDay(for: item.eventTime) ? -1 : lead)
        _alertLead = State(initialValue: max(0, Int(item.eventTime.timeIntervalSince(item.alertAt ?? item.start) / 60)))
        _linkConfirmed = State(initialValue: (invitation?.links.count ?? 0) < 2 || item.link != nil)
        self.finish = finish
        self.cancel = cancel
    }

    static func draft(_ text: String) -> (Reminder, Invitation) {
        let invitation = Invitation(text)
        var item = Reminder()
        item.meeting = true
        let event = invitation.dates.first ?? invitation.day ?? .now
        item.meetingAt = event
        item.start = TurkeyCalendar.cal.startOfDay(for: event)
        item.alertAt = event.addingTimeInterval(-1800)
        if let link = meetingLink(invitation.links) { item.link = link }
        return (item, invitation)
    }

    /// Prefers a known video-call address; otherwise only an unambiguous single link.
    static func meetingLink(_ links: [URL]) -> URL? {
        let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com",
                     "whereby.com", "meet.jit.si", "gotomeeting.com", "skype.com", "facetime.apple.com", "discord.gg"]
        return links.first { link in hosts.contains { (link.host ?? "").lowercased().hasSuffix($0) } }
            ?? (links.count == 1 ? links[0] : nil)
    }

    /// Shrinks a picked image to a stored JPEG.
    static func jpeg(from raw: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(raw as CFData, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1024
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: thumb).jpegData(compressionQuality: 0.8)
    }

    /// Reads the text in a screenshot on the device (no network).
    static func readText(from raw: Data) async -> String {
        // Off the main thread, so the screen does not freeze. The results are read after perform():
        // a completion handler is also called when perform() throws, which resumed twice and crashed.
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(raw as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2400
                  ] as CFDictionary) else { return "" }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["tr-TR", "en-US"]
            request.usesLanguageCorrection = false
            do { try VNImageRequestHandler(cgImage: image).perform([request]) } catch { return "" }
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }.value
    }

    var url: URL? {
        guard let value = URL(string: urlText.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["https", "http"].contains(value.scheme?.lowercased() ?? ""), value.host != nil else { return nil }
        return value
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Toplantı") {
                    TextField("Toplantının adı", text: $item.title)
                    if let invitation, invitation.dates.count > 1 {
                        Text("Davette birden fazla saat var. Toplantı saatini seç.")
                        ForEach(invitation.dates, id: \.self) { date in
                            Button(TurkeyCalendar.formatted(date)) {
                                meetingTime = date; confirmed = true
                            }
                        }
                    }
                    if let invitation, invitation.dates.isEmpty, invitation.dayChoices.count > 1 {
                        ForEach(invitation.dayChoices, id: \.self) { day in
                            Button(TurkeyCalendar.formatted(day, includeTime: false)) {
                                let calendar = TurkeyCalendar.cal
                                meetingTime = calendar.date(bySettingHour: calendar.component(.hour, from: meetingTime),
                                                            minute: calendar.component(.minute, from: meetingTime),
                                                            second: 0, of: day) ?? day
                                confirmed = false
                            }
                        }
                    }
                    DatePicker("Toplantı tarihi", selection: $meetingTime, displayedComponents: .date)
                    DatePicker("Toplantı saati", selection: $meetingTime, displayedComponents: .hourAndMinute)
                        .onChange(of: TurkeyCalendar.cal.dateComponents([.hour, .minute], from: meetingTime)) { _, _ in confirmed = true }
                        .onChange(of: meetingTime) { _, value in
                            if until <= value { until = value.addingTimeInterval(3600) }
                        }
                    if !confirmed {
                        Text("Toplantının tarihini ve saatini seç veya gösterilen zamanı onayla.")
                        Button("\(TurkeyCalendar.formatted(meetingTime)) zamanını kullan") { confirmed = true }
                    }
                    if let invitation, invitation.links.count > 1 {
                        Text("Hangi bağlantı toplantıyı açıyor?")
                        ForEach(invitation.links, id: \.self) { candidate in
                            Button(candidate.absoluteString) {
                                urlText = candidate.absoluteString; linkConfirmed = true
                            }
                        }
                        Button("Bağlantısız kaydet") { urlText = ""; linkConfirmed = true }
                    }
                    TextField("Toplantı bağlantısı", text: $urlText).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onChange(of: urlText) { _, _ in linkConfirmed = true }
                    if !urlText.isEmpty && url == nil { Text("Geçerli bir toplantı bağlantısı gir.").font(.caption) }
                }
                Section("Toplantı fotoğrafı") {
                    if let displayImage {
                        Image(uiImage: displayImage).resizable().scaledToFit().frame(maxHeight: 200)
                    }
                    PhotosPicker(selection: $selection, matching: .images) {
                        Label(item.photoID == nil ? "Fotoğraf seç" : "Fotoğrafı değiştir", systemImage: "photo")
                    }
                    if loading { ProgressView("Fotoğraf okunuyor…") }
                    if let readNote { Label(readNote, systemImage: "text.viewfinder").font(.footnote) }
                    else if item.photoID == nil {
                        Text("Toplantı davetinin ekran görüntüsünü seçersen bağlantıyı ve saati otomatik okurum.").font(.footnote).foregroundStyle(.secondary)
                    }
                    if item.photoID != nil {
                        Button("Fotoğrafı kaldır", role: .destructive) {
                            selection = nil; imageData = nil; item.photoID = nil
                        }
                    }
                }
                Section("Hatırlatma") {
                    leadPicker("Listede göster", selection: $visibleLead, morning: true)
                    leadPicker("İlk uyarı", selection: $alertLead)
                    if needsStartAlert {
                        Text("Ön uyarı zamanı geçti. İlk uyarı toplantı saatinde gelecek.").font(.footnote)
                    }
                    Toggle("Önemli: yapılana kadar tekrar hatırlat", isOn: $item.important)
                    if item.important {
                        Picker("Ne sıklıkla", selection: $item.minutes) {
                            ForEach([5, 15, 30, 60, 120, 1440], id: \.self) { Text(Reminder.everyText($0)).tag($0) }
                        }
                    }
                    Toggle("Bitiş zamanı belirle", isOn: $finite)
                    if finite {
                        DatePicker("Bitiş", selection: $until)
                        if until <= max(meetingTime, .now) { Text("Bitişi başlangıçtan sonra, gelecekte bir zamana ayarla.").font(.caption) }
                    }
                    Text("Yapıldı dedikten sonra 15 saniye içinde geri alabilirsin. Ardından toplantı fotoğrafı temizlenir.").font(.footnote)
                }
                if let error { Text(error).foregroundStyle(.red) }
                if exists {
                    Section {
                        Button("Toplantıyı sil", role: .destructive) { deleting = true }
                    }
                }
            }
            .confirmationDialog("Bu toplantı silinsin mi?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Sil", role: .destructive) {
                    do {
                        try Archive.change { all in all.removeAll { $0.id == item.id }; return nil }
                        WidgetCenter.shared.reloadAllTimelines()
                        finish()
                    } catch { self.error = "Silinemedi. " + error.localizedDescription }
                }
            }
            .navigationTitle(exists ? "Toplantı" : "Toplantı ekle").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç", action: cancel).disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") { Task { await save() } }
                        .disabled(saving || loading || !confirmed || !linkConfirmed || item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (!urlText.isEmpty && url == nil) || (finite && until <= max(meetingTime, .now)))
                }
            }
            .task(id: selection) {
                guard let selection else { loading = false; return }
                loading = true
                do {
                    guard let raw = try await selection.loadTransferable(type: Data.self),
                          let jpeg = Self.jpeg(from: raw) else { throw CocoaError(.fileReadCorruptFile) }
                    let found = Invitation(await Self.readText(from: raw))
                    try Task.checkCancellation()
                    imageData = jpeg; item.photoID = UUID(); error = nil
                    var notes: [String] = []
                    if urlText.isEmpty, let link = Self.meetingLink(found.links) {
                        urlText = link.absoluteString; linkConfirmed = true; notes.append("bağlantı")
                    }
                    if let date = found.dates.first ?? found.day, invitation?.dates.isEmpty ?? true {
                        meetingTime = date; confirmed = found.dates.count == 1; notes.append("saat")
                    }
                    readNote = notes.isEmpty ? "Fotoğrafta bağlantı ya da saat bulunamadı." : "Fotoğraftan " + notes.joined(separator: " ve ") + " okundu, kontrol et."
                } catch { if !Task.isCancelled { self.error = "Fotoğraf yüklenemedi. Yeniden seçebilirsin." } }
                if !Task.isCancelled { loading = false }
            }
            .alert("Toplantı kaydedildi", isPresented: Binding(get: { savedNotice != nil }, set: { if !$0 { savedNotice = nil } })) {
                Button("Tamam", action: finish)
            } message: { Text(savedNotice ?? "") }
        }
    }

    func leadPicker(_ label: String, selection: Binding<Int>, morning: Bool = false) -> some View {
        let base = morning ? [-1, 0, 30, 60, 120, 1440] : [0, 5, 10, 15, 30, 60, 120, 1440]
        return Picker(label, selection: selection) {
            ForEach(Array(Set(base + [selection.wrappedValue])).sorted(), id: \.self) { minutes in
                Text(Self.leadTitle(minutes)).tag(minutes)
            }
        }
    }

    static func leadTitle(_ minutes: Int) -> String {
        switch minutes {
        case ..<0: return "O günün sabahından"
        case 0: return "Toplantı saatinde"
        case 1440: return "1 gün önce"
        case let m where m % 60 == 0: return "\(m / 60) saat önce"
        case let m where m > 60: return "\(m / 60) sa \(m % 60) dk önce"
        default: return "\(minutes) dk önce"
        }
    }

    var needsStartAlert: Bool {
        let requested = meetingTime.addingTimeInterval(Double(-alertLead * 60))
        let changed = invitation != nil || meetingTime != item.eventTime || requested != (item.alertAt ?? item.start)
        return changed && requested <= .now && meetingTime > .now
    }

    var displayImage: UIImage? {
        if let imageData { return UIImage(data: imageData) }
        guard let id = item.photoID, let path = try? Archive.photoURL(id) else { return nil }
        return UIImage(contentsOfFile: path.path)
    }

    @MainActor func save() async {
        guard !saving else { return }
        saving = true
        item.title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        item.end = finite ? until : nil
        let firstAlert = needsStartAlert ? meetingTime : meetingTime.addingTimeInterval(Double(-alertLead * 60))
        item.meetingAt = meetingTime
        item.start = visibleLead < 0 ? TurkeyCalendar.cal.startOfDay(for: meetingTime) : meetingTime.addingTimeInterval(Double(-visibleLead * 60))
        item.alertAt = firstAlert
        item.link = url
        do {
            _ = try Archive.save(item, photo: imageData)
            WidgetCenter.shared.reloadAllTimelines()
        } catch { self.error = "Toplantı kaydedilemedi. " + error.localizedDescription; saving = false; return }
        #if SHARE_EXTENSION
        do {
            if let note = try await AlertPlan.synchronize() { savedNotice = note; return }
        } catch { savedNotice = "Bildirimleri yenilemek için Shoot, I Forgot’u aç."; return }
        #endif
        finish()
    }
}
