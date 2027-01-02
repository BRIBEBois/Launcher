import SwiftUI
import UniformTypeIdentifiers

/// The certificate games inside are signed with. It has to be the one Launcher 2 itself was signed with.
struct CertificatePage: View {
    @EnvironmentObject var store: AppStore
    private enum Note: Equatable {
        case good(String), bad(String)
    }

    @State private var added = false
    @State private var expires: Date? = nil
    @State private var picked: Data? = nil
    @State private var pickedName = ""
    @State private var password = ""
    @State private var note: Note? = nil
    @State private var testing = false
    @State private var removing = false

    var body: some View {
        ConsolePage("Certificate") {
            Section {
                LabeledContent("Certificate") {
                    Text(added ? "Added" : "None yet").foregroundStyle(added ? store.look.dim : store.look.warn)
                }
                if let expires { LabeledContent("Works Until", value: expires.formatted(date: .abbreviated, time: .omitted)) }
                Button(added ? "Choose Another .p12 File" : "Choose the .p12 File") {
                    FilePicker.shared.pick([UTType(filenameExtension: "p12") ?? .data, .data]) { read($0) }
                }
            } footer: {
                Text("It has to be the certificate you signed Launcher 2 with. FlareStore keeps its own in Files, under On My iPhone › FlareStore › Certs.")
            }
            if picked != nil {
                Section {
                    LabeledContent("Password") {
                        SecureField("Its password", text: $password)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .foregroundStyle(store.look.ink)
                            .onSubmit { add() }
                    }
                    Button("Add This Certificate") { add() }
                } header: {
                    Text(pickedName)
                } footer: {
                    Text("It's the password FlareStore lists for its certificates. It stays on this iPhone.")
                }
            }
            if let note {
                Section {
                    switch note {
                    case .good(let text): Text(text).foregroundStyle(store.look.good)
                    case .bad(let text): Text(text).foregroundStyle(store.look.warn)
                    }
                }
            }
            if added {
                Section {
                    Button(testing ? "Testing…" : "Test It") { test() }.disabled(testing)
                    Button("Remove it from Launcher 2", role: .destructive) { removing = true }
                }
            }
        }
        .onAppear { refresh() }
        .consoleQuestion("Remove the certificate from Launcher 2?", isPresented: $removing,
                         message: "Games inside can't open without a certificate. They and their saves stay.",
                         answers: [ConsoleAnswer("Remove It", role: .destructive) {
                             try? LCSharedUtils.strataRemoveSigningIdentity()
                             forgetOlder()
                             note = nil
                             refresh()
                         }])
    }

    private func refresh() {
        guard let data = LCUtils.certificateData(), let secret = LCSharedUtils.certificatePassword() else {
            added = false
            expires = nil
            return
        }
        added = true
        expires = (LCUtils.strataCertificateMetadata(data, password: secret) as? [String: Any])?["expires"] as? Date
    }

    /// The picker hands over a copy, so there's nothing to ask permission for, and the copy can go straight after.
    private func read(_ url: URL) {
        defer { try? FileManager.default.removeItem(at: url) }
        note = nil
        picked = nil
        password = ""
        guard url.pathExtension.lowercased() == "p12" else {
            note = .bad("That's “\(url.lastPathComponent)”. The one to pick ends in .p12.")
            return
        }
        guard let data = try? Data(contentsOf: url), !data.isEmpty, data.count < 16 << 20 else {
            note = .bad("That file couldn't be read. Try picking it again.")
            return
        }
        pickedName = url.lastPathComponent
        picked = data
    }

