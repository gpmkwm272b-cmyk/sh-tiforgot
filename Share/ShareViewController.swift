import SwiftUI
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.center = view.center
        spinner.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
        view.addSubview(spinner)
        spinner.startAnimating()
        Task {
            var parts: [String] = []
            var photo: Data?
            for input in extensionContext?.inputItems as? [NSExtensionItem] ?? [] {
                if let text = input.attributedContentText?.string { parts.append(text) }
                for provider in input.attachments ?? [] {
                    if photo == nil, provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                        let value = try? await provider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil)
                        let raw = (value as? Data) ?? (value as? URL).flatMap { try? Data(contentsOf: $0) }
                            ?? (value as? UIImage)?.jpegData(compressionQuality: 0.9)
                        if let raw {
                            photo = MeetingForm.jpeg(from: raw)
                            parts.append(await MeetingForm.readText(from: raw))
                        }
                    }
                    for type in [UTType.plainText, .url] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                        let value = try? await provider.loadItem(forTypeIdentifier: type.identifier, options: nil)
                        if let text = value as? String { parts.append(text) }
                        else if let url = value as? URL { parts.append(url.absoluteString) }
                        else if let data = value as? Data, let text = String(data: data, encoding: .utf8) { parts.append(text) }
                    }
                }
            }
            let unique = parts.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            let (item, invitation) = MeetingForm.draft(unique.joined(separator: "\n"))
            let form = MeetingForm(item: item, confirmed: invitation.dates.count == 1, invitation: invitation, photo: photo, finish: { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: nil)
            }, cancel: { [weak self] in
                self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
            }).environment(\.locale, Locale(identifier: "tr_TR"))
                .environment(\.calendar, TurkeyCalendar.cal)
                .environment(\.timeZone, TurkeyCalendar.cal.timeZone)
            let host = UIHostingController(rootView: form)
            addChild(host)
            host.view.frame = view.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(host.view)
            host.didMove(toParent: self)
            spinner.removeFromSuperview()
        }
    }
}
