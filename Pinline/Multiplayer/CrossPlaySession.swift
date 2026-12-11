import Foundation
import Observation
import SwiftUI
import TetherKit
import PinlineCore

/// Where the cross-play relay lives and how invite links are built. The base
/// URL is the Worker that also serves the web guest client (`/shooter/`).
enum TetherConfig {
    static let defaultRelay = "https://tether-relay.wemiller.workers.dev"

    static var relayURL: URL {
        let raw = Bundle.main.object(forInfoDictionaryKey: "PinlineTetherRelayURL") as? String
        return URL(string: raw?.isEmpty == false ? raw! : defaultRelay) ?? URL(string: defaultRelay)!
    }

}

/// Wire protocol shared with `Tether/web/public/shooter/engine.js`. Every
/// message is `{ "k": "shooter", "t": ..., ... }`. Matches and shots travel as
/// exact JSON *text* so u64 seeds survive.
enum ShooterMsg: GameMessage, Equatable {
    case hello(name: String)
    case start(game: String, match: String)
    /// `script` = run-length input recording `[n, ax, ay, action, aid]`, `shot` = claimed result JSON text.
    case shot(script: [[Double]], shot: String)
    case rematch

    private enum Key: String, CodingKey { case k, t, name, game, match, script, shot }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        guard try c.decode(String.self, forKey: .k) == "shooter" else {
            throw DecodingError.dataCorruptedError(forKey: .k, in: c, debugDescription: "not a shooter message")
        }
        switch try c.decode(String.self, forKey: .t) {
        case "hello": self = .hello(name: (try? c.decode(String.self, forKey: .name)) ?? "")
        case "start": self = .start(game: try c.decode(String.self, forKey: .game), match: try c.decode(String.self, forKey: .match))
        case "shot": self = .shot(script: try c.decode([[Double]].self, forKey: .script), shot: try c.decode(String.self, forKey: .shot))
        case "rematch": self = .rematch
        default: throw DecodingError.dataCorruptedError(forKey: .t, in: c, debugDescription: "unknown type")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode("shooter", forKey: .k)
        switch self {
        case .hello(let name): try c.encode("hello", forKey: .t); try c.encode(name, forKey: .name)
        case .start(let game, let match): try c.encode("start", forKey: .t); try c.encode(game, forKey: .game); try c.encode(match, forKey: .match)
        case .shot(let script, let shot): try c.encode("shot", forKey: .t); try c.encode(script, forKey: .script); try c.encode(shot, forKey: .shot)
        case .rematch: try c.encode("rematch", forKey: .t)
        }
    }
}

/// A turn-based Pinline match played over a Tether relay lobby. The host is
/// slot one, the invited friend (iOS or browser) is slot two. Each player
/// shoots on their own device with the deterministic `ShotSim`, then sends the
/// recorded input script + the resulting Shot; the receiver re-simulates the
/// script and rejects a shot that differs by even one bit, so both peers
/// always agree on the score without a server.
@MainActor
final class CrossPlaySession: ObservableObject {

    enum Notice: Equatable {
        case opponentLeft
        case connectionLost
        case rejected          // a shot failed re-simulation
        case wrongGame
        case animalsBlocked
    }

    let lobby: Lobby
    private let channel: GameChannel<ShooterMsg>
    private var pump: Task<Void, Never>?
    private var observing = true

    /// Authoritative local copy of the match (both peers hold the full state).
    @Published private(set) var match: Match?
    @Published private(set) var mySlot: PlayerSlot
    @Published var notice: Notice?

    /// Set by `GameSession`: show/refresh the game for this match.
    var onMatch: ((Match, _ isNewMatch: Bool) -> Void)?
    /// Called when a guest receives a match its age gate forbids (3D animals).
    var isPlayable: ((Match) -> Bool)?
    /// The range a host rematch may keep (the host must still own the pack).
    /// A guest never creates a match, so a guest is never gated.
    var rangeForRematch: ((Match) -> String?)?

    private var lastShotMessage: ShooterMsg?
    private var lastPeerCount = 0
    private var wasConnected = false
    private var helloName: String?
    private let myName: String

    init(displayName: String, asGuest: Bool = false, relay: URL = TetherConfig.relayURL, transport: Transport = WebSocketTransport()) {
        myName = displayName
        mySlot = asGuest ? .two : .one
        lobby = Lobby(baseURL: relay, displayName: displayName, transport: transport, invitePath: "/shooter/")
        channel = lobby.channel(ShooterMsg.self)
        pump = Task { @MainActor [weak self] in
            guard let incoming = self?.channel.incoming else { return }
            for await m in incoming { self?.handle(m.message, from: m.from) }
        }
        observeLobby()
    }

    deinit { pump?.cancel() }

    // MARK: derived state for the UI

    var opponentPresent: Bool { lobby.peers.count >= 2 }
    var isOnline: Bool { lobby.isConnected }
    var opponentName: String {
        guard let m = match else { return lobby.guests.first?.name ?? "" }
        return m.player(at: mySlot.opponent).displayName
    }
    func isMyTurn(in m: Match) -> Bool { m.outcome == .inProgress && m.currentShooter == mySlot }
    var inviteURL: URL? { lobby.inviteURL }

    func close() {
        observing = false
        pump?.cancel()
        Task { await lobby.leave() }
    }

    // MARK: lobby observation (peer joins / reconnects)

