import MillerSuite
import SwiftUI
import GameKit
import PinlineCore
import MillerKit

struct ResultsView: View {

    @EnvironmentObject private var session: GameSession
    @EnvironmentObject private var audio: AudioManager
    @EnvironmentObject private var rating: RatingManager
    let match: Match

    @State private var didAppear = false

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            Text(headline)
                .accessibilityIdentifier("results.headline")
                .font(.system(size: 38, weight: .black, design: .rounded))
                .multilineTextAlignment(.center)
                .foregroundStyle(LinearGradient(colors: [.yellow, .orange], startPoint: .top, endPoint: .bottom))
                .shadow(color: .orange.opacity(0.4), radius: 18)

            if match.isSolo {
                // Solo summary: one score column + personal-best line.
                // `.player1Won` just means "round complete" here — no
                // WINNER badge, the comparison is against your own best.
                VStack(spacing: 10) {
                    ScoreColumn(player: match.player1, score: match.score(for: .one), isWinner: false)
                        .accessibilityIdentifier("results.score.p1")
                    if let solo = session.lastSoloResult {
                        if solo.isNewBest {
                            Text("NEW PERSONAL BEST")
                                .accessibilityIdentifier("results.newBest")
                                .font(.system(size: 11, weight: .heavy, design: .rounded))
                                .tracking(2.5)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 4)
                                .foregroundStyle(.black)
                                .background(Color.yellow)
                                .clipShape(Capsule())
                        } else {
                            Text("Personal best: \(solo.best)")
                                .accessibilityIdentifier("results.soloBest")
                                .font(.subheadline.bold())
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    }
                    // Jump to the universal solo board this round just
                    // posted to. Only shown when the score actually went
                    // up (signed in + eligible target mode) so the sheet
                    // never opens on a board the round isn't on.
                    if session.gameCenter.isAuthenticated,
                       SoloLeaderboard.submission(for: match) != nil {
                        Button {
                            showSoloLeaderboard()
                        } label: {
                            Label("View Leaderboard", systemImage: "list.number")
                                .font(.subheadline.bold())
                        }
                        .buttonStyle(.bordered)
                        .tint(.yellow)
                    }
                }
            } else {
                HStack(spacing: 40) {
                    ScoreColumn(player: match.player1, score: match.score(for: .one), isWinner: match.outcome == .player1Won)
                        .accessibilityIdentifier("results.score.p1")
                    ScoreColumn(player: match.player2, score: match.score(for: .two), isWinner: match.outcome == .player2Won)
                        .accessibilityIdentifier("results.score.p2")
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("ENDS")
                    .font(.caption2.bold())
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.horizontal)
                Text("Each end is a group of \(match.format.arrowsPerEnd) arrows. \(match.format.endsCount) ends per match.")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.horizontal)
                    .padding(.bottom, 2)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(0..<match.format.endsCount, id: \.self) { end in
                        EndRow(match: match, end: end)
                            .accessibilityIdentifier("results.endRow.\(end)")
                    }
                }
                .padding(.horizontal)
            }
            .frame(maxHeight: 200)

            ScoringLegend()
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("results.legend")

            Spacer()

            VStack(spacing: 12) {
                Button {
                    // Defer the route change one runloop tick so SwiftUI
                    // can render the button's tap-highlight feedback BEFORE
                    // the heavy GameView mount work (ArcheryScene init,
                    // ShotEngine setup, SCNView creation) blocks the main
                    // thread. Without this defer, the tap "feels frozen"
                    // because UIKit hasn't drawn the tap state yet by the
                    // time we start ~hundreds of ms of compose work.
                    let captured = match
                    // Music was paused at match end (to keep the
                    // procedural loop scheduler from contending with
                    // ResultsView compose). Restart it for the new match.
                    audio.startAmbient()
                    DispatchQueue.main.async {
                        session.rematch(from: captured)
                    }
                } label: {
                    Label(match.isSolo ? "Shoot again" : "Rematch",
                          systemImage: "arrow.triangle.2.circlepath")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("results.rematch")

                Button("Main menu") {
                    // Same deferred pattern as Rematch — let the button
                    // tap render before SwiftUI re-evaluates MainMenuView.
                    // Restart the ambient music (paused at match end).
                    audio.startAmbient()
                    DispatchQueue.main.async {
                        session.returnToMenu()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityIdentifier("results.mainMenu")
            }
            .padding(.horizontal, 32)
            Spacer().frame(height: 24)
        }
        // iPad cap — the score columns + per-end strip + rematch buttons read
        // as a centred panel instead of stretching the full iPad width.
        .iPadCenteredColumn(width: iPadAdapt.wideContentWidth)
        .onAppear {
            guard !didAppear else { return }
            didAppear = true
            // Reaching results means a match was shot through to the end.
            rating.recordSignificantAction()
            PlansOffer.center.finishedSomething()
        }
        .requestReviewAfterSuccess(rating, when: didAppear && PlansOffer.center.mayAskForReview)
    }

    /// Open the system Game Center sheet focused on the universal solo
    /// board. iOS 18+: `GKAccessPoint.trigger(leaderboardID:)` — the modern
    /// replacement for GKGameCenterViewController; the system owns
    /// presentation and dismissal. iOS 17 fallback: present the classic
    /// GC view controller modally (same pattern as LeaderboardView).
    private func showSoloLeaderboard() {
        if #available(iOS 18.0, *) {
            GKAccessPoint.shared.trigger(
                leaderboardID: SoloLeaderboard.boardID,
                playerScope: .global,
                timeScope: .allTime
            ) {}
        } else {
            let gcVC = GKGameCenterViewController(
                leaderboardID: SoloLeaderboard.boardID,
                playerScope: .global,
                timeScope: .allTime
            )
            gcVC.gameCenterDelegate = SoloLeaderboardDismisser.shared
            UIApplication.shared.firstKeyWindow?.rootViewController?
                .present(gcVC, animated: true)
        }
    }

    private var headline: String {
        // Solo rounds have no winner — the headline is a completion call,
        // and the personal-best line below the score carries the stakes.
        if match.isSolo { return String(localized: "Round complete!") }
        // Use "won!" so "You won!" / "Challenger won!" / "Alice won!" all read
        // naturally. "X wins" with a singular subject is fine ("Challenger
        // wins") but breaks for "You wins".
        switch match.outcome {
        case .player1Won: return Player.winHeadline(for: match.player1)
        case .player2Won: return Player.winHeadline(for: match.player2)
        case .tiedAwaitingShootOff: return String(localized: "Sudden death!")
        case .inProgress: return String(localized: "Match suspended")
        }
    }
}

