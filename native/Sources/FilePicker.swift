import UIKit
import UniformTypeIdentifiers

/// Apple's Files picker, shown straight from UIKit. It hands the app its own copy of the chosen
/// file (downloaded from iCloud first if needed), so there's no permission to keep track of.
final class FilePicker: NSObject, UIDocumentPickerDelegate {
    static let shared = FilePicker()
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

    /// Picks a file where it is, without copying it first. For games, which can be many gigabytes.
    @MainActor
    func pickInPlace(_ types: [UTType], done: @escaping (URL) -> Void) {
        guard let top = FilePicker.topController() else { return }
        self.done = done
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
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
