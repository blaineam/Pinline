import SwiftUI
import MillerKit
import PinlineCore

struct SettingsView: View {
    @EnvironmentObject private var session: GameSession
    @EnvironmentObject private var audio: AudioManager
    @EnvironmentObject private var haptics: HapticsManager
    @EnvironmentObject private var units: UnitsPreference
    @EnvironmentObject private var ageGate: AgeGateService
    @Environment(\.dismiss) private var dismiss
    /// True while the Declared Age Range sheet is up — disables the row
    /// so a double-tap can't fire two overlapping system requests.
    @State private var ageCheckRunning = false

    /// Persists in UserDefaults under `"pinline.fletchingColor"`, the
    /// same key `FletchingColor.current()` reads at match-creation /
    /// per-shot push time. Stored as the raw string so the iMessage
    /// extension reads it via the same path.
    @AppStorage("pinline.fletchingColor") private var fletchingColor: String = "white"
    @AppStorage("pinline.bowFinish") private var bowFinish: String = "match"
    @ObservedObject private var packs = PackStore.shared
    @State private var showPacks = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Units") {
                    Picker("Distance", selection: $units.units) {
                        ForEach(DistanceUnits.allCases) { unit in
                            Text(unit.displayName).tag(unit)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.units")
                }
                Section {
                    // **Custom navigation-link picker.** SwiftUI's
                    // default `Picker` collapses each row to plain
                    // text on the inline menu style, dropping the
                    // colour swatch we set via `foregroundStyle` on
                    // the Label icon — so only the few colours whose
                    // names matched a system tint (amber, green)
                    // appeared coloured. This NavigationLink + List
                    // version renders the picker rows ourselves so
                    // EVERY colour shows its actual shade, and the
                    // selected row in Settings also shows the
                    // current swatch beside the name.
                    NavigationLink {
                        FletchingColorPickerList(selection: $fletchingColor,
                                                 unlocked: packs.isUnlocked(.vanes),
                                                 onLocked: { showPacks = true })
                    } label: {
                        HStack {
                            Text("Fletching")
                                .foregroundStyle(.primary)
                            Spacer()
                            let current = FletchingColor(rawValue: GearCatalog.effectiveVane(
                                saved: fletchingColor, unlocked: packs.unlocked)) ?? .white
                            Image(systemName: "circle.fill")
                                .foregroundStyle(current.swiftUIColor)
                                .shadow(color: .black.opacity(0.15), radius: 1)
                            Text(current.displayName)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("settings.fletching.value")
                        }
                    }
                    .accessibilityIdentifier("settings.fletching")
                    NavigationLink {
                        BowFinishPickerList(selection: $bowFinish,
                                            unlocked: packs.isUnlocked(.finishes),
                                            onLocked: { showPacks = true })
                    } label: {
                        HStack {
                            Text("Bow finish")
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(BowFinishName.name(GearCatalog.effectiveFinish(saved: bowFinish, unlocked: packs.unlocked)))
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("settings.bowFinish.value")
                        }
                    }
                    .accessibilityIdentifier("settings.bowFinish")
                } header: {
                    Text("Arrow")
                } footer: {
                    Text("Colour of the vanes on your arrow — applied to all three so the in-flight arrow reads as your colour at any angle.")
                        .font(.footnote)
                }
                Section {
                    Button {
                        haptics.uiSelect()
                        showPacks = true
                    } label: {
                        Label("Packs and plans", systemImage: "shippingbox")
                    }
                    .accessibilityIdentifier("settings.packs")
                } header: {
                    Text("Packs")
                } footer: {
                    Text("Optional extra gear and curated ranges. Every mode, scene and leaderboard is free.")
                        .font(.footnote)
                }
                Section("Sound") {
                    Toggle("Music", isOn: $audio.musicEnabled)
                        .accessibilityIdentifier("settings.music")
                    Toggle("Sound effects", isOn: $audio.sfxEnabled)
                        .accessibilityIdentifier("settings.sfx")
                }
                Section("Feel") {
                    Toggle("Haptics", isOn: $haptics.enabled)
                        .accessibilityIdentifier("settings.haptics")
                }
                // Age verification — the ONLY discovery affordance for the
                // age-gated 3D animal targets. Gated content is hidden
                // entirely elsewhere (no locked picker entries), so adults
                // need this row to find + run the one-time Declared Age
                // Range check. Visible only while verification is still
                // possible (not yet verified, iOS 26.2+, no screenshot
                // override); it disappears once verified and the animal
                // mode simply appears in the target pickers.
                if ageGate.canRequestVerification {
                    Section {
                        Button {
                            haptics.uiSelect()
                            ageCheckRunning = true
                            Task {
                                await ageGate.requestAdultVerification()
                                ageCheckRunning = false
                            }
                        } label: {
                            HStack {
                                Label("Age Verification", systemImage: "person.badge.shield.checkmark")
                                Spacer()
                                if ageCheckRunning { ProgressView() }
                            }
                        }
                        .disabled(ageCheckRunning)
                        .accessibilityIdentifier("settings.ageVerification")
                    } header: {
                        Text("Age Verification")
                    } footer: {
                        Text("Some target styles are 18+. Verify your age once with Apple's age check to add 3D animal targets to the target picker.")
                            .font(.footnote)
                    }
                }
                Section("Help") {
                    Button("Replay tutorial") {
                        session.resetTutorial()
                        haptics.uiSelect()
                        dismiss()
                    }
                    .accessibilityIdentifier("settings.replayTutorial")
                }
                // Was a hand-rolled About block with `pinline.app/support` and
                // `pinline.app/privacy` — neither host serves those paths, so
                // both rows 404'd, and there was no way to actually write in.
                // MillerKit owns all three now: one real inbox, the one privacy
                // policy, and a version read from the app bundle.
                SupportSection(app: .pinline)
                    .accessibilityIdentifier("settings.support")
                LoveThisAppSection(app: .pinline)
                    .accessibilityIdentifier("settings.love")
                AboutSection(app: .pinline)
                    .accessibilityIdentifier("settings.about")
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showPacks) {
                PackSheet(isPresented: $showPacks)
                    .environmentObject(ageGate)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("settings.done")
                }
            }
            // Post-verification feedback. Success needs no alert (the row
            // disappears and the gated modes appear) but every other
            // outcome explains itself: sub-18 bracket, declined sharing,
            // "no age range on this Apple Account" (with the Settings
            // path to add one), or an app-config error — instead of the
            // old silent no-op the user read as "it's broken".
            .alert(
                "Age Verification",
                isPresented: Binding(
                    get: { ageGate.feedbackMessage != nil },
                    set: { if !$0 { ageGate.clearLastOutcome() } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(ageGate.feedbackMessage ?? "")
            }
        }
    }

}