    private func observeLobby() {
        guard observing else { return }
        withObservationTracking {
            _ = lobby.peers; _ = lobby.state; _ = lobby.myId
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.lobbyChanged()
                self?.observeLobby()
            }
        }
    }

    private func lobbyChanged() {
        let count = lobby.peers.count
        let connected = lobby.isConnected
        defer { lastPeerCount = count; wasConnected = connected }
        guard match != nil || mySlot == .two else { return }
        if connected && !wasConnected && mySlot == .two { send(.hello(name: myName)) }
        if connected, count >= 2, lastPeerCount < 2 || !wasConnected {
            // Opponent (re)joined or we reconnected: the host re-sends the full state (it already contains
            // every recorded shot). A guest whose own last shot was lost resends it when it sees a
            // state that is behind its own (see `.start` handling).
            if mySlot == .one { sendState() }
            if notice == .opponentLeft || notice == .connectionLost { notice = nil }
        }
    }

    // MARK: host

    func hostStart(format: MatchFormat, targetMode: TargetMode, host: Player, rangePack: String? = nil) {
        var guest = Player(id: "tether.guest", displayName: helloName ?? lobby.guests.first?.name ?? "Guest",
                           avatarSymbol: "person.crop.circle.fill", bowColorHex: "2E63C8")
        var me = host
        FletchingColor.stampDistinctColors(p1: &me, p2: &guest)
        me.displayName = myName
        let m = Match(format: format, player1: me, player2: guest, targetMode: targetMode, rangePack: rangePack)
        beginMatch(m)
    }

    func hostRematch() {
        guard mySlot == .one, let old = match else { return }
        beginMatch(Match(format: old.format, player1: old.player1, player2: old.player2, targetMode: old.targetMode,
                         rangePack: rangeForRematch?(old)))
    }

    func requestRematch() {
        if mySlot == .one { hostRematch() } else { send(.rematch) }
    }

    private func beginMatch(_ m: Match) {
        mySlot = .one
        match = m
        lastShotMessage = nil
        notice = nil
        sendState()
        onMatch?(m, true)
    }

    private func sendState() {
        guard let m = match, let text = Self.json(m) else { return }
        // The relay caps messages at 16 KB; a very long match can't be re-synced after a drop.
        guard text.utf8.count < 15_000 else { return }
        send(.start(game: "pinline", match: text))
    }

    // MARK: local shot

    func submitLocal(shot: Shot, script: [ShotSegment], matchAfter: Match) {
        match = matchAfter
        guard let text = Self.json(shot) else { return }
        let msg = ShooterMsg.shot(script: script.map(\.wireArray), shot: text)
        lastShotMessage = msg
        send(msg)
    }

    private func resendLastShot() {
        guard let msg = lastShotMessage, let m = match, m.currentShooter == mySlot.opponent || m.outcome != .inProgress else { return }
        send(msg)
    }

    // MARK: incoming

    private func handle(_ msg: ShooterMsg, from: Int) {
        switch msg {
        case .hello(let name):
            let clean = String(name.prefix(16))
            if !clean.isEmpty { helloName = clean }
            if mySlot == .one, match != nil { sendState() }
        case .start(let game, let text):
            guard mySlot == .two else { return }
            guard game == "pinline", let data = text.data(using: .utf8),
                  let incoming = try? JSONDecoder().decode(Match.self, from: data) else { notice = .wrongGame; return }
            if let cur = match, cur.id == incoming.id {
                let have = Self.total(cur), got = Self.total(incoming)
                if got < have { resendLastShot(); return }
                if got == have { return }
                match = incoming
                mySlot = .two
                onMatch?(incoming, false)
                return
            }
            if let ok = isPlayable, !ok(incoming) { notice = .animalsBlocked; return }
            mySlot = .two
            match = incoming
            lastShotMessage = nil
            notice = nil
            onMatch?(incoming, true)
        case .shot(let script, let text):
            acceptRemoteShot(script: script, text: text)
        case .rematch:
            if mySlot == .one, let m = match, m.outcome != .inProgress { hostRematch() }
        }
    }

    private func acceptRemoteShot(script: [[Double]], text: String) {
        guard var m = match, m.outcome == .inProgress else { return }
        let opp = mySlot.opponent
        guard let claimed = try? JSONDecoder().decode(Shot.self, from: Data(text.utf8)) else { notice = .rejected; return }
        if m.shotsByPlayer[opp]?.contains(where: { $0.id == claimed.id }) == true { return }   // duplicate after a resend
        guard m.currentShooter == opp, let station = MatchEngine.currentStation(for: m) else { return }
        guard script.count <= ShotNet.maxScriptSegments else { notice = .rejected; return }
        let segments = script.compactMap(ShotSegment.init(wire:))
        guard segments.count == script.count,
              let mine = ShotNet.replay(station: station, endIndex: m.endIndex, arrowIndex: m.arrowIndex,
                                        seed: ShotNet.shotSeed(for: m), script: segments),
              mine == claimed else {
            notice = .rejected
            return
        }
        m = MatchEngine.recordShot(mine, in: m)
        match = m
        onMatch?(m, false)
    }

    // MARK: plumbing

    private func send(_ msg: ShooterMsg) {
        let ch = channel
        Task { try? await ch.send(msg) }   // a dropped send is retried on reconnect (see lobbyChanged)
    }

    private static func total(_ m: Match) -> Int {
        (m.shotsByPlayer[.one]?.count ?? 0) + (m.shotsByPlayer[.two]?.count ?? 0)
    }

    private static func json<T: Encodable>(_ v: T) -> String? {
        (try? JSONEncoder().encode(v)).flatMap { String(data: $0, encoding: .utf8) }
    }
}
