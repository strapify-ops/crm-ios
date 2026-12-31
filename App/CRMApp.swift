import SwiftUI
import UIKit
import UserNotifications

/// Strapify CRM for iPhone: a native shell around crm.strapify.com.au.
/// Everything on screen is the live web CRM, so a CRM deploy updates the app with no new build.
/// The shell adds what a web page cannot do on iOS: Apple notifications with buttons, files, photos
/// and PDFs opened inside the app, printing, a screen for "no connection", icon shortcuts, Face ID.
@main
struct CRMApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var look = Look.shared

    var body: some Scene {
        WindowGroup {
            WebScreen()
                .ignoresSafeArea()   // full screen on every size, folded or open (Browser.fit keeps the edges clear)
                .preferredColorScheme(look.dark ? .dark : .light)
                .onOpenURL { if let page = Config.page(link: $0) { AppDelegate.open(page) } }
        }
    }
}

struct WebScreen: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> WebController { WebController() }
    func updateUIViewController(_ controller: WebController, context: Context) {}
}

/// The CRM has its own light / dark switch (theme.js, light until somebody changes it). The app follows
/// the page and not the phone: on a phone in dark mode the clock was white on the CRM's white bar.
@MainActor
final class Look: ObservableObject {
    static let shared = Look()
    @Published private(set) var dark = UserDefaults.standard.bool(forKey: "pageIsDark")

    func follow(_ page: UIColor) {
        var white: CGFloat = 1
        guard page.getWhite(&white, alpha: nil), dark != (white < 0.5) else { return }
        dark = white < 0.5
        UserDefaults.standard.set(dark, forKey: "pageIsDark")
    }
}

enum Config {
    private static let live = URL(string: "https://crm.strapify.com.au")!
    #if DEBUG
    // tools/local-check points the app at a test CRM on the Mac. Not in a released build. Remembered,
    // because iOS starts the app by itself, without these settings, for a button on a notification.
    static let env: [String: String] = {
        let given = ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("CRM_") }
        if !given.isEmpty { UserDefaults.standard.set(given, forKey: "checkSettings") }
        return UserDefaults.standard.dictionary(forKey: "checkSettings") as? [String: String] ?? [:]
    }()
    static let origin = env["CRM_ORIGIN"].flatMap { URL(string: $0) } ?? live
    static let start = URL(string: env["CRM_START"] ?? "/", relativeTo: origin)!.absoluteURL
    static let fileOrigin = env["CRM_FILES"].flatMap { URL(string: $0) } ?? URL(string: "https://files.strapify.com.au")!
    #else
    static let origin = live
    static let start = URL(string: "/", relativeTo: live)!.absoluteURL
    static let fileOrigin = URL(string: "https://files.strapify.com.au")!
    #endif
    static let ownHost = origin.host!.lowercased()
    static let tokenKey = "apnsDeviceToken"
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.1"

    private static func same(_ url: URL, _ site: URL) -> Bool {
        url.host?.lowercased() == site.host?.lowercased() && url.port == site.port
    }

    /// Pages that stay inside the app; every other link leaves it.
    static func isOwnHost(_ url: URL) -> Bool { same(url, origin) }

    /// A customer's file. The page links to files.strapify.com.au so that a browser leaves the page;
    /// the CRM serves the very same file itself, where this app is signed in.
    static func file(_ url: URL) -> URL? {
        guard same(url, fileOrigin), var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
        parts.scheme = origin.scheme; parts.host = origin.host; parts.port = origin.port
        return parts.url
    }

    /// The ticket a CRM link points at (/?c=<id> or /#c/<id>). nil for every other page, and for a link
    /// that carries more than the ticket: the page has to read those itself.
    static func ticket(_ url: URL) -> String? {
        guard isOwnHost(url), ["", "/"].contains(url.path),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
        let items = parts.queryItems ?? []
        var id: String?
        if items.count == 1, items[0].name == "c" { id = items[0].value }
        if items.isEmpty, let hash = parts.fragment, hash.hasPrefix("c/") {
            id = hash.dropFirst(2).split(separator: "/").first.map(String.init)
        }
        guard let id, id.range(of: "^[0-9a-fA-F-]{8,40}$", options: .regularExpression) != nil else { return nil }
        return id
    }

    /// A page of ours from a notification ("/?c=<id>"), or nil when the link goes anywhere else.
    static func page(path: String?) -> URL? {
        guard let url = URL(string: path ?? "/", relativeTo: origin)?.absoluteURL, isOwnHost(url) else { return nil }
        return url
    }

    /// strapifycrm://open?c=<ticket> from another app of ours, and plain CRM links.
    static func page(link: URL) -> URL? {
        if link.scheme?.lowercased() == "strapifycrm" {
            let id = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "c" }?.value
            return page(path: id.map { "/?c=" + $0 })
        }
        return isOwnHost(link) ? link : nil
    }
}

extension Notification.Name {
    /// Posted with userInfo["url"] (URL) when a notification or a link should open a page.
    static let openCRMURL = Notification.Name("openCRMURL")
    /// Posted with userInfo["token"] (String) when Apple hands over a device token.
    static let apnsToken = Notification.Name("apnsToken")
    /// Posted when a shortcut on the app icon was chosen (AppDelegate.pendingShortcut holds it).
    static let shortcut = Notification.Name("crmShortcut")
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// A tap that launched the app before the web view existed; the web view reads it once.
    static var pendingURL: URL?
    static var pendingShortcut: String?

    static func open(_ url: URL) {
        pendingURL = url
        NotificationCenter.default.post(name: .openCRMURL, object: nil, userInfo: ["url": url])
    }

    static func choose(_ shortcut: UIApplicationShortcutItem) {
        pendingShortcut = shortcut.type
        NotificationCenter.default.post(name: .shortcut, object: nil)
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([TicketActions.category])
        AppLock.shared.start()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            DispatchQueue.main.async { application.registerForRemoteNotifications() }
        }
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let shortcut = options.shortcutItem { AppDelegate.choose(shortcut) }
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = SceneDelegate.self
        return config
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(token, forKey: Config.tokenKey)
        NotificationCenter.default.post(name: .apnsToken, object: nil, userInfo: ["token": token])
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NSLog("APNs registration failed: %@", error.localizedDescription)
    }

    /// Show banners while the app is open too: the server already decides who needs one.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound, .badge])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        guard let url = Config.page(path: content.userInfo["url"] as? String) else { return completionHandler() }
        if let action = TicketActions.Kind(rawValue: response.actionIdentifier), let ticket = Config.ticket(url) {
            Task { @MainActor in
                await TicketActions.run(action, ticket: ticket, name: content.title)
                completionHandler()
            }
            return
        }
        AppDelegate.open(url)
        completionHandler()
    }
}

/// Only here for the shortcuts on the app icon; SwiftUI still owns the window.
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        AppDelegate.choose(shortcutItem)
        completionHandler(true)
    }
}
