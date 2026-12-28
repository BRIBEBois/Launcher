import Foundation

/// iPhone's word that the playing Focus turned on (a game opened) or off (you left it).
struct FocusSignal: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var at: Double            // seconds since 1970
    var awake: Double         // how long the phone had been awake since it started
    var on: Bool
    var front = false         // the launcher itself was in front, so this may not be a game
    var by = "app"            // "app" or "extension", whichever heard it
    var tidied = false        // whether the pop-ups waiting to appear were cancelled
}
