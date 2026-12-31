import UIKit
import WebKit

/// What the main screen and the sheet share: which links stay in the app, files, questions, camera.
@MainActor
class Browser: UIViewController, WKNavigationDelegate, WKUIDelegate {
    let web: WKWebView
    private var edges: [NSLayoutConstraint] = []
    private var colour: NSKeyValueObservation?
    private var place: NSKeyValueObservation?
    private var whole = false
    private var typing = false

    init(_ configuration: WKWebViewConfiguration) {
        web = Page(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        // The app decides where the page goes (fit below); iOS adding its own margins gave double gaps.
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.keyboardDismissMode = .interactive
        // The page ends where the keyboard begins (fit below). Left to itself the web view keeps its size and
        // pushes the page up instead: the customer's name off the top, windows at the bottom out of sight.
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardWillHideNotification,
                     UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardDidChangeFrameNotification] {
            NotificationCenter.default.removeObserver(web, name: name, object: nil)
        }
    }

    /// Without the bar with ^ v and a tick over the keyboard: on a folded Duo it took a seventh of what was
    /// left. A tap next to the box closes the keyboard (tapped below).
    private final class Page: WKWebView {
        override var inputAccessoryView: UIView? { nil }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        web.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(web)
        view.keyboardLayoutGuide.usesBottomSafeArea = false     // no keyboard: down to the edge of the screen
        fit(web.url)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        web.addGestureRecognizer(tap)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardComes), name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardGoes), name: UIResponder.keyboardWillHideNotification, object: nil)
        // The inbox scrolls inside itself, never as a whole. When a box in it is tapped iOS moves the whole page
        // all the same, to show the box over the keyboard, though the page has already made room: it dropped
        // to the middle of the screen and slid up again.
        place = web.scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scroll, _ in
            MainActor.assumeIsolated {
                guard let self, self.whole, scroll.contentOffset != .zero, scroll.zoomScale <= scroll.minimumZoomScale + 0.01 else { return }
                scroll.contentOffset = .zero
                scroll.layer.removeAllAnimations()
            }
        }
        // What the page leaves free (behind the clock) has the page's own colour.
        colour = web.observe(\.underPageBackgroundColor, options: [.new]) { [weak self] web, _ in
            MainActor.assumeIsolated { self?.pageColour(web.underPageBackgroundColor) }
        }
    }

    func pageColour(_ colour: UIColor?) { view.backgroundColor = colour ?? .systemBackground }

    // MARK: The keyboard

    /// The page is cut off at the keyboard's new place at once, but the keyboard needs a moment to get there.
    /// Until then the page as it was stays visible behind it; without that a white field flashed up.
    @objc private func keyboardComes(_ note: Notification) {
        guard !typing else { return }           // it only changes its height
        typing = true
        // Of the whole screen as it is shown now: the web view may have its new, smaller size already.
        guard view.window != nil, let still = view.snapshotView(afterScreenUpdates: false) else { return }
        still.frame = view.bounds
        view.insertSubview(still, belowSubview: web)
        let slide = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        DispatchQueue.main.asyncAfter(deadline: .now() + slide + 0.1) { still.removeFromSuperview() }
    }

    @objc private func keyboardGoes() { typing = false }

    /// A tap on nothing in particular closes the keyboard. Safari itself only does so when the thing under
    /// the finger can be clicked, and never for the text of an email, which is a page of its own.
    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        guard typing else { return }
        let at = tap.location(in: web)
        web.evaluateJavaScript("window.__crmTapped && __crmTapped(\(at.x), \(at.y))")
    }

    // MARK: The edges of the screen

    /// Pages made for the whole screen (`viewport-fit=cover`) by path. Each page says so itself once it is
    /// read (Bridge); the inbox is known beforehand, so nothing moves while it opens.
    private static var wholeScreen = ["/": true]
    /// A sheet has its own bar at the top.
    var underBar: Bool { false }

    /// The inbox fills the screen and keeps clear of the clock, the Duo's side strip and the home bar by
    /// itself. The other pages know nothing of those (their top lines sat under the clock), so they get
    /// the part of the screen that is free.
    func fit(_ url: URL?) {
        let path = url.map { $0.path.isEmpty ? "/" : $0.path } ?? "/"
        whole = Browser.wholeScreen[path] ?? false
        let free = view.safeAreaLayoutGuide
        NSLayoutConstraint.deactivate(edges)
        edges = [
            web.topAnchor.constraint(equalTo: whole && !underBar ? view.topAnchor : free.topAnchor),
            web.leadingAnchor.constraint(equalTo: whole ? view.leadingAnchor : free.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: whole ? view.trailingAnchor : free.trailingAnchor),
            web.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ]
        NSLayoutConstraint.activate(edges)
    }

    func pageSays(wholeScreen: Bool, at url: URL?) {
        guard let url else { return }
        let path = url.path.isEmpty ? "/" : url.path
        guard (Browser.wholeScreen[path] ?? false) != wholeScreen else { return }
        Browser.wholeScreen[path] = wholeScreen
        fit(url)
    }

    /// The window that is really on screen: files, questions and messages go on top of this one.
    var stage: Browser { self }
    /// Called when a page went to another place than this window (another app, the file viewer, a ticket).
    func pageLeft() {}
    /// Called when the page itself could not be shown.
    func pageFailed(_ why: Cover.State) {}

    // MARK: Where links go

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.allow) }
        if action.shouldPerformDownload { return decisionHandler(.download) }     // <a download>
        let scheme = url.scheme?.lowercased() ?? ""
        if ["about", "blob", "data"].contains(scheme) { return decisionHandler(.allow) }
        let newWindow = action.targetFrame == nil
        // Anything loading inside a frame of the page (link previews, emails) stays there.
        if let frame = action.targetFrame, !frame.isMainFrame, ["http", "https"].contains(scheme) { return decisionHandler(.allow) }
        if let file = Config.file(url) {
            decisionHandler(.cancel)
            Files.shared.open(file, in: stage)
            return pageLeft()
        }
        if ["http", "https"].contains(scheme), Config.isOwnHost(url) {
            // Another ticket "in a new tab": open it in the app itself, where Back returns to this one.
            if newWindow, Config.ticket(url) != nil {
                decisionHandler(.cancel)
                AppDelegate.open(url)
                return pageLeft()
            }
            return decisionHandler(.allow)      // a new window goes on to createWebViewWith below
        }
        decisionHandler(.cancel)
        Links.openOutside(url)
        pageLeft()
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        guard response.isForMainFrame else { return decisionHandler(.allow) }
        let status = (response.response as? HTTPURLResponse)?.statusCode ?? 200
        if status >= 500 {                       // the CRM is being updated: a few seconds without an answer
            decisionHandler(.cancel)
            return pageFailed(.restarting)
        }
        let type = response.response.mimeType?.lowercased() ?? "text/html"
        if type.contains("html") { return decisionHandler(.allow) }
        if status >= 400 {
            decisionHandler(.cancel)
            Files.shared.failed(response.response.url, in: stage)
            return pageLeft()
        }
        // A PDF, photo or other file must never take over the screen (it has no way back):
        // the page stays where it is and the file opens in the viewer on top.
        decisionHandler(.download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        Files.shared.take(download, from: navigationAction.request.url, in: stage)
        pageLeft()
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        Files.shared.take(download, from: navigationResponse.response.url, in: stage)
        pageLeft()
    }

    /// window.open and target=_blank of our own pages: a sheet over the page, with Done.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        PageSheet.make(configuration, over: stage).web
    }

    // MARK: Trouble

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let e = error as NSError
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }     // another page took over
        if e.domain == "WebKitErrorDomain" && [102, 204].contains(e.code) { return }     // it became a download
        let offline = [NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff]
        pageFailed(e.domain == NSURLErrorDomain && offline.contains(e.code) ? .offline : .unreachable)
    }

    // MARK: Questions from the page

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        ask(alert) { completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        ask(alert) { completionHandler(false) }      // a question nobody saw is a No
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void) {
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText; $0.clearButtonMode = .whileEditing }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in completionHandler(alert?.textFields?.first?.text ?? "") })
        ask(alert) { completionHandler(nil) }
    }

    /// Shows a question on top of whatever is open. While another sheet is moving it waits;
    /// if it can never be shown, `unseen` answers for it, so the page is not left hanging.
    private func ask(_ alert: UIAlertController, tries: Int = 12, unseen: @escaping () -> Void) {
        let top = stage.topmost
        if stage.view.window != nil, top.transitionCoordinator == nil, !top.isBeingDismissed, !(top is UIAlertController) {
            return top.present(alert, animated: true)
        }
        guard tries > 0 else { return unseen() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return unseen() }
            self.ask(alert, tries: tries - 1, unseen: unseen)
        }
    }

    /// Grant camera/microphone to our own site without a second web prompt (iOS still asks once for the app itself).
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        decisionHandler(origin.host.lowercased() == Config.ownHost ? .grant : .prompt)
    }
}

