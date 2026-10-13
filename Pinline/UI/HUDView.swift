import SwiftUI
import PinlineCore

struct HUDView: View {
    let match: Match
    @ObservedObject var engine: ShotEngine
    @Binding var sightZoomed: Bool
    @Environment(\.horizontalSizeClass) private var hSizeClass

    /// `.regular` width is iPad portrait; iPhone (even Pro Max) is `.compact`.
    /// Used to bump every HUD chip's footprint + type size so they don't read
    /// like postage stamps on the iPad canvas.
    private var isWide: Bool { hSizeClass == .regular }

    /// close button inset (12) + diameter (32) + gap (12).
    static let closeButtonClearance: CGFloat = 56

    var body: some View {
        VStack {
            HStack(spacing: isWide ? 22 : 14) {
                PlayerScoreChip(
                    player: match.player1,
                    score: match.score(for: .one),
                    isShooter: match.currentShooter == .one
                )
                .accessibilityIdentifier("hud.score.p1")
                Spacer()
                EndPill(endIndex: match.endIndex, format: match.format,
                        arrowIndex: match.arrowIndex)
                Spacer()
                // SOLO rounds have no opponent — render an invisible
                // placeholder chip so the end pill stays centred without
                // showing a ghost player.
                PlayerScoreChip(
                    player: match.player2,
                    score: match.score(for: .two),
                    isShooter: !match.isSolo && match.currentShooter == .two
                )
                .opacity(match.isSolo ? 0 : 1)
                .accessibilityIdentifier("hud.score.p2")
                .accessibilityHidden(match.isSolo)
            }
            // Leading inset clears GameView's 32pt close button (12pt
            // inset) plus a 12pt gap, so the X never overlaps the P1 chip.
            // Trailing stays at the original inset to keep clear of the
            // Duo status column.
            .padding(.leading, HUDView.closeButtonClearance)
            .padding(.trailing, isWide ? 28 : 16)
            .padding(.top, isWide ? 14 : 8)

            Spacer()

            HStack(alignment: .bottom, spacing: isWide ? 20 : 12) {
                StationInfoCard(station: engine.station)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("hud.station")
                Spacer()
                WindReadout(wind: engine.station.wind)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("hud.wind")
            }
            .padding(.horizontal, isWide ? 28 : 16)
            .padding(.bottom, sightZoomed ? 4 : (isWide ? 140 : 100))
        }
    }
}

private struct PlayerScoreChip: View {
    let player: Player
    let score: Int
    let isShooter: Bool
    @Environment(\.horizontalSizeClass) private var hSizeClass
    private var isWide: Bool { hSizeClass == .regular }

    /// Per-player **fletching** colour — the swatch the user actually
    /// picks in Settings, and what the cock-vane on every arrow
    /// renders in. Earlier this used `bowColorHex` which defaulted
    /// per-slot and didn't reflect the user's stored pick, so the
    /// HUD never matched the colour they'd actually chosen.
    private var playerTint: Color {
        FletchingColor(rawValue: player.fletchingColorRaw)?.swiftUIColor ?? .white
    }

