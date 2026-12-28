import AppIntents
import Foundation
import Security
import UserNotifications

// Shared by the app and its small extension. iPhone runs the filter in the app when the app is still around, and
// in the extension when it isn't (big games often push the launcher out of memory).

/// The switch you add to a Focus in the Settings app. iPhone calls it when that Focus turns on, which is when one of
/// its games opens, and again when it turns off, which is when you leave the game or lock the phone.
struct PlayingFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Track playtime"
    static let description: IntentDescription? = IntentDescription("Times your games while this Focus is on.")

    @Parameter(title: "Track playtime", default: false)
    var tracking: Bool

    init() {}

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "Track playtime", subtitle: tracking ? "On" : "Off")
    }

    func perform() async throws -> some IntentResult {
        await FocusMailbox.send(on: tracking)
        return .result()
    }
}

/// Passes the signals to the launcher. The app and the extension don't always share a folder (it depends on how
/// they were signed), so there are a few ways to leave a message, and the launcher checks them all.
enum FocusMailbox {
    /// What the app does when a signal comes while it's around.
    @MainActor static var handler: (@MainActor () async -> Void)? = nil
    /// Whether the launcher itself is in front. Only the app can tell.
    @MainActor static var isFront: @MainActor () -> Bool = { false }

    static let popPrefix = "pop-"          // achievements waiting to pop up while you play
    static let marker = "marker"           // shows whether the extension can see the app's notifications
    private static let letterPrefix = "signal-"
    private static let service = "io.github.bribebois.launcher2.focus"
    private static let hello = "hello"

    static var inExtension: Bool { Bundle.main.bundleURL.pathExtension == "appex" }

    /// The app's own folder for signals.
    private static let own: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Launcher2/signals", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()

    /// A folder both can reach, when they were signed with an app group.
    private static let shared: URL? = {
        for group in Signing.appGroups {
            guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { continue }
            let folder = base.appendingPathComponent("Launcher2Signals", isDirectory: true)
            if (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil { return folder }
        }
        return nil
    }()

    // MARK: Sending

    static func send(on: Bool) async {
        var signal = FocusSignal(at: Date().timeIntervalSince1970, awake: ProcessInfo.processInfo.systemUptime, on: on)
        if inExtension {
            signal.by = "extension"
            if !on { signal.tidied = await cancelPops() }
            await post(signal)
        } else {
            signal.front = await MainActor.run { isFront() }
            if !on { signal.tidied = await cancelPops() }
            _ = write(signal, to: own)
            await handler?()
        }
    }

    /// From the extension: uses a way the app is known to see, or every way when that isn't known.
    private static func post(_ signal: FocusSignal) async {
        if let shared, FileManager.default.fileExists(atPath: shared.appendingPathComponent(hello).path),
           write(signal, to: shared) { return }
        guard let data = try? JSONEncoder().encode(signal) else { return }
        if keychain().contains(where: { $0.account == hello }), keep(data, as: signal.id) { return }
        if let shared { _ = write(signal, to: shared) }
        _ = keep(data, as: signal.id)
        // A notification set for years from now, which the launcher reads and removes when it opens
        let letter = UNMutableNotificationContent()
        letter.title = "Launcher 2"
        letter.body = "Open the launcher to add up your playtime."
        letter.userInfo = ["signal": String(decoding: data, as: UTF8.self)]
        let request = UNNotificationRequest(identifier: letterPrefix + signal.id, content: letter,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 315_360_000, repeats: false))
        try? await UNUserNotificationCenter.current().add(request)
    }

    private static func write(_ signal: FocusSignal, to folder: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(signal) else { return false }
        return (try? data.write(to: folder.appendingPathComponent(signal.id + ".json"), options: .atomic)) != nil
    }

