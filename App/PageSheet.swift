import UIKit
import WebKit

/// One of our own pages that the CRM opens "in a new tab": a sheet over the ticket with Done and Print.
/// It is on screen only once there is a page to look at, so a link that turns out to be a PDF, a photo
/// or another app never flashes an empty sheet.
@MainActor
final class PageSheet: Browser {
    private static var open: [PageSheet] = []      // kept while loading, and until closed
    private weak var under: Browser?
    private var shown = false
    /// Until the sheet itself is on screen, everything goes on top of the page that opened it.
    override var stage: Browser { shown ? self : under ?? self }
    private var titleWatch: NSKeyValueObservation?
    override var underBar: Bool { true }

    static func make(_ configuration: WKWebViewConfiguration, over under: Browser) -> PageSheet {
        let sheet = PageSheet(configuration)
        sheet.under = under
        open.append(sheet)
        Files.shared.busy("Opening", in: under)
        return sheet
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Done", primaryAction: UIAction(title: "Done") { [weak self] _ in self?.close() })
        let print = UIBarButtonItem(image: UIImage(systemName: "printer"), primaryAction: nil)
        print.accessibilityLabel = "Print"
        print.primaryAction = UIAction(image: UIImage(systemName: "printer")) { [weak self] _ in
            guard let self else { return }
            Files.shared.print(self.web, title: self.web.title, in: self)
        }
        navigationItem.rightBarButtonItem = print
        titleWatch = web.observe(\.title, options: [.initial, .new]) { [weak self] web, _ in
            MainActor.assumeIsolated { self?.navigationItem.title = web.title }
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        fit(webView.url)
        guard !shown, webView.url?.scheme != "about" else { return }
        shown = true
        Files.shared.done()
        guard let under else { return close() }
        let nav = UINavigationController(rootViewController: self)
        nav.presentationController?.delegate = self
        under.topmost.present(nav, animated: true)
    }

    func webViewDidClose(_ webView: WKWebView) { close() }

    override func pageLeft() {
        // Files that open from a sheet already on screen leave it there.
        if !shown { forget() }
    }

    override func pageFailed(_ why: Cover.State) {
        Files.shared.failed(web.url, in: stage)
        if !shown { forget() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { close() }

    /// Closes every sheet, so a ticket opened from one (or from a notification) is in view.
    static func closeAll() {
        for sheet in open { sheet.close() }
    }

    private func close() {
        if shown { navigationController?.dismiss(animated: true) }
        forget()
    }

    private func forget() {
        Files.shared.done()
        PageSheet.open.removeAll { $0 === self }
    }
}

extension PageSheet: UIAdaptivePresentationControllerDelegate {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { close() }
}
