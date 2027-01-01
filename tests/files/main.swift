// Puts folders into its own storage, some of them marked hidden, to see what the Files app shows of them.
import UIKit

final class App: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ app: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        func make(_ path: String, hidden: Bool = false, file: Bool = false) {
            var place = docs.appendingPathComponent(path)
            if file { try? Data("x".utf8).write(to: place) } else { try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true) }
            if hidden {
                var values = URLResourceValues()
                values.isHidden = true
                do { try place.setResourceValues(values) } catch { print("hiding \(path): \(error)") }
            }
        }
        make("Games/Schedule I/Documents/Saves")
        make("Games/Schedule I/Library", hidden: true)
        make("Games/Schedule I/SystemData", hidden: true)
        make("Games/Schedule I/LCContainerInfo.plist", hidden: true, file: true)
        make("Games/Schedule I/shown.txt", file: true)
        make("Applications/game.app", file: false)
        make("Applications", hidden: true)
        make("Tweaks", hidden: true)
        make("Data")
        make(".dotted")
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = UIViewController()
        window?.makeKeyAndVisible()
        try? Data("made".utf8).write(to: docs.appendingPathComponent("made.txt"))
        return true
    }
}
UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(App.self))
