//
//  PackSheet.swift
//  Pinline
//
//  The one place Pinline asks for money: what each optional pack adds, one
//  price, the one free pick, Player Won, restore, and the honest note that all
//  of it is optional. Nothing here blocks a game.
//

import SwiftUI
import StoreKit
import PinlineCore

extension PackID {
    var title: LocalizedStringKey {
        switch self {
        case .finishes:  return "Bow Finishes"
        case .vanes:     return "Vanes"
        case .ladder:    return "Distance Ladder"
        case .crosswind: return "Crosswind Course"
        case .nightfall: return "Nightfall"
        case .trail:     return "3D Trail"
        }
    }

    /// Plain-String twin for alerts and accessibility.
    var plainTitle: String {
        switch self {
        case .finishes:  return String(localized: "Bow Finishes")
        case .vanes:     return String(localized: "Vanes")
        case .ladder:    return String(localized: "Distance Ladder")
        case .crosswind: return String(localized: "Crosswind Course")
        case .nightfall: return String(localized: "Nightfall")
        case .trail:     return String(localized: "3D Trail")
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .finishes:  return "Five riser finishes: Walnut, Carbon, Gold, Teal and Copper. Looks only."
        case .vanes:     return "Five more vane colours: Orange, Teal, Pink, Gold and Cyan. Looks only."
        case .ladder:    return "Nine calm shots from 18 to 50 metres, one rung at a time."
        case .crosswind: return "One distance, with wind that swings both ways and builds."
        case .nightfall: return "A forest range after dark, light air, four distances."
        case .trail:     return "3D animal targets on a woodland walk."
        }
    }

    var symbol: String {
        switch self {
        case .finishes:  return "paintbrush.pointed"
        case .vanes:     return "paintpalette"
        case .ladder:    return "chart.bar.fill"
        case .crosswind: return "wind"
        case .nightfall: return "moon.stars.fill"
        case .trail:     return "pawprint.fill"
        }
    }
}

