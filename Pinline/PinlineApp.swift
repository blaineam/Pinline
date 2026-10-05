import SwiftUI
import PinlineCore
import MillerKit

@main
struct PinlineApp: App {

    @StateObject private var session = GameSession()
    @StateObject private var audio = AudioManager()
    @StateObject private var haptics = HapticsManager()
    @StateObject private var units = UnitsPreference()
    // .game gates: 5 launches / 2 days / 5 completed matches.
    @StateObject private var rating = RatingManager(gates: .game)
    /// Scene-phase gate for Game Center turn events: while the app isn't
    /// active, turn events are queued (never starting SceneKit replays or
    /// audio from the background) and flushed on the next activation.
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(session)
                .environmentObject(session.ageGate)
                .environmentObject(audio)
                .environmentObject(haptics)
                .environmentObject(units)
                .environmentObject(rating)
                .task { rating.recordLaunch() }
                .preferredColorScheme(.dark)
                .task {
                    MainThreadWatchdog.start()
                    await session.bootstrap()
                    audio.startAmbient()
                }
                // Handle deep links from the iMessage extension. The
                // bubble's "Take my turn" button calls
                // `extensionContext?.open(URL(string: "pinline://match?payload=<base64>"))`
                // which lands here. We decode the base64-encoded Match
                // from the URL and route to .game(match) with iMessage
                // origin so GameView's post-arrow flow bounces back to
                // Messages.
                .onOpenURL { url in
                    handleDeepLink(url)
                }
                // Open the turn-event gate only while ACTIVE. `.inactive`
                // and `.background` both defer Game Center turn handling
                // so replay animations / SceneKit transactions / SFX
                // never start without foreground GPU access (the
                // background-replay crash).
                .onChange(of: scenePhase) { _, newPhase in
                    session.setScenePhaseActive(newPhase == .active)
                }
        }
    }

    private func handleDeepLink(_ url: URL) {
        guard let match = DeepLink.match(from: url) else { return }
        session.enterIMessageMatch(match)
    }
}
