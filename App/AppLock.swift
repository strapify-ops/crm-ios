import LocalAuthentication
import SwiftUI
import UIKit

/// Optional Face ID or Touch ID lock (off until switched on in the CRM under Settings, on this phone only).
/// Asks when the app opens and after five minutes away. The phone's passcode always works too.
@MainActor
final class AppLock: NSObject {
    static let shared = AppLock()
    private static let key = "appLock"
    private static let grace: TimeInterval = 5 * 60

    private var window: UIWindow?
    private var leftAt: Date? = .distantPast
    private var unlocked = false
    private var asking = false

    private var isOn: Bool { UserDefaults.standard.bool(forKey: Self.key) }

    var state: [String: Any] {
        let context = LAContext()
        let can = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        let name = switch context.biometryType { case .faceID: "Face ID"; case .touchID: "Touch ID"; default: "your passcode" }
        return ["on": isOn, "available": can, "name": name]
    }

    func start() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(leaving), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(away), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(back), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    /// Switching it on or off asks first, so it can never lock with something that does not work.
    func turn(_ on: Bool) async {
        guard on != isOn, await prove(on ? "Lock the CRM app on this phone" : "Stop locking the CRM app") else { return }
        UserDefaults.standard.set(on, forKey: Self.key)
        unlocked = true
    }

    /// Hides customers' details in the app switcher.
    @objc private func leaving() { if isOn, !asking { cover() } }
    @objc private func away() { leftAt = Date() }

    /// Asks by itself only when the app was opened or came back from another one. After a Cancel iOS calls this
    /// as well, and the question returned again and again; then there is the Unlock button.
    @objc private func back() {
        let opened = leftAt != nil
        if let leftAt, Date().timeIntervalSince(leftAt) > Self.grace { unlocked = false }
        leftAt = nil
        guard isOn, !unlocked else { return uncover() }
        cover()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)     // no keyboard over it
        if opened { unlock() }
    }

    private func unlock() {
        guard !asking else { return }
        Task {
            if await prove("Open the CRM") { unlocked = true; uncover() }
        }
    }

    private func prove(_ why: String) async -> Bool {
        asking = true
        defer { asking = false }
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return true }   // no passcode on this phone: nothing to ask
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: why)) ?? false
    }

    private func cover() {
        guard window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let new = UIWindow(windowScene: scene)
        new.windowLevel = .alert + 1
        new.rootViewController = UIHostingController(rootView: Face { [weak self] in self?.unlock() })
        new.isHidden = false
        window = new
    }

    private func uncover() {
        window?.isHidden = true
        window = nil
    }

    private struct Face: View {
        let unlock: () -> Void
        var body: some View {
            VStack(spacing: 16) {
                Image(systemName: "lock.fill").font(.system(size: 40)).foregroundStyle(.secondary).accessibilityHidden(true)
                Text("CRM is locked").font(.title3.weight(.semibold))
                Button(action: unlock) { Text("Unlock").frame(minWidth: 140) }
                    .buttonStyle(.borderedProminent).tint(Color(red: 14 / 255, green: 124 / 255, blue: 123 / 255)).controlSize(.large)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemBackground))
            .ignoresSafeArea()
        }
    }
}
