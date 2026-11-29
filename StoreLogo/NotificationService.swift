import UserNotifications

/// Adds the store's logo to a CRM push notification before it is shown, so the banner says
/// which store (Strapify, CAEL, ...) a message is about. The server sends `store_logo`
/// (a path under crm.strapify.com.au) and `subtitle` (the store name) with mutable-content.
/// If anything fails the notification is shown as normal, without the logo.
final class NotificationService: UNNotificationServiceExtension {
    private var handler: ((UNNotificationContent) -> Void)?
    private var best: UNMutableNotificationContent?
    private var task: URLSessionDataTask?

    private static let origin = "https://crm.strapify.com.au"

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        handler = contentHandler
        let content = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        best = content

        guard let path = request.content.userInfo["store_logo"] as? String,
              let url = URL(string: path, relativeTo: URL(string: Self.origin))?.absoluteURL else {
            return deliver()
        }

        task = URLSession.shared.dataTask(with: url) { [weak self] data, response, _ in
            defer { self?.deliver() }
            guard let self, let data, !data.isEmpty,
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            let ext = (url.pathExtension.isEmpty ? "png" : url.pathExtension)
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("store-logo-\(UUID().uuidString).\(ext)")
            do {
                try data.write(to: file)
                let attachment = try UNNotificationAttachment(identifier: "store-logo", url: file, options: nil)
                self.best?.attachments = [attachment]
            } catch {
                // No logo: the notification still shows with its text.
            }
        }
        task?.resume()
    }

    /// Called by the system just before the extension runs out of time.
    override func serviceExtensionTimeWillExpire() {
        task?.cancel()
        deliver()
    }

    private func deliver() {
        guard let handler, let best else { return }
        self.handler = nil
        handler(best)
    }
}
