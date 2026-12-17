// Game Launcher for iPhone
//
// Runs your launcher page full screen and opens games through their URL schemes.
// The page comes from your GitHub Pages site. A copy is built into the app, and the
// newest copy is saved on the phone, so the launcher also works with no connection.

import UIKit
import WebKit
import AVFoundation

/// Your launcher's address. The app checks it for a newer page every time you open the app.
let siteURL = URL(string: "https://bribebois.github.io/Launcher/")!

func pageColor() -> UIColor { UIColor(red: 10 / 255, green: 11 / 255, blue: 13 / 255, alpha: 1) }

/// The newest page downloaded from your site, kept for offline use.
let savedPageFile: URL = {
    let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.appendingPathComponent("launcher.html")
}()

/// Reads the number in <meta name="launcher-build" content="7">. 0 means it isn't a launcher page.
func launcherBuild(_ page: String) -> Int {
    guard let range = page.range(of: "name=\"launcher-build\" content=\"[0-9]+\"", options: .regularExpression) else { return 0 }
    let parts = page[range].split(separator: "\"")
    return Int(String(parts.last ?? "")) ?? 0
}

/// The copy of index.html that was built into the app.
func builtInPage() -> String {
    if let file = Bundle.main.url(forResource: "index", withExtension: "html"),
       let page = try? String(contentsOf: file, encoding: .utf8) {
        return page
    }
    return "<!doctype html><meta name=\"viewport\" content=\"width=device-width\"><body style=\"background:#0a0b0d;color:#fff;font:17px -apple-system;padding:40px\">The launcher page is missing from this app. Build it again with index.html in the repo."
}

/// Whichever is newer: the saved download or the built-in copy.
func bestPage() -> String {
    let builtIn = builtInPage()
    if let saved = try? String(contentsOf: savedPageFile, encoding: .utf8) {
        let build = launcherBuild(saved)
        if build > 0 && build >= launcherBuild(builtIn) { return saved }
    }
    return builtIn
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Menu sounds mix with your music instead of stopping it
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

@objc(SceneDelegate)
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var launcher: LauncherViewController?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let launcher = LauncherViewController()
        let window = UIWindow(windowScene: windowScene)
        window.backgroundColor = pageColor()
        window.rootViewController = launcher
        window.makeKeyAndVisible()
        self.window = window
        self.launcher = launcher
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        launcher?.cameBack()
    }
}

final class LauncherViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private var web: WKWebView!
    private var shownPage = ""
    private var shownAt = Date.distantPast
    private var waitingPage: String?
    private var lastCheck = Date.distantPast
    private var loadingOwnPage = false

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }

    override func loadView() {
        let config = WKWebViewConfiguration()
        // Lets the page know it's inside the app
        config.applicationNameForUserAgent = "Mobile/15E148 GameLauncherApp/1.0"
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = WKWebsiteDataStore.default()
        config.userContentController.add(self, name: "launcher")

        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isOpaque = false
        web.backgroundColor = pageColor()
        web.scrollView.backgroundColor = pageColor()
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.bounces = false
        web.allowsLinkPreview = false
        web.allowsBackForwardNavigationGestures = false
        if #available(iOS 16.4, *) { web.isInspectable = true }
        self.web = web
        view = web
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        show(bestPage())
        checkForUpdate()
    }

    /// Shows a copy of the page as if it came from your site, so your games, look and photos
    /// stay in the same storage whichever copy is showing.
    private func show(_ page: String) {
        shownPage = page
        shownAt = Date()
        loadingOwnPage = true
        web.loadHTMLString(page, baseURL: siteURL)
    }

    /// Called when you come back to the launcher, for example from a game.
    func cameBack() {
        if let page = waitingPage {
            waitingPage = nil
            show(page)
        }
        checkForUpdate()
    }

    /// Looks for a newer page on your site and saves it.
    private func checkForUpdate() {
        guard Date().timeIntervalSince(lastCheck) > 120 else { return }
        lastCheck = Date()
        let request = URLRequest(url: siteURL.appendingPathComponent("index.html"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            guard let data = data,
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let page = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async { self?.gotPage(page) }
        }.resume()
    }

    private func gotPage(_ page: String) {
        let build = launcherBuild(page)
        guard build > 0, build >= launcherBuild(builtInPage()), page != shownPage else { return }
        try? page.write(to: savedPageFile, atomically: true, encoding: .utf8)
        // Right after opening, switch straight away. Otherwise switch the next time you come back.
        if Date().timeIntervalSince(shownAt) < 4 { show(page) } else { waitingPage = page }
    }

    // MARK: Opening games and links

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        let scheme = (url.scheme ?? "").lowercased()
        let isWeb = scheme == "http" || scheme == "https"
        let mainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        let samePage = isWeb && url.fragment != nil && url.host == siteURL.host

        if scheme == "about" || scheme == "data" || scheme == "blob" || (isWeb && !mainFrame) || samePage {
            decisionHandler(.allow)
            return
        }
        if isWeb {
            if loadingOwnPage {
                loadingOwnPage = false
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            if url.host == siteURL.host && url.path.hasPrefix(siteURL.path) {
                show(shownPage)                 // the page reloading itself: use the saved copy so it works offline
            } else {
                UIApplication.shared.open(url)  // other websites open in Safari
            }
            return
        }
        // Anything else is a game's URL scheme, like hades2://
        decisionHandler(.cancel)
        UIApplication.shared.open(url, options: [:]) { [weak self] opened in
            if !opened {
                self?.web.evaluateJavaScript("window.launcherOpenFailed && window.launcherOpenFailed()", completionHandler: nil)
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadingOwnPage = false
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadingOwnPage = false
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { UIApplication.shared.open(url) }
        return nil
    }

    /// If iPhone closes the page in the background to free memory, bring it back.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        show(shownPage)
    }

    // MARK: Messages from the page

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard presentedViewController == nil else { completionHandler(); return }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard presentedViewController == nil else { completionHandler(false); return }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }

    /// Backups: the page hands over the file and the share sheet opens (Save to Files, AirDrop…).
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              body["type"] as? String == "save",
              let text = body["text"] as? String else { return }
        let name = ((body["name"] as? String) ?? "game-launcher-backup.json").replacingOccurrences(of: "/", with: "-")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do { try text.write(to: file, atomically: true, encoding: .utf8) } catch { return }
        let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        share.popoverPresentationController?.sourceView = view
        share.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        (presentedViewController ?? self).present(share, animated: true)
    }
}