extension Browser: UIGestureRecognizerDelegate {
    /// The page keeps its own taps, swipes and scrolling.
    func gestureRecognizer(_ own: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

extension UIViewController {
    /// The screen the person is looking at.
    var topmost: UIViewController {
        var top: UIViewController = view.window?.rootViewController ?? self
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}

enum Links {
    /// Shopify admin links open the Shopify app AT the page (admin.shopify.com is a universal link host).
    /// Messenger and Tasks open in their own apps, which are signed in. Everything else, or one of
    /// those with its app missing, opens in the browser.
    @MainActor
    static func openOutside(_ url: URL) {
        if let app = ownApp(url) {
            return UIApplication.shared.open(app) { opened in if !opened { UIApplication.shared.open(url) } }
        }
        guard let admin = shopifyAdminURL(url) else { return UIApplication.shared.open(url) }
        UIApplication.shared.open(admin, options: [.universalLinksOnly: true]) { opened in
            if !opened { UIApplication.shared.open(admin) }
        }
    }

    /// messenger.strapify.com.au and tasks.strapify.com.au -> the link their iPhone apps answer to.
    static func ownApp(_ url: URL) -> URL? {
        let scheme: String
        switch url.host?.lowercased() {
        case "messenger.strapify.com.au": scheme = "strapifymessenger"
        case "tasks.strapify.com.au": scheme = "strapifytasks"
        default: return nil
        }
        var app = URLComponents()
        app.scheme = scheme
        app.host = "open"
        app.percentEncodedQuery = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery
        return app.url
    }

    /// Any Shopify admin URL -> its admin.shopify.com form (the host the app's universal links cover).
    static func shopifyAdminURL(_ url: URL) -> URL? {
        guard let host = url.host?.lowercased() else { return nil }
        if host == "admin.shopify.com" { return url }
        guard host.hasSuffix(".myshopify.com"), url.path == "/admin" || url.path.hasPrefix("/admin/"),
              var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let store = String(host.dropLast(".myshopify.com".count))
        c.host = "admin.shopify.com"
        c.scheme = "https"
        c.percentEncodedPath = "/store/" + store + String(c.percentEncodedPath.dropFirst("/admin".count))
        return c.url
    }
}
