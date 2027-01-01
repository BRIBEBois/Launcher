import Foundation
import GameController

/// Game controllers: d-pad or stick to move, A to play, Y for game options, bumpers to jump to the ends.
@MainActor
final class Pad {
    static let shared = Pad()

    private weak var store: AppStore?
    private var started = false
    private var observer: NSObjectProtocol?
    private var pauses: [NSObjectProtocol] = []
    private var paused = false   // a game stored inside is in front, so the buttons are its own

    func start(_ store: AppStore) {
        self.store = store
        guard !started else { return }
        started = true
        observer = NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { note in
            guard let controller = note.object as? GCController else { return }
            Task { @MainActor in Pad.shared.hook(controller) }
        }
        for (name, on) in [("LiveBoardPauseController", true), ("LiveBoardResumeController", false)] {
            pauses.append(NotificationCenter.default.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { _ in
                Task { @MainActor in Pad.shared.paused = on }
            })
        }
        for controller in GCController.controllers() { hook(controller) }
    }

    func hook(_ controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        on(pad.dpad.left) { $0.move(-1) }
        on(pad.dpad.right) { $0.move(1) }
        on(pad.leftThumbstick.left) { $0.move(-1) }
        on(pad.leftThumbstick.right) { $0.move(1) }
        on(pad.leftShoulder) { $0.jump(toFirst: true) }
        on(pad.rightShoulder) { $0.jump(toFirst: false) }
        on(pad.buttonA) { store in
            if store.editing == nil && store.launching == nil && store.closing == nil { store.playSelected() }
        }
        on(pad.buttonY) { store in
            if let g = store.selectedGame { store.editing = g }
        }
        on(pad.buttonB) { store in
            store.editing = nil
            store.closing = nil
        }
    }

    private func on(_ button: GCControllerButtonInput, _ action: @escaping @MainActor (AppStore) -> Void) {
        button.pressedChangedHandler = { _, _, pressed in
            guard pressed else { return }
            Task { @MainActor in
                if let store = Pad.shared.store, !Pad.shared.paused { action(store) }
            }
        }
    }
}