private struct ScoreColumn: View {
    let player: Player
    let score: Int
    let isWinner: Bool

    /// Player's chosen fletching colour — the same swatch the cock-
    /// vane on their arrow renders in, so the results panel
    /// matches what they saw flying through the air all match.
    private var playerTint: Color {
        FletchingColor(rawValue: player.fletchingColorRaw)?.swiftUIColor ?? .white
    }

    var body: some View {
        VStack(spacing: 4) {
            // Avatar + name + score always render in the player's
            // chosen colour. Winner indicator is a separate badge,
            // not a foreground swap on the score.
            Image(systemName: player.avatarSymbol)
                .font(.title)
                .foregroundStyle(playerTint)
                .shadow(color: playerTint.opacity(0.5), radius: 6)
            Text(player.localizedDisplayName)
                .font(.caption.bold())
                .foregroundStyle(playerTint)
            Text("\(score)")
                .font(.system(size: 44, weight: .black, design: .rounded))
                .foregroundStyle(playerTint)
                .shadow(color: isWinner ? .yellow.opacity(0.55) : .clear, radius: 14)
            if isWinner {
                Text("WINNER")
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .tracking(2.5)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .foregroundStyle(.black)
                    .background(Color.yellow)
                    .clipShape(Capsule())
                    .padding(.top, 2)
            }
        }
        // One element per column: label = name (+ WINNER), value = score.
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(score)")
    }
}

private struct EndRow: View {
    let match: Match
    let end: Int
    var body: some View {
        let p1Arrows = arrows(for: .one)
        let p2Arrows = arrows(for: .two)
        HStack {
            // minWidth + fixedSize: "第1エンド" (ja) is wider than the English
            // column and wrapped onto two lines at a fixed 54 pt.
            Text("End \(end + 1)").font(.caption.monospaced())
                .lineLimit(1).fixedSize()
                .frame(minWidth: 54, alignment: .leading)
            HStack(spacing: 4) {
                ForEach(p1Arrows.indices, id: \.self) { i in
                    Text("\(p1Arrows[i])").font(.caption2.monospaced())
                        .frame(width: 18, height: 18)
                        .background(ringColor(for: p1Arrows[i]))
                        .clipShape(Circle())
                }
            }
            Spacer()
            HStack(spacing: 4) {
                ForEach(p2Arrows.indices, id: \.self) { i in
                    Text("\(p2Arrows[i])").font(.caption2.monospaced())
                        .frame(width: 18, height: 18)
                        .background(ringColor(for: p2Arrows[i]))
                        .clipShape(Circle())
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func arrows(for slot: PlayerSlot) -> [Int] {
        let shots = match.shotsByPlayer[slot] ?? []
        return shots
            .filter { $0.endIndex == end }
            .sorted { $0.arrowIndex < $1.arrowIndex }
            .map(\.score)
    }

    private func ringColor(for score: Int) -> Color {
        switch score {
        case 11, 10: return .yellow
        case 9, 8: return .red
        case 7, 6: return .blue
        case 5, 4, 3: return .black.opacity(0.5)
        case 2, 1: return .white.opacity(0.4)
        default: return .gray.opacity(0.4)
        }
    }
}

/// Tiny key explaining the colour-coded score chips above. Without this, the
/// per-end coloured pills in EndRow are just numbers on coloured dots — the
/// user has no way to map "yellow = 10 or 11" without prior archery knowledge.
private struct ScoringLegend: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SCORING")
                .font(.caption2.bold())
                .foregroundStyle(.white.opacity(0.6))
            HStack(spacing: 10) {
                legendChip(label: "10–11", color: .yellow)
                legendChip(label: "8–9",   color: .red)
                legendChip(label: "6–7",   color: .blue)
                legendChip(label: "3–5",   color: .black.opacity(0.5))
                legendChip(label: "1–2",   color: .white.opacity(0.4))
            }
            Text("Higher score = closer to the bullseye. An X (11) only counts as 10 unless tiebreaking.")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(.horizontal)
    }

    private func legendChip(label: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 12, height: 12)
            Text(label)
                .font(.caption2.monospaced())
                .foregroundStyle(.white.opacity(0.75))
        }
    }
}

/// Dismissal delegate for the iOS 17 fallback presentation of the solo
/// leaderboard (`GKGameCenterViewController` needs an explicit delegate or
/// its Done button does nothing). Singleton because the delegate property
/// on the GC view controller is weak — something has to own the reference
/// for the lifetime of the sheet.
private final class SoloLeaderboardDismisser: NSObject, GKGameCenterControllerDelegate {
    static let shared = SoloLeaderboardDismisser()
    func gameCenterViewControllerDidFinish(_ gc: GKGameCenterViewController) {
        gc.presentingViewController?.dismiss(animated: true)
    }
}
