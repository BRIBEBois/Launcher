import UIKit
import UniformTypeIdentifiers

/// A yes-or-no question on top of whatever's showing.
enum Ask {
    @MainActor
    static func yes(_ title: String, _ message: String, yes: String) async -> Bool {
        guard let top = FilePicker.topController() else { return false }
        return await withCheckedContinuation { done in
            let question = UIAlertController(title: title, message: message, preferredStyle: .alert)
            question.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in done.resume(returning: false) })
            question.addAction(UIAlertAction(title: yes, style: .default) { _ in done.resume(returning: true) })
            top.present(question, animated: true)
        }
    }
}

/// Apple's Files picker, shown straight from UIKit. It hands the app its own copy of the chosen
/// file (downloaded from iCloud first if needed), so there's no permission to keep track of.
final class FilePicker: NSObject, UIDocumentPickerDelegate {
    static let shared = FilePicker()
    /// Whether a file can be opened where it is. Some signatures only let the app have a copy.
    static var inPlace = true
    private var done: ((URL) -> Void)?

    @MainActor
    func pick(_ types: [UTType], done: @escaping (URL) -> Void) {
        guard let top = FilePicker.topController() else { return }
        self.done = done
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        top.present(picker, animated: true)
    }

    /// Picks a file where it is, without copying it first if that can be helped. For games, which can be many gigabytes.
    @MainActor
    func pickInPlace(_ types: [UTType], done: @escaping (URL) -> Void) {
        guard let top = FilePicker.topController() else { return }
        self.done = done
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: !FilePicker.inPlace)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        top.present(picker, animated: true)
    }

    /// Picks a folder where it is, like a game's folder under On My iPhone.
    @MainActor
    func pickFolder(done: @escaping (URL) -> Void) {
        guard let top = FilePicker.topController() else { return }
        self.done = done
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        top.present(picker, animated: true)
    }

    /// The share sheet for a file. `done` hears whether it went anywhere, like Save to Files.
    @MainActor
    func share(_ url: URL, done: @escaping (Bool) -> Void) {
        guard let top = FilePicker.topController() else { return }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, finished, _, _ in done(finished) }
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        top.present(sheet, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let finish = done
        done = nil
        if let url = urls.first { finish?(url) }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        done = nil
    }

    /// The screen that's showing right now, so the picker can go on top of it (even over Settings).
    @MainActor
    static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}
