import SwiftUI
import PhotosUI
import ImageIO
import UniformTypeIdentifiers
import UserNotifications
import WidgetKit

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
    @State private var error: String?
    @State private var savedNotice: String?
    let invitation: Invitation?
    @State private var meetingTime: Date
    @State private var visibleLead: Int
    @State private var alertLead: Int
    @State private var linkConfirmed: Bool
    let finish: () -> Void
    let cancel: () -> Void

    init(item: Reminder, confirmed: Bool, invitation: Invitation? = nil, finish: @escaping () -> Void, cancel: @escaping () -> Void) {
        _item = State(initialValue: item)
        _urlText = State(initialValue: item.link?.absoluteString ?? "")
        _finite = State(initialValue: item.end != nil)
        _until = State(initialValue: item.end ?? item.eventTime.addingTimeInterval(3600))
        _confirmed = State(initialValue: confirmed)
        self.invitation = invitation
        _meetingTime = State(initialValue: item.eventTime)
        _visibleLead = State(initialValue: max(0, Int(item.eventTime.timeIntervalSince(item.start) / 60)))
        _alertLead = State(initialValue: max(0, Int(item.eventTime.timeIntervalSince(item.alertAt ?? item.start) / 60)))
        _linkConfirmed = State(initialValue: (invitation?.links.count ?? 0) < 2)
        self.finish = finish
        self.cancel = cancel
    }

    static func draft(_ text: String) -> (Reminder, Invitation) {
        let invitation = Invitation(text)
        var item = Reminder()
        item.meeting = true
        let event = invitation.dates.first ?? invitation.day ?? .now
        item.meetingAt = event
        item.start = event.addingTimeInterval(-1800)
        item.alertAt = event.addingTimeInterval(-600)
        if invitation.links.count == 1 { item.link = invitation.links[0] }
        return (item, invitation)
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
                    Picker("Liste", selection: $item.horizon) {
                        ForEach(Horizon.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                Section("Toplantı fotoğrafı") {
                    if let displayImage {
                        Image(uiImage: displayImage).resizable().scaledToFit().frame(maxHeight: 200)
                    }
                    PhotosPicker(selection: $selection, matching: .images) {
                        Label(item.photoID == nil ? "Fotoğraf seç" : "Fotoğrafı değiştir", systemImage: "photo")
                    }
                    if loading { ProgressView() }
                    if item.photoID != nil {
                        Button("Fotoğrafı kaldır", role: .destructive) {
                            selection = nil; imageData = nil; item.photoID = nil
                        }
                    }
                }
                Section("Hatırlatma") {
                    leadPicker("Listede göster", selection: $visibleLead)
                    leadPicker("İlk uyarı", selection: $alertLead)
                    if needsStartAlert {
                        Text("Ön uyarı zamanı geçti. İlk uyarı toplantı saatinde gelecek.").font(.footnote)
                    }
                    Toggle("Önemli görev", isOn: $item.important)
                    if item.important {
                        Picker("Tekrar aralığı", selection: $item.minutes) {
                            ForEach([5, 15, 30, 60, 120, 1440], id: \.self) { Text("\($0) dakika").tag($0) }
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
            }
            .navigationTitle("Toplantı ekle").navigationBarTitleDisplayMode(.inline)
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
                          let source = CGImageSourceCreateWithData(raw as CFData, nil),
                          let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: 1024
                          ] as CFDictionary),
                          let jpeg = UIImage(cgImage: thumb).jpegData(compressionQuality: 0.8) else { throw CocoaError(.fileReadCorruptFile) }
                    try Task.checkCancellation()
                    imageData = jpeg; item.photoID = UUID(); error = nil
                } catch { if !Task.isCancelled { self.error = "Fotoğraf yüklenemedi. Yeniden seçebilirsin." } }
                if !Task.isCancelled { loading = false }
            }
            .alert("Toplantı kaydedildi", isPresented: Binding(get: { savedNotice != nil }, set: { if !$0 { savedNotice = nil } })) {
                Button("Tamam", action: finish)
            } message: { Text(savedNotice ?? "") }
        }
    }

    func leadPicker(_ label: String, selection: Binding<Int>) -> some View {
        Picker(label, selection: selection) {
            ForEach(Array(Set([0, 5, 10, 15, 30, 60, 1440, selection.wrappedValue])).sorted(), id: \.self) { minutes in
                Text(minutes == 0 ? "Toplantı saatinde" : "\(minutes) dk önce").tag(minutes)
            }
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
        item.start = meetingTime.addingTimeInterval(Double(-visibleLead * 60))
        item.alertAt = firstAlert
        item.link = url
        do {
            _ = try Archive.save(item, photo: imageData)
            WidgetCenter.shared.reloadAllTimelines()
        } catch { self.error = "Toplantı kaydedilemedi. " + error.localizedDescription; saving = false; return }
        #if SHARE_EXTENSION
        do {
            if let note = try await AlertPlan.synchronize() { savedNotice = note; return }
        } catch { savedNotice = "Bildirimleri yenilemek için sh.tiforgot’u aç."; return }
        #endif
        finish()
    }
}
