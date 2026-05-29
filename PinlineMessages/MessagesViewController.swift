import UIKit
import SwiftUI
import Messages
import PinlineCore

/// iMessage extension: turn-by-turn 1v1 archery played entirely inside
/// the bubble.
///
/// Flow:
///   1. Recipient taps the Pinline bubble in a conversation
///   2. The extension activates; we read the embedded Match payload and
///      validate it against the App-Group "highest progress seen"
///      record. A deleted+replayed older bubble is silently coerced to
///      the latest cached state (Wise Flyer-style anti-cheat).
///   3. The landing UI shows score + "Take my turn" CTA.
///   4. Tap → we request `.expanded` presentation style and swap to the
///      embedded `InMessageGameView` so the game plays inside Messages
///      with no app-redirect.
///   5. While the game is running we OVERRIDE `willTransition(to:)` so
///      iMessage can't collapse the extension mid-shot (the user
///      pulling the keyboard or tapping the conversation tray would
///      otherwise dismiss the game and reset state).
///   6. On arrow-land the game hands back the updated Match; we
///      `conversation.insert(...)` a fresh bubble and request
///      `.compact` to dismiss the expanded UI cleanly.
final class MessagesViewController: MSMessagesAppViewController {

    private let payloadKey = "pinline_match"
    private var currentMatch: Match?

    // While true, we refuse to compact — see willTransition(to:).
    private var isPlayingTurn = false
    private var landingHostingController: UIViewController?
    private var gameHostingController: UIViewController?

    override func willBecomeActive(with conversation: MSConversation) {
        super.willBecomeActive(with: conversation)
        decodeMatchIfNeeded(from: conversation.selectedMessage)
        presentLandingUI()
    }

    override func didReceive(_ message: MSMessage, conversation: MSConversation) {
        decodeMatchIfNeeded(from: message)
        presentLandingUI()
    }

    /// iMessage tries to compact the extension when the user pulls down
    /// the keyboard, taps the conversation tray, etc. While the game is
    /// in flight we re-request `.expanded` so play doesn't get
    /// interrupted. Once the turn is complete we accept the collapse.
    override func willTransition(to presentationStyle: MSMessagesAppPresentationStyle) {
        super.willTransition(to: presentationStyle)
        if presentationStyle == .compact && isPlayingTurn {
            // Hop one runloop tick — iMessage rejects sync re-requests
            // from inside willTransition.
            DispatchQueue.main.async { [weak self] in
                self?.requestPresentationStyle(.expanded)
            }
        }
    }

    // MARK: - Presentation

    private func presentLandingUI() {
        tearDownChildren()
        // Pull a pending outgoing turn if the host app finished one (still
        // supported as a legacy bridge — most players will play in the
        // bubble now and never trigger this).
        let pending = IMessageMatchBridge.loadPendingTurn()
        let vc = MessagesLandingViewController(
            match: currentMatch,
            pendingTurn: pending
        ) { [weak self] action in
            self?.handle(action: action)
        }
        embedChild(vc)
        landingHostingController = vc
    }

    private func presentGameUI(for match: Match) {
        tearDownChildren()
        isPlayingTurn = true

        // Determine which slot the device-holder is taking this turn for.
        // For iMessage matches without a real GC ID we use the current
        // shooter as the local slot — the bubble's match has currentShooter
        // pre-set to whoever needs to play next.
        let localSlot = match.currentShooter

        let host = UIHostingController(rootView: InMessageGameView(
            match: match,
            localSlot: localSlot,
            onTurnComplete: { [weak self] updatedMatch in
                self?.completeTurn(with: updatedMatch)
            },
            onAbort: { [weak self] in
                self?.cancelTurn()
            }
        ))
        host.view.backgroundColor = UIColor(red: 0.04, green: 0.08, blue: 0.18, alpha: 1)
        embedChild(host)
        gameHostingController = host
    }

