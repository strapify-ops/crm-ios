import Intents
import UserNotifications

/// Shows a CRM push like a chat message: the store's logo (Strapify, CAEL, ...) as the round
/// picture in place of the CRM icon, which iOS then draws small in its corner.
///
/// The server sends `store_logo` (a path to a square picture on crm.strapify.com.au),
/// `subtitle` (the store name) and, apart from the one-line title, `sender` and `preview`.
/// Needs the Communication Notifications capability on the app (App/CRM.entitlements) and
/// INSendMessageIntent in the app's NSUserActivityTypes. If anything fails, the notification is
/// shown as the server sent it.
final class NotificationService: UNNotificationServiceExtension {
    private let lock = NSLock()
    private var handler: ((UNNotificationContent) -> Void)?
    private var original: UNNotificationContent?
    private var task: URLSessionDataTask?

    private static let origin = "https://crm.strapify.com.au"

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        handler = contentHandler
        original = request.content

        guard let path = request.content.userInfo["store_logo"] as? String,
              let url = URL(string: path, relativeTo: URL(string: Self.origin))?.absoluteURL else {
            return deliver(request.content)
        }
        task = URLSession.shared.dataTask(with: url) { [weak self] data, response, _ in
            guard let self else { return }
            guard let data, !data.isEmpty, (response as? HTTPURLResponse)?.statusCode == 200 else {
                return self.deliver(request.content)
            }
            self.deliver(StoreMessage.styled(request.content, logo: data) ?? request.content)
        }
        task?.resume()
    }

    /// Called by the system just before the extension runs out of time.
    override func serviceExtensionTimeWillExpire() {
        task?.cancel()
        if let original { deliver(original) }
    }

    /// Hands the notification over once, whichever of the two callers gets here first.
    private func deliver(_ content: UNNotificationContent) {
        lock.lock()
        let handler = self.handler
        self.handler = nil
        lock.unlock()
        handler?(content)
    }
}

enum StoreMessage {
    /// The same notification as a message from `sender`, with the logo as the sender's picture.
    static func styled(_ content: UNNotificationContent, logo: Data) -> UNNotificationContent? {
        let info = content.userInfo
        let name = (info["sender"] as? String) ?? content.title
        let text = (info["preview"] as? String) ?? content.body
        guard !name.isEmpty, let base = content.mutableCopy() as? UNMutableNotificationContent else { return nil }
        base.title = name
        base.body = text

        let thread = content.threadIdentifier.isEmpty ? UUID().uuidString : content.threadIdentifier
        let sender = INPerson(personHandle: INPersonHandle(value: thread, type: .unknown),
                              nameComponents: nil, displayName: name, image: INImage(imageData: logo),
                              contactIdentifier: nil, customIdentifier: thread)
        let intent = INSendMessageIntent(recipients: nil, outgoingMessageType: .outgoingMessageText,
                                         content: text, speakableGroupName: nil,
                                         conversationIdentifier: thread, serviceName: nil,
                                         sender: sender, attachments: nil)
        intent.setImage(INImage(imageData: logo), forParameterNamed: \.sender)
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .incoming
        interaction.donate(completion: nil)
        return try? base.updating(from: intent)
    }
}
