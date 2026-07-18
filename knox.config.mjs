// Knox 🦊 audit config for Pinline — a 1v1 compound-bow archery game for
// iPhone/iPad. Resolved by `knox audit Pinline`. This file lives WITH the repo
// so the audit surface travels with the code.
//
// Pinline is NOT a networked service: there is no Pinline server, no account,
// no credentials, no payment, and no user data leaves the device except through
// Apple's own channels. The security surface is therefore narrow and specific:
//
//   1. The iMessage extension (PinlineMessages) receives a match payload
//      authored by ANOTHER USER and deserialises it. That is the single
//      genuinely untrusted input in the whole app.
//   2. Game Center turn-based match data — same shape of problem, different
//      transport: opponent-authored `Match` state arriving over GKTurnBasedMatch.
//   3. The App Group shared with the extension, which carries the Declared Age
//      Range verdict that gates 3D-animal targets.
//
// The audit concentrates there. Do not inflate this into a crypto/identity
// review — there is no cryptography and no identity in Pinline.

export default {
  project: 'Pinline',
  root: '.',

  scope: [
    // ── The untrusted-input boundary. An MSMessage URL authored by a peer is
    //    base64 → LZFSE-decompressed → JSONDecoded into a Match. Unbounded
    //    decompression, malformed/hostile JSON, and out-of-range field values
    //    that later index into arrays all land here.
    'Shared/MatchPayloadCodec.swift',
    'Shared/IMessageMatchBridge.swift',
    'Shared/InMessageGameView.swift',
    'PinlineMessages',                 // the extension process itself

    // ── The age gate: an App Group-backed adult-verification verdict that
    //    unlocks content in BOTH the app and the extension. The extension is
    //    supposed to be a read-only consumer; verify it actually is, and that
    //    the screenshot/demo overrides cannot be reached in a release build.
    'Shared/AgeGateStore.swift',
    'Pinline/AgeGateService.swift',
    'PinlineCore/Sources/PinlineCore/Models/ContentGate.swift',

    // ── Opponent-authored match state over Game Center, and the scoring/model
    //    layer that consumes it. Score integrity is a real (if low-stakes)
    //    concern: whether a peer can post an arbitrary score/result, and
    //    whether the local client recomputes rather than trusts.
    'Pinline/Multiplayer',
    'PinlineCore/Sources/PinlineCore/Models/Match.swift',
    'PinlineCore/Sources/PinlineCore/Models/Shot.swift',
    'PinlineCore/Sources/PinlineCore/Models/Scoring.swift',
    'PinlineCore/Sources/PinlineCore/Models/SoloLeaderboard.swift',
    'PinlineCore/Sources/PinlineCore/Models/SoloPersonalBests.swift',

    // ── Entitlements: App Group membership and anything the extension is
    //    granted that it does not need.
    'Pinline/Pinline.entitlements',
    'PinlineMessages/PinlineMessages.entitlements',
  ],

  focusAreas: [
    'input-validation',   // peer-authored payload → decoder → game model
    'deserialization',
    'business-logic',     // score/turn integrity against a cheating opponent
    'authz',              // the age gate; extension-vs-app privilege split
    'platform',           // App Group, extension sandbox, entitlements
    'privacy',            // no telemetry, no PII off-device — verify that holds
  ],

  threatModel: `
    Pinline is a local + peer-to-peer game with NO backend of its own. There are
    no credentials, no keys, no payment data, and no server to compromise. Scope
    the audit accordingly — a finding must be reachable from one of these.

    Attacker capabilities:
      - A MALICIOUS iMESSAGE CORRESPONDENT. This is the crown-jewel surface: an
        iMessage extension is handed a payload authored entirely by another
        person and parses it before the user takes any action. The attacker
        fully controls the MSMessage URL: they can send a payload that is not
        base64, base64 of non-LZFSE bytes, an LZFSE stream that decompresses to
        an enormous size (decompression bomb → memory exhaustion / extension
        jetsam), JSON that decodes to a Match with hostile field values
        (negative or huge arrow/end counts, out-of-range station or player
        indices, NaN/Inf physics values, absurd string lengths for display), or
        a legacy raw-JSON payload chosen to hit the fallback path. The questions
        that matter: is the decompressed size bounded before allocation, is
        every decoded index/count validated before it reaches an array
        subscript or a SceneKit value, and does a failed decode fail CLOSED
        (no payload branch) rather than into a partially-populated match.
      - A MALICIOUS GAME CENTER OPPONENT sending crafted GKTurnBasedMatch match
        data — the same deserialisation problem over a different transport,
        plus turn/score integrity: can the opponent claim an arbitrary score,
        replay or skip turns, or drive the local client into an inconsistent
        match state.
      - A LOCAL ATTACKER with the unlocked device or the app's container: can
        they flip the cached Declared Age Range verdict (a UserDefaults value in
        the App Group) to unlock adult-gated 3D-animal targets, and can the
        screenshot/demo overrides (\`pinlineAgeGateOverride\`,
        \`pinlineIMessageScreenshotMode\`) be triggered in a shipping build.
      - NOT in scope as an attacker: any Pinline server (there is none), a
        network MITM on app traffic (the app makes no requests of its own), and
        Apple's Game Center / iMessage infrastructure itself.

    Trust boundaries:
      - The iMessage extension process ↔ the sender's payload. Everything
        crossing it is hostile until validated.
      - The main app ↔ the extension, via the App Group UserDefaults suite. The
        app WRITES the age-gate verdict; the extension is meant to be read-only.
      - The app ↔ Game Center (opponent-authored match data).

    Crown jewels (modest, and that is the honest answer):
      - Availability + memory safety of the iMessage extension when parsing a
        hostile bubble — a crash or OOM here is user-visible and remotely
        triggerable by anyone who can message the user.
      - Correctness of the age gate: adult-only content must stay locked when
        the device has not been verified as adult.
      - Score/turn integrity in multiplayer (low stakes, but it is the game's
        whole point).
      - The absence of data exfiltration: no analytics, no PII, nothing leaving
        the device beyond the match payload the user chose to send.
  `,

  acceptedRisks: [
    { id: 'accepted.no-payload-encryption', note: 'Match payloads ride inside the MSMessage URL in plaintext (base64/LZFSE, no encryption or signature). This is by design: iMessage already provides the transport encryption, the content is a game score, and there is no key infrastructure to sign with. Do NOT flag "match state is not encrypted/authenticated" on its own — flag only if a crafted payload can crash, exhaust memory, corrupt persisted state, or escalate beyond the current match.' },
    { id: 'accepted.opponent-can-cheat', note: 'A determined opponent can lie about their own shots in a peer-to-peer match; there is no authoritative server to arbitrate and adding one is explicitly out of scope for this app. Report score-integrity issues only where a peer can affect the LOCAL player\'s state, persisted personal bests, or Game Center leaderboard submissions — not where they merely inflate their own displayed score.' },
    { id: 'accepted.local-defaults-not-tamper-proof', note: 'Personal bests and preferences live in UserDefaults / the App Group and are not tamper-proof against a user with their own unlocked device. Self-cheating on a local leaderboard is accepted. The age gate is NOT covered by this acceptance — see the threat model.' },
    { id: 'accepted.no-backend', note: 'Pinline ships no server, no account system, and no telemetry. Findings that presuppose a backend, session management, or user accounts do not apply. If you find code that DOES send data off-device outside Game Center/iMessage, that is a real finding — flag it loudly.' },
  ],

  contextDocs: ['README.md'],
};