    private func add() {
        guard let data = picked else { return }
        let info = LCUtils.strataCertificateMetadata(data, password: password) as? [String: Any]
        guard let team = info?["teamID"] as? String ?? LCUtils.getCertTeamId(withKeyData: data, password: password) else {
            note = .bad("That password doesn't open this file. Check it and try again.")
            return
        }
        if let mine = LCSharedUtils.teamIdentifier(), !mine.isEmpty, mine != team {
            note = .bad("This isn't the certificate Launcher 2 was signed with. Pick the one you chose in FlareStore.")
            return
        }
        if let until = info?["expires"] as? Date, until <= Date() {
            note = .bad("This certificate ran out on \(until.formatted(date: .abbreviated, time: .omitted)).")
            return
        }
        do {
            try LCSharedUtils.strataStoreSigningIdentity(data, password: password)
            forgetOlder()
        } catch {
            // Some signing services leave out the shared keychain. The engine also reads the folder the app and its games share.
            guard LCSharedUtils.appGroupPath() != nil else {
                note = .bad("The certificate couldn't be kept. \(error.localizedDescription)")
                return
            }
            LCUtils.appGroupUserDefault.set(data, forKey: "LCCertificateData")
            LCUtils.appGroupUserDefault.set(password, forKey: "LCCertificatePassword")
        }
        LCUtils.appGroupUserDefault.set(Date(), forKey: "LCCertificateUpdateDate")
        picked = nil
        password = ""
        refresh()
        guard added else {
            note = .bad("The certificate couldn't be kept on this iPhone. Settings › System › Running Games › Check the Signing shows what's missing.")
            return
        }
        test()
    }

    private func forgetOlder() {
        for store in [LCUtils.appGroupUserDefault, UserDefaults.standard] {
            store.removeObject(forKey: "LCCertificateData")
            store.removeObject(forKey: "LCCertificatePassword")
        }
    }

    /// Signs a tiny file with it and asks iPhone whether that may run.
    private func test() {
        testing = true
        note = nil
        LCUtils.validateJITLessSetup { worked, error in
            Task { @MainActor in
                testing = false
                let why = error?.localizedDescription ?? ""
                note = worked ? .good("It works. You can add games now.")
                    : .bad("It was added, but iPhone turned down a test file signed with it. "
                           + (why.isEmpty || why.hasPrefix("lc.signer") ? "Check that it's the certificate you chose in FlareStore." : why.loc))
            }
        }
    }
}

/// How Launcher 2 was signed, in one list that's easy to send as a picture.
struct SigningPage: View {
    @EnvironmentObject var store: AppStore
    private struct Line: Identifiable {
        var id: String
        var value: String
        var good: Bool?
    }

    @State private var lines: [Line] = []
    @State private var copied = false

    var body: some View {
        ConsolePage("Check the Signing") {
            Section {
                ForEach(lines) { line in
                    LabeledContent(line.id) {
                        Text(line.value).foregroundStyle(line.good == false ? store.look.warn : store.look.dim)
                    }
                }
            } footer: {
                Text("If a game won't open, a picture of this page shows what the signing left out.")
            }
            Section {
                Button(copied ? "Copied" : "Copy This List") {
                    UIPasteboard.general.string = lines.map { "\($0.id): \($0.value)" }.joined(separator: "\n")
                    copied = true
                }
            }
        }
        .onAppear { lines = check() }
    }

    private func check() -> [Line] {
        let mine = Bundle.main.bundleIdentifier ?? "?"
        let signed = L2SignedAppID()
        let status = LCUtils.strataMemoryStatus() as? [String: Any] ?? [:]
        func yes(_ on: Bool) -> String { on ? "Yes" : "No" }
        let keychain = L2SharesKeychain(), group = LCSharedUtils.appGroupPath() != nil
        let debug = LCUtils.strataCanDebug(), helper = LCUtils.liveProcessBundleIdentifier()
        let certificate = LCUtils.certificateData() != nil && LCSharedUtils.certificatePassword() != nil
        return [
            Line(id: "App ID", value: mine, good: nil),
            Line(id: "Signed as", value: signed ?? "Not known", good: signed == mine),
            Line(id: "Files picked in place", value: yes(L2FixFilePicker()), good: L2FixFilePicker()),
            Line(id: "Development certificate", value: yes(debug), good: debug),
            Line(id: "Shared folder", value: yes(group), good: group),
            Line(id: "Shared keychain", value: yes(keychain), good: keychain),
            Line(id: "Game process", value: helper == nil ? "Missing" : "Included", good: helper != nil),
            Line(id: "Its app ID", value: helper ?? "None", good: nil),
            Line(id: "Its ID as signed", value: (status["guestSignedID"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Not known", good: nil),
            Line(id: "Certificate for games", value: certificate ? "Added" : "None yet", good: certificate),
        ]
    }
}
