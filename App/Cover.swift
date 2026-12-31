import SwiftUI
import UIKit

/// Covers the page while there is nothing to see yet, and says so when the CRM can't be reached.
@MainActor
final class Cover: UIView {
    enum State { case loading, offline, restarting, unreachable }

    private let model = Model()
    private let host: UIHostingController<Face>

    init(retry: @escaping () -> Void, back: @escaping () -> Void) {
        host = UIHostingController(rootView: Face(model: model, retry: retry, back: back))
        super.init(frame: .zero)
        host.view.backgroundColor = .systemBackground
        host.view.frame = bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(host.view)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// `canGoBack`: the page from before is still there underneath.
    func show(_ state: State, canGoBack: Bool) {
        model.state = state
        model.canGoBack = canGoBack
        isHidden = false
        alpha = 1
    }

    func leave() {
        guard !isHidden else { return }
        UIView.animate(withDuration: 0.18, animations: { self.alpha = 0 }, completion: { done in if done { self.isHidden = true } })
    }

    final class Model: ObservableObject {
        @Published var state = State.loading
        @Published var canGoBack = false
    }

    struct Face: View {
        @ObservedObject var model: Model
        let retry: () -> Void
        let back: () -> Void
        @SwiftUI.State private var slow = false

        var body: some View {
            VStack(spacing: 14) {
                switch model.state {
                case .loading:
                    ProgressView().controlSize(.large)
                    Text(slow ? "Still loading. Your connection looks slow." : " ").font(.subheadline).foregroundStyle(.secondary)
                case .offline:
                    words("wifi.slash", "No internet connection", "The CRM opens by itself when your phone is back online.")
                case .restarting:
                    words("arrow.triangle.2.circlepath", "The CRM is being updated", "It opens by itself in a moment.")
                case .unreachable:
                    words("exclamationmark.icloud", "The CRM can't be reached", "It keeps trying and opens by itself.")
                }
            }
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: model.state) {
                slow = false
                guard model.state == .loading else { return }
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { slow = true }
            }
        }

        @ViewBuilder
        private func words(_ icon: String, _ title: String, _ text: String) -> some View {
            Image(systemName: icon).font(.system(size: 40)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(title).font(.title3.weight(.semibold))
            Text(text).font(.subheadline).foregroundStyle(.secondary)
            Button(action: retry) { Text("Try again").frame(minWidth: 140) }
                .buttonStyle(.borderedProminent).tint(Color(red: 14 / 255, green: 124 / 255, blue: 123 / 255)).controlSize(.large)
            if model.canGoBack { Button("Back to where I was", action: back).controlSize(.large) }
        }
    }
}
