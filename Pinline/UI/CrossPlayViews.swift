import SwiftUI
import TetherKit
import PinlineCore

private let lime = Color(red: 0.78, green: 0.95, blue: 0.20)   // Pinline's peep-sight green accent
private let cardFill = Color.white.opacity(0.07)

/// "Play with friends": the iOS host opens a Tether lobby, shares a link/QR and a
/// friend on any device (iOS or a browser, e.g. Android) joins for a live
/// turn-based match. A friend who has the app can also join with the code.
/// Game Center and iMessage play are separate and untouched.
struct CrossPlayLobbyScreen: View {
    let format: MatchFormat
    @EnvironmentObject private var session: GameSession
    @EnvironmentObject private var haptics: HapticsManager

    @State private var mode: Mode = .choose
    @State private var busy = false
    @State private var code = ""

    enum Mode { case choose, host, guest }

    var body: some View {
        VStack(spacing: 14) {
            header
            ScrollView {
                VStack(spacing: 18) {
                    Text("Friends on any phone or computer can join from a browser. No app needed.")
                        .font(.footnote).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center)
                        .accessibilityIdentifier("crossplay.explainer")
                    if let cp = session.crossPlay {
                        switch mode {
                        case .choose: choose
                        case .host: host(cp)
                        case .guest: guest(cp)
                        }
                        status(cp)
                    }
                }
                .padding(.horizontal, 28).padding(.bottom, 28)
                .frame(maxWidth: 520)
            }
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity)
    }

    private var header: some View {
        ZStack {
            Text("Play with friends")
                .font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                .accessibilityIdentifier("crossplay.title")
            HStack {
                Button {
                    haptics.uiSelect()
                    DispatchQueue.main.async { session.returnToMenu() }
                } label: {
                    Image(systemName: "chevron.left").font(.title3.weight(.bold)).foregroundStyle(.white.opacity(0.7))
                        .frame(width: 44, height: 44)
                }
                .accessibilityIdentifier("crossplay.back")
                Spacer()
            }.padding(.horizontal, 12)
        }
    }

    // MARK: choose

    private var choose: some View {
        VStack(spacing: 12) {
            bigButton("Create invite", "link", filled: true, id: "crossplay.create") {
                mode = .host
                Task {
                    busy = true
                    _ = await session.crossPlay?.lobby.createLobby()
                    busy = false
                }
            }
            bigButton("Join with a code", "keyboard", filled: false, id: "crossplay.joinMode") { mode = .guest }
            Text("Online play needs an internet connection. Everything else works offline.")
                .font(.caption).foregroundStyle(.white.opacity(0.5)).multilineTextAlignment(.center)
        }
    }

    // MARK: host

    @ViewBuilder
    private func host(_ cp: CrossPlaySession) -> some View {
        let lobby = cp.lobby
        VStack(spacing: 14) {
            if let url = cp.inviteURL, let c = lobby.code {
                if let img = Lobby.qrImage(for: url.absoluteString) {
                    Image(decorative: img, scale: 1).interpolation(.none).resizable().scaledToFit()
                        .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .frame(width: 190, height: 190)
                        .accessibilityLabel("Invite QR code")
                }
                Text(c).font(.system(size: 36, weight: .heavy, design: .monospaced)).kerning(6)
                    .foregroundStyle(.white).accessibilityIdentifier("crossplay.code")
                ShareLink(item: url, message: Text("Join my Pinline match!")) {
                    Label("Share invite link", systemImage: "square.and.arrow.up")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardFill))
                        .foregroundStyle(.white)
                }
                .accessibilityIdentifier("crossplay.share")
                let friend = lobby.peers.first { $0.id != lobby.myId }
                if let friend {
                    Label("\(friend.name) joined", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.bold)).foregroundStyle(lime)
                        .accessibilityIdentifier("crossplay.joined")
                } else {
                    Label("Waiting for your friend…", systemImage: "hourglass")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.65))
                        .accessibilityIdentifier("crossplay.waiting")
                }
                let ready = friend != nil && lobby.isConnected
                Button {
                    haptics.uiSelect()
                    session.startCrossPlayMatch(format: format)
                } label: {
                    Label("Start match", systemImage: "scope")
                        .font(.system(size: 18, weight: .heavy, design: .rounded))
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(lime.opacity(ready ? 1 : 0.35)))
                        .foregroundStyle(.black)
                }
                .disabled(!ready)
                .accessibilityIdentifier("crossplay.start")
            } else if busy || lobby.lastError == nil {
                ProgressView().tint(lime)
                Text("Creating invite…").font(.subheadline).foregroundStyle(.white.opacity(0.65))
            } else {
                bigButton("Try again", "arrow.clockwise", filled: false, id: "crossplay.retry") {
                    Task { busy = true; _ = await lobby.createLobby(); busy = false }
                }
            }
        }
    }

    // MARK: guest (friend with the app)

    @ViewBuilder
    private func guest(_ cp: CrossPlaySession) -> some View {
        let lobby = cp.lobby
        VStack(spacing: 14) {
            if lobby.isConnected {
                Label("Waiting for the host to start…", systemImage: "hourglass")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.7))
                    .accessibilityIdentifier("crossplay.guestWaiting")
            } else {
                TextField("CODE", text: $code)
                    .textFieldStyle(.plain).multilineTextAlignment(.center)
                    .font(.system(size: 34, weight: .heavy, design: .monospaced)).kerning(6)
                    .autocorrectionDisabled().textInputAutocapitalization(.characters)
                    .foregroundStyle(.white)
                    .padding(.vertical, 14)
                    .background(cardFill, in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityIdentifier("crossplay.codeField")
                bigButton("Join", "arrow.right.circle.fill", filled: true, id: "crossplay.join") {
                    Task { busy = true; _ = await lobby.join(code: code); busy = false }
                }
                .disabled(busy || RelayClient.normalize(code: code).count < 4)
            }
        }
    }

    // MARK: errors

    @ViewBuilder
    private func status(_ cp: CrossPlaySession) -> some View {
        VStack(spacing: 6) {
            if let err = cp.lobby.lastError {
                Label(LocalizedStringKey(err), systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.red.opacity(0.9))
                    .multilineTextAlignment(.center).accessibilityIdentifier("crossplay.error")
                Text("Solo, pass-and-play and Game Center still work.")
                    .font(.caption).foregroundStyle(.white.opacity(0.5))
            }
            if let n = cp.notice {
                Label(CrossPlayText.notice(n), systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.red.opacity(0.9))
                    .multilineTextAlignment(.center)
            }
            if !cp.lobby.isConnected, case .reconnecting = cp.lobby.state {
                Label("Reconnecting…", systemImage: "wifi.exclamationmark")
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    private func bigButton(_ title: LocalizedStringKey, _ icon: String, filled: Bool, id: String,
                           action: @escaping () -> Void) -> some View {
        Button(action: { haptics.uiSelect(); action() }) {
            Label(title, systemImage: icon)
                .font(.system(size: 18, weight: .heavy, design: .rounded))
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(filled ? lime : cardFill))
                .foregroundStyle(filled ? Color.black : Color.white)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

enum CrossPlayText {
    static func notice(_ n: CrossPlaySession.Notice) -> LocalizedStringKey {
        switch n {
        case .opponentLeft: return "Your opponent left the match."
        case .connectionLost: return "Connection lost."
        case .rejected: return "A shot couldn't be verified, so the match can't continue."
        case .wrongGame: return "That invite is for a different game."
        case .animalsBlocked:
            return "This match uses 3D animal targets, which aren't available on this device. Ask your opponent for an Olympic match instead."
        }
    }
}

/// In-match status for cross-play: a slim "who is shooting" pill, and a
/// blocking card when the connection or the opponent drops (or a shot fails
/// verification). Leaving always works and returns to the offline-capable menu.
struct CrossPlayStatusOverlay: View {
    @ObservedObject var cp: CrossPlaySession
    let opponentName: String
    let myTurn: Bool
    let onLeave: () -> Void

    var body: some View {
        ZStack {
            if cp.notice == .rejected {
                card(icon: "exclamationmark.shield.fill", title: "SHOT NOT VERIFIED",
                     detail: CrossPlayText.notice(.rejected), tint: .red)
            } else if !cp.isOnline {
                let reconnecting: Bool = { if case .reconnecting = cp.lobby.state { return true }; return false }()
                card(icon: "wifi.exclamationmark",
                     title: reconnecting ? "RECONNECTING…" : "CONNECTION LOST",
                     detail: reconnecting ? "Hold on, we'll pick the match back up." : "Leave the match and try again from the menu.",
                     tint: lime)
            } else if !cp.opponentPresent {
                card(icon: "person.fill.xmark", title: "OPPONENT DISCONNECTED",
                     detail: "\(opponentName) can rejoin from the same link. Waiting…", tint: lime)
            } else if !myTurn {
                VStack {
                    Spacer()
                    Label("\(opponentName) is shooting…", systemImage: "hourglass")
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .background(Color.black.opacity(0.7), in: Capsule())
                        .overlay(Capsule().stroke(lime.opacity(0.6), lineWidth: 1))
                        .padding(.bottom, 36)
                        .accessibilityIdentifier("crossplay.opponentShooting")
                }
                .allowsHitTesting(false)
            }
        }
    }

    private func card(icon: String, title: LocalizedStringKey, detail: LocalizedStringKey, tint: Color) -> some View {
        ZStack {
            Color.black.opacity(0.82).ignoresSafeArea()
            VStack(spacing: 22) {
                Image(systemName: icon).font(.system(size: 56, weight: .bold)).foregroundStyle(tint)
                Text(title).font(.system(size: 13, weight: .heavy, design: .rounded)).tracking(4)
                    .foregroundStyle(.white.opacity(0.75)).accessibilityIdentifier("crossplay.statusTitle")
                Text(detail).font(.callout).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Button(action: onLeave) {
                    Label("Leave match", systemImage: "chevron.left")
                        .font(.system(size: 16, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                        .padding(.horizontal, 28).padding(.vertical, 14)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
                }
                .accessibilityIdentifier("crossplay.leave")
            }
        }
        .transition(.opacity)
    }
}