struct PackSheet: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var ageGate: AgeGateService
    @ObservedObject private var store = PackStore.shared
    @State private var pendingClaim: PackID?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Packs")
                        .font(.largeTitle.bold())
                        .accessibilityIdentifier("PackTitle")
                    freePickBanner
                    section("Gear", PackID.gearPacks)
                    section("Ranges", ContentGate.allowedRangePacks(isAdultVerified: ageGate.isAdultVerified))
                    Text("Scores on pack ranges stay on this device and never enter the leaderboards.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    playerWon
                    Text(String(localized: "Paid features are completely optional. This is one of more than 24 apps maintained by one person in his spare time, and they don't earn enough to live on. Your support funds new features and the fixes each new device and software update requires. If you find it useful, it is appreciated, and the free app stays free either way."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("PackSupportNote")
                    Button("Restore Purchase") { Task { await store.restore() } }
                        .frame(maxWidth: .infinity)
                        .disabled(store.isWorking)
                        .accessibilityIdentifier("PackRestoreButton")
                    if let message = store.message {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { isPresented = false }.accessibilityIdentifier("PackDoneButton")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
        .task { await store.refresh() }
        .alert(
            Text("Make \(pendingClaim?.plainTitle ?? "") your free pack?"),
            isPresented: Binding(get: { pendingClaim != nil }, set: { if !$0 { pendingClaim = nil } }),
            presenting: pendingClaim
        ) { pack in
            Button("Choose") { store.claimFree(pack) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This is a one-time choice and can't be changed later.")
        }
    }

    // MARK: Sections

    @ViewBuilder private var freePickBanner: some View {
        if store.canClaimFree && !store.bundleActive {
            Label("Pick any one pack to keep for free. You choose once, and it can't be changed.",
                  systemImage: "gift")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tint)
                .accessibilityIdentifier("PackFreePickBanner")
        }
    }

    private func section(_ title: LocalizedStringKey, _ packs: [PackID]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold())
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                ForEach(packs, id: \.self) { tile($0) }
            }
        }
    }

    /// A pack is a picture first: big art, the name, one button.
    private func tile(_ pack: PackID) -> some View {
        VStack(spacing: 10) {
            ZStack(alignment: .topTrailing) {
                PackArt(pack: pack)
                    .frame(height: 110)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                if store.isUnlocked(pack) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .green)
                        .padding(8)
                        .accessibilityIdentifier("PackUnlocked.\(pack.rawValue)")
                }
            }
            Text(pack.title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
            actions(for: pack)
        }
        .accessibilityElement(children: .contain)
        .accessibilityHint(Text(pack.detail))
        .accessibilityIdentifier("PackRow.\(pack.rawValue)")
    }

    @ViewBuilder private func actions(for pack: PackID) -> some View {
        if store.isUnlocked(pack) {
            Group {
                if store.freeClaim == pack {
                    Label("Your free pack", systemImage: "gift.fill")
                } else {
                    Label("Unlocked", systemImage: "checkmark")
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.green)
            .frame(minHeight: 34)
        } else {
            VStack(spacing: 6) {
                Button {
                    Task { await store.buy(pack) }
                } label: {
                    Text(store.offers[pack]?.displayPrice ?? "—").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isWorking || store.offers[pack] == nil)
                .accessibilityIdentifier("PackBuy.\(pack.rawValue)")
                if store.canClaimFree && !store.bundleActive {
                    Button { pendingClaim = pack } label: {
                        Label("Free pick", systemImage: "gift").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("PackClaim.\(pack.rawValue)")
                }
            }
            .controlSize(.regular)
        }
    }

    // MARK: Player Won

    @ViewBuilder private var playerWon: some View {
        if store.bundleActive {
            Label("Player Won is active: every pack is unlocked", systemImage: "checkmark.seal.fill")
                .font(.headline)
                .foregroundStyle(.green)
                .accessibilityIdentifier("PackPlayerWonActive")
        } else if !store.suiteOffers.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Player Won").font(.title3.bold())
                Text("Unlocks every pack, including new ones, in Pinline and the other Player Won games while you are subscribed. Packs you buy outright are always yours.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                ForEach(store.suiteOffers) { offer in
                    Button {
                        Task { await store.buySuite(offer) }
                    } label: {
                        HStack {
                            Text(offer.displayName)
                            Spacer()
                            Text(offer.displayPrice)
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isWorking)
                    .accessibilityIdentifier("PackSuite.\(offer.id)")
                }
                Text(String(localized: "A subscription. Cancel any time in your Apple Account settings; a one-time unlock inside each app remains available."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Art

/// Little painted previews so a pack reads at a glance. Drawn, not photographed,
/// so they cost nothing and scale to any size.
private struct PackArt: View {
    let pack: PackID

    var body: some View {
        ZStack {
            background
            foreground
        }
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityHidden(true)
    }

    private var background: some View {
        switch pack {
        case .finishes:  return AnyView(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.1)], startPoint: .top, endPoint: .bottom))
        case .vanes:     return AnyView(LinearGradient(colors: [Color(red: 0.1, green: 0.12, blue: 0.22), Color(red: 0.05, green: 0.06, blue: 0.12)], startPoint: .top, endPoint: .bottom))
        case .ladder:    return AnyView(LinearGradient(colors: [Color(red: 0.12, green: 0.28, blue: 0.4), Color(red: 0.05, green: 0.12, blue: 0.2)], startPoint: .top, endPoint: .bottom))
        case .crosswind: return AnyView(LinearGradient(colors: [Color(red: 0.2, green: 0.4, blue: 0.5), Color(red: 0.1, green: 0.2, blue: 0.3)], startPoint: .top, endPoint: .bottom))
        case .nightfall: return AnyView(LinearGradient(colors: [Color(red: 0.04, green: 0.05, blue: 0.16), Color(red: 0.08, green: 0.16, blue: 0.14)], startPoint: .top, endPoint: .bottom))
        case .trail:     return AnyView(LinearGradient(colors: [Color(red: 0.2, green: 0.35, blue: 0.16), Color(red: 0.1, green: 0.2, blue: 0.1)], startPoint: .top, endPoint: .bottom))
        }
    }

    @ViewBuilder private var foreground: some View {
        switch pack {
        case .finishes:
            swatches([Color(red: 0.45, green: 0.3, blue: 0.18), Color(white: 0.22),
                      Color(red: 0.95, green: 0.78, blue: 0.3), Color(red: 0.1, green: 0.65, blue: 0.65),
                      Color(red: 0.8, green: 0.45, blue: 0.25)], size: 26)
        case .vanes:
            swatches([.orange, .teal, .pink, .yellow, .cyan], size: 26)
        case .ladder:
            HStack(alignment: .bottom, spacing: 7) {
                ForEach(0..<6, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.white.opacity(0.35 + Double(i) * 0.1))
                        .frame(width: 14, height: CGFloat(20 + i * 12))
                }
            }
        case .crosswind:
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    Image(systemName: "wind")
                        .font(.system(size: 40 - CGFloat(i) * 8, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85 - Double(i) * 0.2))
                        .offset(x: CGFloat(i - 1) * 22, y: CGFloat(i - 1) * 24)
                }
            }
        case .nightfall:
            ZStack {
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: 54))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color(red: 1, green: 0.95, blue: 0.7), .white)
                HStack(spacing: 4) {
                    ForEach(0..<5, id: \.self) { i in
                        Image(systemName: "tree.fill")
                            .font(.system(size: CGFloat(12 + (i * 5) % 8)))
                            .foregroundStyle(Color.black.opacity(0.55))
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        case .trail:
            HStack(spacing: 14) {
                Image(systemName: "pawprint.fill").font(.system(size: 28)).rotationEffect(.degrees(-20)).offset(y: 14)
                Image(systemName: "pawprint.fill").font(.system(size: 36)).rotationEffect(.degrees(10))
                Image(systemName: "pawprint.fill").font(.system(size: 28)).rotationEffect(.degrees(-10)).offset(y: -12)
            }
            .foregroundStyle(.white.opacity(0.8))
        }
    }

    private func swatches(_ colors: [Color], size: CGFloat) -> some View {
        HStack(spacing: 6) {
            ForEach(colors.indices, id: \.self) { i in
                Circle().fill(colors[i]).frame(width: size, height: size)
                    .overlay(Circle().stroke(.white.opacity(0.25), lineWidth: 1))
            }
        }
    }
}
