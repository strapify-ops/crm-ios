import UIKit
import UserNotifications
import WebKit

/// What the CRM page can ask of the phone. The page sees `window.crmApp` (app/static/native-bridge.js
/// and settings.html use it) plus the browser functions a web view leaves out: the number on the icon,
/// vibration and window.print.
@MainActor
final class Bridge: NSObject, WKScriptMessageHandlerWithReply {
    static let name = "crm"

    /// Runs before the page's own scripts, in every frame (an email is printed from its own frame).
    static func script(token: String?) -> String {
        """
        (function () {
          var port = window.webkit && webkit.messageHandlers && webkit.messageHandlers.\(name);
          if (!port) return;
          function send(what, more) { return port.postMessage(Object.assign({ 'do': what }, more || {})); }
          function quietly(what, more) { try { send(what, more).catch(function () {}); } catch (e) {} }
          function put(on, key, fn) { try { Object.defineProperty(on, key, { value: fn, configurable: true, writable: true }); } catch (e) {} }
          put(navigator, 'vibrate', function (p) { quietly('buzz', { ms: Number([].concat(p)[0]) || 0 }); return true; });
          put(window, 'print', function () {
            window.dispatchEvent(new Event('beforeprint'));
            var framed = window !== window.top;
            quietly('print', { framed: framed, title: document.title || '', html: framed ? '<!doctype html>' + document.documentElement.outerHTML : '' });
            setTimeout(function () { window.dispatchEvent(new Event('afterprint')); }, 600);
          });
          if (window !== window.top) return;
          put(navigator, 'setAppBadge', function (n) { quietly('badge', { n: Number(n) || 0 }); return Promise.resolve(); });
          put(navigator, 'clearAppBadge', function () { quietly('badge', { n: 0 }); return Promise.resolve(); });
          window.crmApp = Object.freeze({
            version: \(json(Config.version)),
            notifications: function () { return send('notifications'); },
            allowNotifications: function () { return send('allowNotifications'); },
            openPhoneSettings: function () { return send('openPhoneSettings'); },
            lock: function (on) { return send('lock', on === undefined ? {} : { on: !!on }); },
          });
          // The keyboard made the page shorter: keep the box that is being typed in in view.
          var high = window.innerHeight;
          window.addEventListener('resize', function () {
            var less = window.innerHeight < high, box = document.activeElement;
            high = window.innerHeight;
            if (!less || !box || !(box.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(box.tagName))) return;
            setTimeout(function () { box.scrollIntoView({ block: 'nearest' }); }, 60);
          });
          // A tap next to the box (Browser.tapped): close the keyboard, unless the thing under the finger does something.
          put(window, '__crmTapped', function (x, y) {
            var box = document.activeElement, on = document.elementFromPoint(x, y);
            if (!on || !box || !(box.isContentEditable || /^(INPUT|TEXTAREA)$/.test(box.tagName))) return;
            if (on.closest('a,button,input,textarea,select,label,summary,[contenteditable],[onclick],[role=button],[role=link],[role=tab],[role=option],[role=menuitem],[role=checkbox],[role=switch]')) return;
            if (getComputedStyle(on).cursor === 'pointer') return;
            // The page grows as the keyboard goes, and the click of this same tap can come after that: it
            // opened a photo that had just moved under the finger. A clear sheet catches it.
            var sheet = document.createElement('div'), off = function () { sheet.remove(); };
            sheet.style.cssText = 'position:fixed;inset:0;z-index:2147483647';
            sheet.addEventListener('touchstart', off, { passive: true });     // the next tap is a new one
            document.body.appendChild(sheet);
            setTimeout(off, 500);
            box.blur();
          });
          document.addEventListener('DOMContentLoaded', function () {
            var tag = document.querySelector('meta[name="viewport"]');
            quietly('page', { whole: /viewport-fit\\s*=\\s*cover/.test((tag && tag.content) || '') });
          });
          \(token.map { "window.__nativePushToken = \(json($0));" } ?? "")
        })();
        """
    }

    /// A Swift string as a JavaScript string literal (quotes and escapes handled by JSON).
    static func json(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let array = String(data: data, encoding: .utf8) else { return "\"\"" }
        return String(array.dropFirst().dropLast())
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        let from = message.frameInfo.securityOrigin
        guard from.host.lowercased() == Config.ownHost, from.port == (Config.origin.port ?? 0),
              let body = message.body as? [String: Any], let what = body["do"] as? String else { return replyHandler(nil, "not allowed") }
        let screen = message.webView?.navigationDelegate as? Browser
        switch what {
        case "page":
            screen?.pageSays(wholeScreen: body["whole"] as? Bool == true, at: message.frameInfo.request.url)
            replyHandler(true, nil)
        case "badge":
            UNUserNotificationCenter.current().setBadgeCount(max(0, body["n"] as? Int ?? 0), withCompletionHandler: nil)
            replyHandler(true, nil)
        case "buzz":
            UIImpactFeedbackGenerator(style: (body["ms"] as? Int ?? 0) > 20 ? .heavy : .medium).impactOccurred()
            replyHandler(true, nil)
        case "print":
            let title = (body["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Email"
            if let screen, let web = message.webView {
                if body["framed"] as? Bool == true { Files.shared.pdf(html: body["html"] as? String ?? "", title: title, in: screen) }
                else { Files.shared.print(web, title: title, in: screen) }
            }
            replyHandler(true, nil)
        case "notifications":
            Task { replyHandler(await Self.notifications(), nil) }
        case "allowNotifications":
            Task {
                let center = UNUserNotificationCenter.current()
                if (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true {
                    UIApplication.shared.registerForRemoteNotifications()
                    for _ in 0..<40 where UserDefaults.standard.string(forKey: Config.tokenKey) == nil { try? await Task.sleep(for: .milliseconds(250)) }
                }
                replyHandler(await Self.notifications(), nil)
            }
        case "openPhoneSettings":
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
            replyHandler(true, nil)
        case "lock":
            Task {
                if let on = body["on"] as? Bool { await AppLock.shared.turn(on) }
                replyHandler(AppLock.shared.state, nil)
            }
        default:
            replyHandler(nil, "unknown")
        }
    }

    /// allowed: "yes" | "no" (switched off in the phone's settings) | "ask" (never asked).
    private static func notifications() async -> [String: Any] {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        let allowed = switch status { case .denied: "no"; case .notDetermined: "ask"; default: "yes" }
        return ["allowed": allowed, "token": UserDefaults.standard.string(forKey: Config.tokenKey) ?? ""]
    }
}
