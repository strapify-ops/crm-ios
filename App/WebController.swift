import Network
import UIKit
import WebKit

/// The main screen: the CRM page, kept alive. It comes back by itself after no connection, a CRM
/// update, or iOS throwing the page out of memory, and opens tickets in place.
@MainActor
final class WebController: Browser {
    private let bridge = Bridge()
    private let scripts: WKUserContentController
    private var cover: Cover!
    private var trouble: Cover.State?
    private var wanted: URL?            // the page being loaded, for "Try again"
    private var lastPage: URL?          // where the person is, to come back to
    private var pageGone = false        // iOS dropped the page while the app was away
    private var ready = false           // the page has loaded at least once
    private var retry: Timer?
    private let network = NWPathMonitor()
    private var watches: [NSKeyValueObservation] = []

    init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default()   // keeps the login cookie between launches
        config.applicationNameForUserAgent = "StrapifyCRMApp/" + Config.version
        config.preferences.javaScriptCanOpenWindowsAutomatically = true   // a label opens after the server made it, not in the tap itself
        scripts = config.userContentController
        super.init(config)
        scripts.addScriptMessageHandler(bridge, contentWorld: .page, name: Bridge.name)
        setScripts()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func setScripts() {
        scripts.removeAllUserScripts()
        let source = Bridge.script(token: UserDefaults.standard.string(forKey: Config.tokenKey))
        scripts.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        web.scrollView.bounces = false          // no rubber-band, like the web app
        cover = Cover(retry: { [weak self] in self?.tryAgain() }, back: { [weak self] in self?.stopTrying() })
        cover.frame = view.bounds
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(cover)
        watches.append(web.observe(\.url, options: [.new]) { [weak self] web, _ in
            MainActor.assumeIsolated { if let url = web.url, Config.isOwnHost(url) { self?.lastPage = url } }
        })

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(openRequested), name: .openCRMURL, object: nil)
        center.addObserver(self, selector: #selector(tokenArrived), name: .apnsToken, object: nil)
        center.addObserver(self, selector: #selector(shortcutChosen), name: .shortcut, object: nil)
        center.addObserver(self, selector: #selector(cameBack), name: UIApplication.willEnterForegroundNotification, object: nil)
        network.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            MainActor.assumeIsolated { if online, self?.trouble != nil { self?.tryAgain() } }
        }
        network.start(queue: .main)

        Files.clear()
        load(AppDelegate.pendingURL ?? Config.start)
        AppDelegate.pendingURL = nil
        #if DEBUG
        if let after = Config.env["CRM_KILL_AFTER"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + after) { [web] in web.perform(NSSelectorFromString("_killWebContentProcess")) }
        }
        #endif
    }

    // MARK: Loading

    private func load(_ url: URL) {
        wanted = url
        if !ready { cover.show(trouble ?? .loading, canGoBack: false) }
        web.load(URLRequest(url: url, timeoutInterval: 25))
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if let url = webView.url, Config.isOwnHost(url) { wanted = url }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        fit(webView.url)
        ready = true
        pageGone = false
        trouble = nil
        retry?.invalidate()
        // The page paints its first frame just after this.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in if self?.trouble == nil { self?.cover.leave() } }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { runShortcut() }

    override func pageColour(_ colour: UIColor?) {
        super.pageColour(colour)
        if ready, trouble == nil, let colour { Look.shared.follow(colour) }
    }

    override func pageFailed(_ why: Cover.State) {
        trouble = why
        cover.show(why, canGoBack: ready && !pageGone)
        retry?.invalidate()
        retry = Timer.scheduledTimer(withTimeInterval: why == .restarting ? 2.5 : 5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { if UIApplication.shared.applicationState == .active { self?.tryAgain() } }
        }
    }

    private func tryAgain() {
        retry?.invalidate()
        guard trouble != nil else { return }
        web.load(URLRequest(url: wanted ?? lastPage ?? Config.start, timeoutInterval: 25))
    }

    private func stopTrying() {
        retry?.invalidate()
        trouble = nil
        wanted = nil
        cover.leave()
    }

    /// Back to where the person was. reload() does nothing once the page is gone (its address is then
    /// empty), which is how the screen used to stay white.
    private func reloadFresh() {
        ready = false
        load(lastPage ?? Config.start)
    }

    // MARK: Coming back to the app

    /// iOS can drop the page of an app in the background. Loading it right away there is wasted (and
    /// dropped again), so it waits for the app to be in front.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        pageGone = true
        if UIApplication.shared.applicationState != .background { reloadFresh() }
    }

    @objc private func cameBack() {
        // A notification tap is delivered just after this; give it a moment to claim the screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.checkPage() }
    }

    private func checkPage() {
        if trouble != nil { return tryAgain() }
        if web.isLoading { return }
        if pageGone || web.url == nil { return reloadFresh() }
        ask("document.body ? document.body.children.length : 0", patience: 3) { [weak self] answer in
            if (answer as? Int ?? 0) == 0 { self?.reloadFresh() }
        }
    }

    /// Asks the page something, with a deadline: a frozen page never answers.
    private func ask(_ js: String, patience: TimeInterval, then: @escaping (Any?) -> Void) {
        var answered = false
        let once: (Any?) -> Void = { answer in
            guard !answered else { return }
            answered = true
            then(answer)
        }
        web.evaluateJavaScript(js) { answer, error in once(error == nil ? answer : nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + patience) { once(nil) }
    }

    // MARK: Tickets, notifications, shortcuts

    @objc private func openRequested(_ note: Notification) {
        guard let url = note.userInfo?["url"] as? URL else { return }
        AppDelegate.pendingURL = nil
        if presentedViewController != nil { PageSheet.closeAll() }
        guard let ticket = Config.ticket(url), ready, !pageGone, trouble == nil,
              let here = web.url, ["", "/"].contains(here.path) else { return load(url) }
        // The inbox is open: the page jumps to the ticket itself (Back works, nothing half-written is
        // lost, no white flash). An older page, or a frozen one, loads the link as before.
        ask("window.crmOpenTicket ? window.crmOpenTicket(\(Bridge.json(ticket))) === true : false", patience: 1.5) { [weak self] answer in
            if (answer as? Bool) != true { self?.load(url) }
        }
    }

    @objc private func tokenArrived(_ note: Notification) {
        guard let token = note.userInfo?["token"] as? String else { return }
        setScripts()
        web.evaluateJavaScript("window.__nativePushToken = \(Bridge.json(token));"
            + "window.strapifyNativePushToken && window.strapifyNativePushToken(window.__nativePushToken);", completionHandler: nil)
    }

    @objc private func shortcutChosen() { runShortcut() }

    /// A shortcut on the app icon: New email, My tickets, Check stock (the page does it), Orders (a page).
    private func runShortcut() {
        guard let shortcut = AppDelegate.pendingShortcut, ready, !web.isLoading else { return }
        let name = shortcut.components(separatedBy: ".").last ?? ""
        if presentedViewController != nil { PageSheet.closeAll() }
        if name == "orders" {
            AppDelegate.pendingShortcut = nil
            return load(Config.page(path: "/orders")!)
        }
        guard let here = web.url, ["", "/"].contains(here.path) else { return load(Config.start) }     // then didFinish runs this again
        AppDelegate.pendingShortcut = nil
        web.evaluateJavaScript("window.crmShortcut && window.crmShortcut(\(Bridge.json(name)))", completionHandler: nil)
    }
}