/// Destination list for the `Fletching` setting. Each row is a full
/// HStack with a coloured swatch + name + checkmark so every option
/// renders its actual shade — not just the first couple whose names
/// happened to match a system tint, which was the user-visible bug
/// in the inline picker.
private struct FletchingColorPickerList: View {
    @Binding var selection: String
    /// Vanes pack owned (or covered). Paid colours stay visible when locked
    /// and open the pack sheet instead of changing the setting.
    let unlocked: Bool
    let onLocked: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            ForEach(FletchingColor.allCases) { c in
                Button {
                    if c.isPaid && !unlocked {
                        onLocked()
                    } else {
                        selection = c.rawValue
                        dismiss()
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "circle.fill")
                            .font(.title3)
                            .foregroundStyle(c.swiftUIColor)
                            .shadow(color: .black.opacity(0.15), radius: 1)
                        Text(c.displayName)
                            .foregroundStyle(.primary)
                        Spacer()
                        if c.isPaid && !unlocked {
                            Image(systemName: "lock.fill").foregroundStyle(.secondary)
                        } else if selection == c.rawValue {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                                .fontWeight(.semibold)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("fletching.option.\(c.rawValue)")
                .accessibilityAddTraits(selection == c.rawValue ? .isSelected : [])
            }
        }
        .navigationTitle("Fletching")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Display names for bow finishes (kept here so the catalog stays UI-free).
enum BowFinishName {
    static func name(_ finish: GearCatalog.BowFinish) -> String {
        switch finish {
        case .matchVanes: return String(localized: "Match vanes")
        case .walnut:     return String(localized: "Walnut")
        case .carbon:     return String(localized: "Carbon")
        case .gold:       return String(localized: "Gold")
        case .teal:       return String(localized: "Teal")
        case .copper:     return String(localized: "Copper")
        }
    }

    static func color(_ finish: GearCatalog.BowFinish) -> Color {
        guard let hex = finish.hex, let v = UInt32(hex, radix: 16) else { return .gray }
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

/// Destination list for the `Bow finish` setting.
private struct BowFinishPickerList: View {
    @Binding var selection: String
    let unlocked: Bool
    let onLocked: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            ForEach(GearCatalog.BowFinish.allCases, id: \.self) { f in
                Button {
                    if f.isPaid && !unlocked {
                        onLocked()
                    } else {
                        selection = f.rawValue
                        dismiss()
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: f.isPaid ? "circle.fill" : "circle.lefthalf.filled")
                            .font(.title3)
                            .foregroundStyle(f.isPaid ? BowFinishName.color(f) : .white)
                        Text(BowFinishName.name(f)).foregroundStyle(.primary)
                        Spacer()
                        if f.isPaid && !unlocked {
                            Image(systemName: "lock.fill").foregroundStyle(.secondary)
                        } else if selection == f.rawValue {
                            Image(systemName: "checkmark").foregroundStyle(.tint).fontWeight(.semibold)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bowFinish.option.\(f.rawValue)")
                .accessibilityAddTraits(selection == f.rawValue ? .isSelected : [])
            }
        }
        .navigationTitle("Bow finish")
        .navigationBarTitleDisplayMode(.inline)
    }
}
