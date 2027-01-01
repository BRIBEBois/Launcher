import SwiftUI

/// What iPhone allows this app and the last game run inside it, read from the running processes themselves.
struct StrataMemorySettings: View {
    @State private var status: [String: Any] = [:]

    var body: some View {
        Form {
            Section {
                row("Extra memory permission", on: status["hostMemory"] as? Bool == true)
                row("The same, for games beside it", on: status["guestMemory"] as? Bool == true)
                row("The larger development limit", on: status["hostDebugMemory"] as? Bool == true)
                row("The same, for games beside it", on: status["guestDebugMemory"] as? Bool == true)
                row("Permission to run games inside", on: LCUtils.strataCanDebug())
            } header: {
                Text("What the signature allows")
            } footer: {
                Text("The certificate Launcher 2 was signed with decides these. A development certificate has them all.")
            }
            Section {
                LabeledContent("With the whole app", value: limit(used: number("usedMB"), left: number("availableMB")))
                if let game = status["guestSample"] as? [String: Any], game["footprintBytes"] != nil {
                    LabeledContent("Beside the launcher", value: limit(used: megabytes(game["footprintBytes"]), left: megabytes(game["availableBytes"])))
                } else {
                    Text("Play a game stored inside for a few seconds, then come back to see its limit.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                LabeledContent("This iPhone has", value: "\(number("physicalMB") ?? 0) MB")
            } header: {
                Text("How much a game can use")
            } footer: {
                Text("iPhone decides this. A game gets more with “Give it the whole app” on, which is on its page under Games stored inside.")
            }
        }
        .navigationTitle("Memory and permissions")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { status = LCUtils.strataMemoryStatus() as? [String: Any] ?? [:] }
        .refreshable { status = LCUtils.strataMemoryStatus() as? [String: Any] ?? [:] }
    }

    private func number(_ key: String) -> Int? { (status[key] as? NSNumber)?.intValue }
    private func megabytes(_ value: Any?) -> Int? { (value as? NSNumber).map { Int($0.uint64Value / 1_048_576) } }

    /// The limit is what's used now plus what iPhone says is still free.
    private func limit(used: Int?, left: Int?) -> String {
        guard let used, let left, left > 0 else { return "Not reported" }
        return "\(used + left) MB"
    }

    private func row(_ title: String, on: Bool) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            Image(systemName: on ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(on ? Color.green : Color.orange)
                .accessibilityLabel(on ? "Yes" : "No")
        }
    }
}
