import UIKit
import UserNotifications
import WebKit

/// The buttons under a ticket notification: Mark resolved, Snooze 1 hour, Open.
/// They change the ticket exactly like the buttons in the CRM. Nothing here can send a customer anything.
enum TicketActions {
    enum Kind: String { case resolve = "RESOLVE", snooze = "SNOOZE" }

    /// The server puts this name on ticket notifications only (aps.category in app/apns.py).
    static var category: UNNotificationCategory {
        // Changing a ticket from the lock screen asks for Face ID or the passcode first.
        UNNotificationCategory(identifier: "ticket", actions: [
            UNNotificationAction(identifier: Kind.resolve.rawValue, title: "Mark resolved",
                                 options: .authenticationRequired, icon: .init(systemImageName: "checkmark.circle")),
            UNNotificationAction(identifier: Kind.snooze.rawValue, title: "Snooze 1 hour",
                                 options: .authenticationRequired, icon: .init(systemImageName: "clock")),
            UNNotificationAction(identifier: "OPEN", title: "Open",
                                 options: .foreground, icon: .init(systemImageName: "arrow.up.forward.app")),
        ], intentIdentifiers: [])
    }

    @MainActor
    static func run(_ kind: Kind, ticket: String, name: String) async {
        let time = UIApplication.shared.beginBackgroundTask(withName: "ticket action")
        defer { UIApplication.shared.endBackgroundTask(time) }
        let change: [String: Any] = kind == .resolve
            ? ["status": "closed"]
            : ["snoozed_until": ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))]
        do {
            let crm = await Caller()
            guard let csrf = try await crm.call("GET", "/api/v1/me/session")["csrf"] as? String else { throw Trouble.signedOut }
            _ = try await crm.call("PATCH", "/api/v1/conversations/" + ticket, body: change, csrf: csrf)
            if let open = try? await crm.call("GET", "/api/v1/conversations/counts")["total"] as? Int {
                try? await UNUserNotificationCenter.current().setBadgeCount(max(0, open))
            }
        } catch {
            // Never let a tap look done when it was not.
            let note = UNMutableNotificationContent()
            note.title = kind == .resolve ? "Not resolved: \(name)" : "Not snoozed: \(name)"
            note.body = (error as? Trouble) == .signedOut
                ? "The app is signed out of the CRM. Tap to sign in." : "The CRM could not be reached. Tap to open the ticket."
            note.sound = .default
            note.categoryIdentifier = "ticket"
            note.userInfo = ["url": "/?c=" + ticket]
            try? await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: "failed-" + ticket, content: note, trigger: nil))
        }
    }

    enum Trouble: Error { case signedOut, refused }

    /// Calls to the CRM as the person signed in to the app: the web view's own cookies, copied into a
    /// store that lives as long as these few calls (the first answer can renew the sign-in for the next).
    @MainActor
    private struct Caller {
        let session: URLSession

        init() async {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 12
            for cookie in await WKWebsiteDataStore.default().httpCookieStore.allCookies() { config.httpCookieStorage?.setCookie(cookie) }
            session = URLSession(configuration: config)
        }

        func call(_ method: String, _ path: String, body: [String: Any]? = nil, csrf: String? = nil) async throws -> [String: Any] {
            var request = URLRequest(url: URL(string: path, relativeTo: Config.origin)!.absoluteURL)
            request.httpMethod = method
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue(Config.origin.absoluteString + "/", forHTTPHeaderField: "Referer")
            request.setValue("StrapifyCRMApp/" + Config.version, forHTTPHeaderField: "User-Agent")
            if let csrf { request.setValue(csrf, forHTTPHeaderField: "X-CSRFToken") }
            if let body {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            // Signed out, the CRM answers 401 or sends the login page instead of data.
            if status == 401 || response.url?.path.hasPrefix("/login") == true { throw Trouble.signedOut }
            guard (200..<300).contains(status), let answer = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { throw Trouble.refused }
            return answer
        }
    }
}