    var body: some View {
        VStack(spacing: isWide ? 6 : 4) {
            // **Always tinted with the player's chosen colour.** Earlier
            // builds switched avatar + name to orange when this chip
            // belonged to the active shooter, which was visually
            // confusing — players couldn't tell whose chip was whose
            // because the colour kept flipping mid-match. Active-turn
            // cue moved to the border + glow only.
            Image(systemName: player.avatarSymbol)
                .font(isWide ? .title : .title3)
                .foregroundStyle(playerTint)
            Text(player.localizedDisplayName)
                .font((isWide ? Font.subheadline : Font.footnote).bold())
                .lineLimit(1)
                .foregroundStyle(playerTint)
            Text("\(score)")
                .font(.system(size: isWide ? 38 : 28, weight: .black, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
        }
        .padding(.vertical, isWide ? 14 : 10)
        .padding(.horizontal, isWide ? 12 : 8)
        .frame(width: isWide ? 150 : 108)
        // Opaque tinted fill instead of .ultraThinMaterial: the material's
        // offscreen Gaussian-blur pass adds compose cost during route
        // transitions (Game→Results was sometimes taking 5-10s as SwiftUI
        // tore down 4 ultraThinMaterial backgrounds on HUD chips while
        // the destination view was composing).
        .background(Color.black.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        // Active-turn cue: thick orange border + glow on the
        // shooter, thin subtle border in the player's own tint
        // otherwise.
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isShooter ? Color.orange : playerTint.opacity(0.4),
                        lineWidth: isShooter ? 3.5 : 1.5)
        )
        .shadow(color: isShooter ? Color.orange.opacity(0.55) : .black.opacity(0.3),
                radius: isShooter ? 10 : 6, y: 2)
        // One element per chip: label = name, value = score, the active
        // shooter carries the selected trait (no visual change).
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(player.localizedDisplayName)
        .accessibilityValue("\(score)")
        .accessibilityAddTraits(isShooter ? .isSelected : [])
    }
}

private struct EndPill: View {
    let endIndex: Int
    let format: MatchFormat
    let arrowIndex: Int
    @Environment(\.horizontalSizeClass) private var hSizeClass
    private var isWide: Bool { hSizeClass == .regular }

    var body: some View {
        VStack(spacing: isWide ? 4 : 3) {
            Text("END \(endIndex + 1)/\(format.endsCount)")
                .accessibilityIdentifier("hud.end")
                .font((isWide ? Font.subheadline : Font.footnote).bold())
                .kerning(0.5)
            Text("Arrow \(arrowIndex + 1)/\(format.arrowsPerEnd)")
                .accessibilityIdentifier("hud.arrow")
                .font((isWide ? Font.footnote : Font.caption).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, isWide ? 22 : 16)
        .padding(.vertical, isWide ? 14 : 10)
        // Opaque tinted fill instead of .ultraThinMaterial: the material's
        // offscreen Gaussian-blur pass adds compose cost during route
        // transitions (Game→Results was sometimes taking 5-10s as SwiftUI
        // tore down 4 ultraThinMaterial backgrounds on HUD chips while
        // the destination view was composing).
        .background(Color.black.opacity(0.55))
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
    }
}

private struct StationInfoCard: View {
    let station: ShotStation
    @EnvironmentObject private var units: UnitsPreference
    @Environment(\.horizontalSizeClass) private var hSizeClass
    private var isWide: Bool { hSizeClass == .regular }

    var body: some View {
        VStack(alignment: .leading, spacing: isWide ? 8 : 6) {
            Label {
                Text(station.target.displayName).font((isWide ? Font.subheadline : Font.footnote).bold())
            } icon: {
                Image(systemName: "target").foregroundStyle(.orange)
            }
            Text(units.formatDistance(meters: station.distanceMeters))
                .accessibilityIdentifier("hud.station.distance")
                .font(.system(size: isWide ? 30 : 22, weight: .heavy, design: .rounded))
                .monospacedDigit()
            HStack(spacing: 6) {
                Image(systemName: timeIcon(for: station.timeOfDay))
                    .foregroundStyle(.secondary)
                Text(station.sceneTheme.displayName)
                if station.weather != .clear {
                    Image(systemName: weatherIcon(for: station.weather))
                        .foregroundStyle(.cyan)
                }
            }
            .font(isWide ? .caption : .caption2)
            .foregroundStyle(.secondary)
        }
        .padding(isWide ? 16 : 12)
        // Opaque tinted fill instead of .ultraThinMaterial: the material's
        // offscreen Gaussian-blur pass adds compose cost during route
        // transitions (Game→Results was sometimes taking 5-10s as SwiftUI
        // tore down 4 ultraThinMaterial backgrounds on HUD chips while
        // the destination view was composing).
        .background(Color.black.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
    }

    private func timeIcon(for t: TimeOfDay) -> String {
        switch t {
        case .sunrise: return "sunrise.fill"
        case .noon: return "sun.max.fill"
        case .sunset: return "sunset.fill"
        case .night: return "moon.stars.fill"
        }
    }
    private func weatherIcon(for w: Weather) -> String {
        switch w {
        case .clear: return "sun.max"
        case .rain: return "cloud.rain.fill"
        case .snow: return "snowflake"
        }
    }
}

private struct WindReadout: View {
    let wind: Wind
    @EnvironmentObject private var units: UnitsPreference
    @Environment(\.horizontalSizeClass) private var hSizeClass
    private var isWide: Bool { hSizeClass == .regular }

