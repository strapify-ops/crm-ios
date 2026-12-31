import QuickLook
import UIKit
import WebKit

/// Files, photos and PDFs open in iOS's own viewer on top of the page: Done, Share, Save, Print.
///
/// The CRM page has no file viewer on purpose (dashboard.js, renderAttachment): in the home-screen web
/// app iOS drew its PDF viewer over the page's own close button. This one is a native sheet the app
/// puts up itself, so Done always works, and the ticket with the half-written reply stays underneath.
@MainActor
final class Files: NSObject {
    static let shared = Files()

    /// `web` is the window the file came from. A new tab that turned out to be a file is never shown and
    /// nothing else holds on to it; once it is gone iOS drops the download without a word.
    private struct Job { let download: WKDownload; let web: WKWebView?; let source: URL?; weak var screen: Browser?; var file: URL? }
    private var jobs: [ObjectIdentifier: Job] = [:]
    private var shown: URL?
    private var pill: BusyPill?
    private var paper: Paper?

    // MARK: Opening

    /// Fetches a file of ours with the web view's own sign-in and shows it.
    func open(_ url: URL, in screen: Browser) {
        busy("Opening file", in: screen)
        screen.web.startDownload(using: URLRequest(url: url, timeoutInterval: 30)) { [weak self] download in
            self?.take(download, from: url, in: screen)
        }
    }

    func take(_ download: WKDownload, from source: URL?, in screen: Browser) {
        download.delegate = self
        jobs[ObjectIdentifier(download)] = Job(download: download, web: download.webView, source: source, screen: screen)
        busy("Opening file", in: screen)
    }

    /// iOS holds the whole app while its viewer starts, on a busy phone for some seconds, so "Opening file"
    /// has to be on screen before that; it goes when the viewer is there.
    private func show(_ file: URL, in screen: Browser?) {
        guard let screen, let window = screen.view.window else { return done() }
        shown = file
        pill?.appear(in: window)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            if QLPreviewController.canPreview(file as NSURL) {
                let viewer = QLPreviewController()
                viewer.dataSource = self
                viewer.delegate = self
                screen.topmost.present(viewer, animated: true) { self.done() }
            } else {
                // A kind of file iOS cannot show (a zip): offer to save it or send it to another app.
                let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
                share.popoverPresentationController?.sourceView = screen.view
                share.popoverPresentationController?.sourceRect = CGRect(x: screen.view.bounds.midX, y: screen.view.bounds.maxY - 60, width: 1, height: 1)
                screen.topmost.present(share, animated: true) { self.done() }
            }
        }
    }

    func failed(_ url: URL?, in screen: Browser) {
        done()
        let alert = UIAlertController(title: "Couldn't open this", message: "The CRM didn't send it. Check your connection and try again.",
                                      preferredStyle: .alert)
        if let url, ["http", "https"].contains(url.scheme ?? "") {
            alert.addAction(UIAlertAction(title: "Open in Safari", style: .default) { _ in UIApplication.shared.open(url) })
        }
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        screen.topmost.present(alert, animated: true)
    }

    // MARK: "Opening file" while it loads

    func busy(_ text: String, in screen: Browser) {
        guard pill == nil else { return }
        let new = BusyPill(text) { [weak self] in self?.cancel() }
        pill = new
        // Most files are there in a moment; only say something when it takes longer.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self, weak screen] in
            guard let self, self.pill === new, let window = screen?.view.window else { return }
            new.appear(in: window)
        }
    }

    func done() {
        guard jobs.isEmpty else { return }
        pill?.leave()
        pill = nil
    }

    private func cancel() {
        for job in jobs.values { job.download.cancel { _ in } }
        jobs = [:]
        done()
    }

    // MARK: Print and PDF

    /// The page itself, as window.print() does in a browser.
    func print(_ web: WKWebView, title: String?, in screen: UIViewController) {
        let info = UIPrintInfo.printInfo()
        info.jobName = title?.isEmpty == false ? title! : "CRM"
        info.outputType = .general
        let printing = UIPrintInteractionController.shared
        printing.printInfo = info
        printing.printFormatter = web.viewPrintFormatter()
        printing.present(from: CGRect(x: screen.view.bounds.midX, y: 60, width: 1, height: 1), in: screen.view, animated: true)
    }

    /// One email (the page hands over its HTML) as an A4 PDF in the viewer, ready to share, save or print.
    func pdf(html: String, title: String, in screen: Browser) {
        busy("Making the PDF", in: screen)
        let paper = Paper(html: html, title: title, in: screen.view) { [weak self, weak screen] file in
            guard let self else { return }
            self.paper = nil
            if let file { self.show(file, in: screen) } else if let screen { self.failed(nil, in: screen) } else { self.done() }
        }
        self.paper = paper
    }

    /// A new empty folder per file, so the viewer can show the file under its real name.
    static func place(_ name: String) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("files", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
        let clean = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r")).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return folder.appendingPathComponent(clean.isEmpty ? "file" : String(clean.suffix(120)))
    }

    /// Customers' files do not stay on the phone.
    static func clear() {
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("files", isDirectory: true))
    }
}