    /// Takes back pop-ups that were set to appear while playing. True when the app's notifications can be seen from here.
    @discardableResult
    static func cancelPops() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let waiting = await center.pendingNotificationRequests().map(\.identifier)
        let pops = waiting.filter { $0.hasPrefix(popPrefix) }
        if !pops.isEmpty { center.removePendingNotificationRequests(withIdentifiers: pops) }
        return waiting.contains(marker) || !pops.isEmpty
    }

    // MARK: Receiving (in the app)

    /// Leaves a note in each shared place, so the extension knows which ones the app can see.
    static func sayHello() {
        if let shared { try? Data("hi".utf8).write(to: shared.appendingPathComponent(hello), options: .atomic) }
        _ = keep(Data("hi".utf8), as: hello)
    }

    /// Every signal left since last time. They're removed as they're read.
    static func collect() async -> [FocusSignal] {
        var found: [FocusSignal] = []
        let decoder = JSONDecoder()
        for folder in [own, shared].compactMap({ $0 }) {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".json") {
                let file = folder.appendingPathComponent(name)
                if let data = try? Data(contentsOf: file), let signal = try? decoder.decode(FocusSignal.self, from: data) { found.append(signal) }
                try? FileManager.default.removeItem(at: file)
            }
        }
        for item in keychain() where item.account != hello {
            if let signal = try? decoder.decode(FocusSignal.self, from: item.data) { found.append(signal) }
            forget(item.account)
        }
        let center = UNUserNotificationCenter.current()
        let letters = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix(letterPrefix) }
        for letter in letters {
            if let text = letter.content.userInfo["signal"] as? String,
               let signal = try? decoder.decode(FocusSignal.self, from: Data(text.utf8)) { found.append(signal) }
        }
        if !letters.isEmpty { center.removePendingNotificationRequests(withIdentifiers: letters.map(\.identifier)) }
        var seen = Set<String>()
        return found.filter { seen.insert($0.id).inserted }.sorted { $0.at < $1.at }
    }

    /// How the app and its extension can reach each other, for the details on the Focus page.
    static var link: String {
        if shared != nil { return "App group" }
        return Signing.sharesKeychain ? "Keychain" : "Notifications"
    }

    // MARK: Keychain

    private static func keep(_ data: Data, as account: String) -> Bool {
        forget(account)
        let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
                                     kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, kSecValueData: data]
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    private static func forget(_ account: String) {
        let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        SecItemDelete(item as CFDictionary)
    }

    private static func keychain() -> [(account: String, data: Data)] {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                      kSecMatchLimit: kSecMatchLimitAll, kSecReturnAttributes: true, kSecReturnData: true]
        var result: CFTypeRef? = nil
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let list = result as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let account = item[kSecAttrAccount as String] as? String,
                  let data = item[kSecValueData as String] as? Data else { return nil }
            return (account, data)
        }
    }
}

/// What this app was allowed to do when it was signed, read from the app itself.
enum Signing {
    /// The permissions in the signature and the profile that came with it.
    static let entitlements: [[String: Any]] = {
        var found: [[String: Any]] = []
        // The signature at the end of the app's own program file holds the exact ones
        if let file = Bundle.main.executableURL, let data = try? Data(contentsOf: file, options: .mappedIfSafe),
           let mark = data.range(of: Data([0xFA, 0xDE, 0x71, 0x71]), options: .backwards), data.count > mark.upperBound + 4 {
            let size = data[mark.upperBound..<mark.upperBound + 4].reduce(0) { $0 << 8 | Int($1) }
            let end = mark.lowerBound + size
            if size > 8, end <= data.count,
               let plist = try? PropertyListSerialization.propertyList(from: data.subdata(in: mark.lowerBound + 8..<end), options: [], format: nil),
               let dict = plist as? [String: Any] {
                found.append(dict)
            }
        }
        let bundle = Bundle.main.bundleURL
        for place in [bundle, bundle.deletingLastPathComponent().deletingLastPathComponent()] {
            guard let data = try? Data(contentsOf: place.appendingPathComponent("embedded.mobileprovision")),
                  let from = data.range(of: Data("<?xml".utf8)), let to = data.range(of: Data("</plist>".utf8)),
                  from.lowerBound < to.upperBound,
                  let plist = try? PropertyListSerialization.propertyList(from: data.subdata(in: from.lowerBound..<to.upperBound), options: [], format: nil),
                  let dict = (plist as? [String: Any])?["Entitlements"] as? [String: Any] else { continue }
            found.append(dict)
        }
        return found
    }()

    static let appGroups: [String] = {
        var seen = Set<String>()
        return entitlements.flatMap { $0["com.apple.security.application-groups"] as? [String] ?? [] }.filter { seen.insert($0).inserted }
    }()

    /// Whether the signature has a keychain group that isn't just this app's own.
    static let sharesKeychain: Bool = {
        let groups = entitlements.first?["keychain-access-groups"] as? [String] ?? []
        let id = Bundle.main.bundleIdentifier ?? "?"
        return groups.contains { !$0.hasSuffix(id) && $0 != "com.apple.token" }
    }()
}