    var body: some View {
        // BIG number = lateral component (what actually pushes the arrow
        // sideways). Small caption = total wind speed so the player knows
        // a "5 mph" wind that's mostly head-on shows up as e.g. "2 mph
        // lateral / 5 mph total". Earlier the BIG number was lateral only
        // and players assumed that was the total wind speed, which made
        // the arrow-drift behaviour read as inconsistent.
        let lateral = wind.lateralComponent           // + = pushes arrow RIGHT
        let headOn = wind.headOnComponent             // + = head wind (slows arrow, more drop)
        let total = wind.speedMetersPerSecond
        let isCalm = total < 0.4

        // Wind direction arrow — rotates to show wind's actual 2D velocity
        // direction (downwind: where the wind is BLOWING TO).
        //   arrow.up    = tail wind (blowing toward target)
        //   arrow.down  = head wind (blowing toward shooter)
        //   arrow.right = cross wind blowing right
        //   arrow.left  = cross wind blowing left
        //   diagonals   = mixed
        // angle = atan2(lateral, -headOn): 0 = up (tail), π = down (head).
        let windAngle = atan2(lateral, -headOn)

        // Lateral / head-on text label so the player knows the BREAKDOWN
        // beyond just direction. "HEAD" / "TAIL" / "CROSS" / etc.
        let directionLabel: String = {
            if isCalm { return String(localized: "CALM") }
            let h: String? = headOn > 0.4 ? String(localized: "HEAD") : (headOn < -0.4 ? String(localized: "TAIL") : nil)
            let l: String? = lateral > 0.4 ? String(localized: "RIGHT") : (lateral < -0.4 ? String(localized: "LEFT") : nil)
            switch (l, h) {
            case let (l?, h?): return "\(l) · \(h)"
            case let (l?, nil): return l
            case let (nil, h?): return h
            case (nil, nil): return "—"
            }
        }()

        return VStack(spacing: isWide ? 6 : 4) {
            // Big rotating arrow + total wind speed. Arrow stays visible
            // even for pure head/tail wind (rotates to point down/up).
            HStack(spacing: 6) {
                Image(systemName: "arrow.up")
                    .font((isWide ? Font.title : Font.title3).bold())
                    .foregroundStyle(isCalm ? Color.secondary : Color.cyan)
                    .rotationEffect(.radians(windAngle))
                    .opacity(isCalm ? 0.4 : 1)
                Text(units.formatWindSpeed(metersPerSecond: total))
                    .accessibilityIdentifier("hud.wind.speed")
                    .font(.system(size: isWide ? 30 : 22, weight: .heavy, design: .rounded).monospacedDigit())
            }
            Text(directionLabel)
                .font((isWide ? Font.caption : Font.caption2).bold())
                .foregroundStyle(.secondary)
            Text(units.windSpeedUnitLabel)
                .accessibilityIdentifier("hud.wind.unit")
                .font(isWide ? .caption : .caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(isWide ? 16 : 12)
        .frame(width: isWide ? 168 : 124)
        // Opaque tinted fill instead of .ultraThinMaterial: the material's
        // offscreen Gaussian-blur pass adds compose cost during route
        // transitions (Game→Results was sometimes taking 5-10s as SwiftUI
        // tore down 4 ultraThinMaterial backgrounds on HUD chips while
        // the destination view was composing).
        .background(Color.black.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
    }
}