    private func embedChild(_ child: UIViewController) {
        addChild(child)
        child.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(child.view)
        NSLayoutConstraint.activate([
            child.view.topAnchor.constraint(equalTo: view.topAnchor),
            child.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            child.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            child.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        child.didMove(toParent: self)
    }

    private func tearDownChildren() {
        children.forEach {
            $0.willMove(toParent: nil)
            $0.view.removeFromSuperview()
            $0.removeFromParent()
        }
        landingHostingController = nil
        gameHostingController = nil
    }

    // MARK: - Actions

    private func handle(action: MessagesLandingViewController.Action) {
        switch action {
        case .createMatch(let format, let targetMode):
            let me  = Player(id: UUID().uuidString, displayName: "You",
                             bowColorHex: "C03030")
            let opp = Player(id: UUID().uuidString, displayName: "Challenger",
                             bowColorHex: "2E63C8")
            let match = Match(format: format, player1: me, player2: opp,
                              targetMode: targetMode)
            // Seed the "highest progress" record so the brand-new bubble's
            // 0-shots state isn't treated as a regression next time we see it.
            IMessageMatchBridge.recordMatchProgress(match)
            let caption: String
            switch targetMode {
            case .olympic:     caption = "New Pinline match — \(format.displayName) · Olympic"
            case .animalsOnly: caption = "New Pinline match — \(format.displayName) · 3D Animals"
            }
            sendMatch(match, caption: caption)

        case .openApp:
            // Now the in-bubble game is the primary play path. The OpenApp
            // action survives only as a fallback for very old bubble
            // payloads where the recipient might still prefer the main app.
            if let match = currentMatch {
                presentGameUI(for: match)
            } else {
                // No match in the bubble — open the host app for "browse
                // recent matches" navigation. The URL handler is wired in
                // PinlineApp.swift.
                extensionContext?.open(URL(string: "pinline://open")!, completionHandler: nil)
            }

        case .takeTurn(let match):
            // Anti-tamper: if a regression is detected (sender deleted a
            // bubble and re-opened an older one), the resolver returns the
            // stored newest snapshot instead of the incoming stale payload.
            let resolved = IMessageMatchBridge.resolveIncomingMatch(match)
            // Expand to the in-bubble game.
            requestPresentationStyle(.expanded)
            presentGameUI(for: resolved)

        case .sendPendingTurn(let match):
            // Legacy path: host app finished a turn and stashed it. We
            // record + send + clear.
            IMessageMatchBridge.recordMatchProgress(match)
            sendMatch(match, caption: "Pinline turn — your shot next")
            IMessageMatchBridge.clearPendingTurn()
        }
    }

    // MARK: - Turn completion / cancellation

    private func completeTurn(with match: Match) {
        // Mark this match's progress as advanced so a future re-open of
        // the older bubble is detected as a regression.
        IMessageMatchBridge.recordMatchProgress(match)
        isPlayingTurn = false

        // Compose the new bubble with the updated payload.
        sendMatch(match, caption: "Pinline turn — your shot next")
        // Update local state to the new match so if the user pops back
        // into the landing UI immediately, they see the new score.
        currentMatch = match
        // Drop back to compact. iMessage will end up showing the new
        // bubble in the conversation.
        DispatchQueue.main.async { [weak self] in
            self?.requestPresentationStyle(.compact)
            self?.presentLandingUI()
        }
    }

    private func cancelTurn() {
        // User tapped the X in the in-bubble game. Drop the playing flag
        // first so willTransition(to: .compact) doesn't bounce us back.
        isPlayingTurn = false
        DispatchQueue.main.async { [weak self] in
            self?.requestPresentationStyle(.compact)
            self?.presentLandingUI()
        }
    }

    // MARK: - Bubble compose / send

    private func sendMatch(_ match: Match, caption: String) {
        guard let conversation = activeConversation else { return }
        let message = MSMessage(session: conversation.selectedMessage?.session ?? MSSession())
        message.summaryText = caption

        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: payloadKey, value: encodeMatchToBase64(match))]
        message.url = components.url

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
        guard let raw = try? JSONDecoder().decode(Match.self, from: data) else {
            currentMatch = nil
            return
        }
        // Validate against the locally-stored highest-progress snapshot.
        // If the incoming payload regressed (sender deleted bubbles to
        // replay), we silently snap to the cached newer state.
        currentMatch = IMessageMatchBridge.resolveIncomingMatch(raw)
    }

    private func encodeMatchToBase64(_ match: Match) -> String {
        (try? JSONEncoder().encode(match).base64EncodedString()) ?? ""
    }
}