extension Files: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping @MainActor (URL?) -> Void) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        // An error page, or the login page where a file should be.
        let page = response.mimeType?.lowercased() == "text/html" && ["http", "https"].contains(response.url?.scheme ?? "")
        guard status < 400, !page, let file = Files.place(suggestedFilename) else { return completionHandler(nil) }
        jobs[ObjectIdentifier(download)]?.file = file
        completionHandler(file)
    }

    func downloadDidFinish(_ download: WKDownload) {
        let job = jobs.removeValue(forKey: ObjectIdentifier(download))
        if let file = job?.file { show(file, in: job?.screen) } else { done() }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let job = jobs.removeValue(forKey: ObjectIdentifier(download)), let screen = job.screen else { return done() }
        failed(job.source, in: screen)
    }
}

extension Files: QLPreviewControllerDataSource, QLPreviewControllerDelegate {
    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { shown == nil ? 0 : 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        (shown ?? FileManager.default.temporaryDirectory) as NSURL
    }
    func previewControllerDidDismiss(_ controller: QLPreviewController) {
        if let shown { try? FileManager.default.removeItem(at: shown.deletingLastPathComponent()) }
        shown = nil
    }
}

/// Lays an email out on A4 pages. The web view is hidden behind the page and runs no scripts.
@MainActor
private final class Paper: NSObject, WKNavigationDelegate {
    private let web: WKWebView
    private let title: String
    private var finish: ((URL?) -> Void)?

    init(html: String, title: String, in view: UIView, finish: @escaping (URL?) -> Void) {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 794, height: 1123), configuration: config)
        self.title = title
        self.finish = finish
        super.init()
        web.navigationDelegate = self
        web.isHidden = true
        view.insertSubview(web, at: 0)
        web.loadHTMLString(html, baseURL: Config.start)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.draw() }    // one slow picture must not hold it up
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { draw() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { end(nil) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { end(nil) }

    private func draw() {
        guard finish != nil else { return }
        let sheet = A4()
        sheet.addPrintFormatter(web.viewPrintFormatter(), startingAtPageAt: 0)
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, sheet.paperRect, [kCGPDFContextTitle as String: title])
        let pages = sheet.numberOfPages
        sheet.prepare(forDrawingPages: NSRange(location: 0, length: pages))
        for page in 0..<pages {
            UIGraphicsBeginPDFPage()
            sheet.drawPage(at: page, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()
        guard pages > 0, let file = Files.place(String(title.prefix(80)) + ".pdf"), data.write(to: file, atomically: true) else { return end(nil) }
        end(file)
    }

    private func end(_ file: URL?) {
        guard let finish else { return }
        self.finish = nil
        web.removeFromSuperview()
        finish(file)
    }

    private final class A4: UIPrintPageRenderer {
        override var paperRect: CGRect { CGRect(x: 0, y: 0, width: 595.2, height: 841.8) }
        override var printableRect: CGRect { paperRect.insetBy(dx: 28, dy: 34) }
    }
}

/// "Opening file" with a cross, at the bottom of the screen.
private final class BusyPill: UIVisualEffectView {
    init(_ text: String, cancel: @escaping () -> Void) {
        super.init(effect: UIBlurEffect(style: .systemThickMaterial))
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .subheadline)
        let cross = UIButton(type: .close, primaryAction: UIAction { _ in cancel() })
        cross.accessibilityLabel = "Cancel"
        let row = UIStackView(arrangedSubviews: [spinner, label, cross])
        row.spacing = 10
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
        ])
        layer.cornerRadius = 23
        clipsToBounds = true
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func appear(in window: UIWindow) {
        guard superview == nil else { return }
        window.addSubview(self)
        NSLayoutConstraint.activate([
            centerXAnchor.constraint(equalTo: window.centerXAnchor),
            bottomAnchor.constraint(equalTo: window.safeAreaLayoutGuide.bottomAnchor, constant: -84),
        ])
        alpha = 0
        UIView.animate(withDuration: 0.2) { self.alpha = 1 }
    }

    func leave() { UIView.animate(withDuration: 0.15, animations: { self.alpha = 0 }, completion: { _ in self.removeFromSuperview() }) }
}
