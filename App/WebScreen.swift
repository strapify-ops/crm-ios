import SwiftUI
import UIKit
import UserNotifications
import WebKit

struct WebScreen: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default()   // keeps the login cookie between launches
        config.applicationNameForUserAgent = "StrapifyCRMApp/1.0"
        let controller = WKUserContentController()
        // The saved Apple token is on the page before its scripts run; native-bridge.js
        // registers it (POST /api/v1/push/subscribe with an apns: endpoint).
        if let token = UserDefaults.standard.string(forKey: Config.tokenKey) {
            let source = "window.__nativePushToken = \(Coordinator.jsString(token));"
            controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: true))
        }
        // The page keeps the icon number right with navigator.setAppBadge (dashboard.js loadCounts),
        // which does nothing in a web view. Hand it to iOS, or the number set by a push would
        // never go down again when tickets are resolved.
        controller.addUserScript(WKUserScript(source: Coordinator.badgeScript, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true))
        controller.add(BadgeHandler(), name: BadgeHandler.name)
        config.userContentController = controller

        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        // Lay out exactly like the Home Screen PWA: the page fills the whole screen and places
        // itself around the notch, home bar and the Duo's fold/side edges with its own
        // viewport-fit=cover + env(safe-area-inset-*) CSS. Letting UIKit also inset the scroll
        // view gave double (or missing) gaps.
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.bounces = false          // no rubber-band, like the PWA
        web.isOpaque = false
        web.backgroundColor = .systemBackground
        web.scrollView.backgroundColor = .systemBackground
        context.coordinator.attach(web)

        let first = AppDelegate.pendingURL ?? Config.start
        AppDelegate.pendingURL = nil
        web.load(URLRequest(url: first))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private weak var web: WKWebView?
        private var observers: [NSObjectProtocol] = []

        static let badgeScript = """
        (function () {
          function post(n) {
            try { window.webkit.messageHandlers.\(BadgeHandler.name).postMessage(Number(n) || 0); } catch (e) {}
            return Promise.resolve();
          }
          Object.defineProperty(navigator, 'setAppBadge', { value: post, configurable: true });
          Object.defineProperty(navigator, 'clearAppBadge', { value: function () { return post(0); }, configurable: true });
        })();
        """

        /// A Swift string as a JavaScript string literal (quotes and escapes handled by JSON).
        static func jsString(_ value: String) -> String {
            guard let data = try? JSONSerialization.data(withJSONObject: [value]),
                  let array = String(data: data, encoding: .utf8) else { return "\"\"" }
            return String(array.dropFirst().dropLast())
        }

        func attach(_ web: WKWebView) {
            self.web = web
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: .openCRMURL, object: nil, queue: .main) { [weak self] note in
                guard let url = note.userInfo?["url"] as? URL else { return }
                AppDelegate.pendingURL = nil
                self?.web?.load(URLRequest(url: url))
            })
            observers.append(center.addObserver(forName: .apnsToken, object: nil, queue: .main) { [weak self] note in
                guard let token = note.userInfo?["token"] as? String else { return }
                let js = "window.__nativePushToken = \(Coordinator.jsString(token));"
                    + "window.strapifyNativePushToken && window.strapifyNativePushToken(window.__nativePushToken);"
                self?.web?.evaluateJavaScript(js, completionHandler: nil)
            })
        }

        deinit {
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
        }

        /// Own pages stay in the app; Shopify opens the Shopify app, other links open in Safari.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { return decisionHandler(.allow) }
            let scheme = url.scheme?.lowercased() ?? ""
            if ["about", "blob", "data"].contains(scheme) { return decisionHandler(.allow) }
            let web = scheme == "http" || scheme == "https"
            let mainFrame = navigationAction.targetFrame?.isMainFrame ?? false
            // Our own pages, and anything loading inside a frame (link previews, PDFs), stay put.
            if web && (Config.isOwnHost(url) || !mainFrame) && navigationAction.targetFrame != nil {
                return decisionHandler(.allow)
            }
            Coordinator.openOutside(url)
            decisionHandler(.cancel)
        }

        /// Shopify admin links open the Shopify app AT the page (admin.shopify.com is a universal
        /// link host); everything else, or Shopify with the app missing, opens in the browser.
        /// The web page's external-links.js does this only for the home-screen web app, not here.
        static func openOutside(_ url: URL) {
            guard let admin = shopifyAdminURL(url) else { return UIApplication.shared.open(url) }
            UIApplication.shared.open(admin, options: [.universalLinksOnly: true]) { opened in
                if !opened { UIApplication.shared.open(admin) }
            }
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

        /// window.open / target=_blank: our own pages open in place, everything else in Safari.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url {
                if Config.isOwnHost(url) {
                    webView.load(URLRequest(url: url))
                } else {
                    Coordinator.openOutside(url)
                }
            }
            return nil
        }

        /// Grant camera/microphone to our own site without a second web prompt
        /// (iOS still asks once for the app itself).
        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                     decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
            decisionHandler(origin.host.lowercased() == Config.ownHost ? .grant : .prompt)
        }

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
            present(message, ok: { completionHandler() }, cancel: nil)
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
            present(message, ok: { completionHandler(true) }, cancel: { completionHandler(false) })
        }

        /// iOS can kill the web content process in the background; come back to a live page.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.reload()
        }

        private func present(_ message: String, ok: @escaping () -> Void, cancel: (() -> Void)?) {
            guard let root = web?.window?.rootViewController else {
                ok()
                return
            }
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            if let cancel {
                alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in cancel() })
            }
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in ok() })
            var top = root
            while let next = top.presentedViewController { top = next }
            top.present(alert, animated: true)
        }
    }
}

/// Puts the open ticket count from the CRM page on the app icon.
final class BadgeHandler: NSObject, WKScriptMessageHandler {
    static let name = "crmBadge"

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame,
              message.frameInfo.securityOrigin.host.lowercased() == Config.ownHost,
              let count = message.body as? NSNumber else { return }
        UNUserNotificationCenter.current().setBadgeCount(max(0, count.intValue), withCompletionHandler: nil)
    }
}
