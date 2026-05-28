import UIKit
import Messages
import PinlineCore

/// iMessage extension: lets two players exchange Pinline turns inside a conversation.
///
/// Match payload is encoded into `MSSession`-bound URL query string. When the
/// recipient opens the bubble in iMessage, we decode the Match and present a
/// compact "Take your turn" UI which launches the full app on tap.
final class MessagesViewController: MSMessagesAppViewController {

    private let payloadKey = "pinline_match"
    private var currentMatch: Match?

    override func willBecomeActive(with conversation: MSConversation) {
        super.willBecomeActive(with: conversation)
        decodeMatchIfNeeded(from: conversation.selectedMessage)
        presentLandingUI(presentationStyle: presentationStyle)
    }

    override func didReceive(_ message: MSMessage, conversation: MSConversation) {
        decodeMatchIfNeeded(from: message)
        presentLandingUI(presentationStyle: presentationStyle)
    }

    // MARK: - UI

    private func presentLandingUI(presentationStyle: MSMessagesAppPresentationStyle) {
        // Tear down old children.
        children.forEach {
            $0.willMove(toParent: nil)
            $0.view.removeFromSuperview()
            $0.removeFromParent()
        }
        // Check for a pending outgoing turn the host app finished. If
        // present, the landing UI shows a "Send turn" CTA that hands
        // back to `handle(action: .sendPendingTurn(match))`.
        let pending = IMessageMatchBridge.loadPendingTurn()
        let vc = MessagesLandingViewController(
            match: currentMatch,
            pendingTurn: pending
        ) { [weak self] action in
            self?.handle(action: action)
        }
        addChild(vc)
        vc.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(vc.view)
        NSLayoutConstraint.activate([
            vc.view.topAnchor.constraint(equalTo: view.topAnchor),
            vc.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            vc.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            vc.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        vc.didMove(toParent: self)
    }

    // MARK: - Actions

    private func handle(action: MessagesLandingViewController.Action) {
        switch action {
        case .createMatch(let format, let targetMode):
            // iMessage hands us a privacy-preserving UUID for the participant,
            // not a real display name. Earlier we showed the first 6 hex chars
            // of that UUID ("98DC89") which is unreadable. Use the same "You"
            // / "Challenger" labels the in-app pass-and-play flow uses — the
            // recipient sees themselves as "You" when they open the bubble,
            // and the sender as "Challenger".
            let me  = Player(id: UUID().uuidString, displayName: "You",
                             bowColorHex: "C03030")
            let opp = Player(id: UUID().uuidString, displayName: "Challenger",
                             bowColorHex: "2E63C8")
            // Encode the sender's chosen target mode (Olympic / 3D Animals)
            // into the shared Match payload so both clients render the same
            // targets when they open the bubble.
            let match = Match(format: format, player1: me, player2: opp,
                              targetMode: targetMode)
            let caption: String
            switch targetMode {
            case .olympic:
                caption = "New Pinline match — \(format.displayName) · Olympic"
            case .animalsOnly:
                caption = "New Pinline match — \(format.displayName) · 3D Animals"
            }
            sendMatch(match, caption: caption)
        case .openApp:
            // Open the host app with the current match payload encoded in
            // the URL so the app routes directly to .game(match). Without
            // the payload the app just opens to the main menu and the
            // user has no way to resume the specific match they tapped on.
            let url: URL = {
                if let match = currentMatch,
                   let data = try? JSONEncoder().encode(match) {
                    let payload = data.base64EncodedString()
                    var comps = URLComponents()
                    comps.scheme = "pinline"
                    comps.host = "match"
                    comps.queryItems = [URLQueryItem(name: "payload", value: payload)]
                    return comps.url ?? URL(string: "pinline://open")!
                }
                return URL(string: "pinline://open")!
            }()
            extensionContext?.open(url, completionHandler: nil)
        case .sendPendingTurn(let match):
            // The main app finished a turn locally and stashed the updated
            // Match into App Group shared storage. Now we send it back to
            // the conversation as a new bubble + clear the pending payload.
            sendMatch(match, caption: "Pinline turn — your shot next")
            IMessageMatchBridge.clearPendingTurn()
        }
    }

    private func sendMatch(_ match: Match, caption: String) {
        guard let conversation = activeConversation else { return }
        let message = MSMessage(session: conversation.selectedMessage?.session ?? MSSession())
        message.summaryText = caption

        // Encode the match into the URL.
        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: payloadKey, value: encodeMatchToBase64(match))]
        message.url = components.url

        // Layout
        let layout = MSMessageTemplateLayout()
        layout.image = MessageImageBuilder.image(for: match)
        layout.caption = "Pinline · \(match.format.displayName)"
        layout.subcaption = "\(match.player1.displayName) \(match.score(for: .one)) — \(match.score(for: .two)) \(match.player2.displayName)"
        layout.trailingCaption = "End \(match.endIndex + 1)/\(match.format.endsCount)"
        message.layout = layout

        conversation.insert(message) { _ in }
    }

    // MARK: - Serialization

    private func decodeMatchIfNeeded(from message: MSMessage?) {
        guard
            let url = message?.url,
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let item = components.queryItems?.first(where: { $0.name == payloadKey }),
            let encoded = item.value,
            let data = Data(base64Encoded: encoded)
        else {
            currentMatch = nil
            return
        }
        currentMatch = try? JSONDecoder().decode(Match.self, from: data)
    }

    private func encodeMatchToBase64(_ match: Match) -> String {
        (try? JSONEncoder().encode(match).base64EncodedString()) ?? ""
    }
}
