import SwiftUI
import PinlineCore

struct SettingsView: View {
    @EnvironmentObject private var session: GameSession
    @EnvironmentObject private var audio: AudioManager
    @EnvironmentObject private var haptics: HapticsManager
    @EnvironmentObject private var units: UnitsPreference
    @Environment(\.dismiss) private var dismiss

    /// Persists in UserDefaults under `"pinline.fletchingColor"`, the
    /// same key `FletchingColor.current()` reads at match-creation /
    /// per-shot push time. Stored as the raw string so the iMessage
    /// extension reads it via the same path.
    @AppStorage("pinline.fletchingColor") private var fletchingColor: String = "white"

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
                }
                Section {
                    Picker("Fletching", selection: $fletchingColor) {
                        ForEach(FletchingColor.allCases) { c in
                            Label(c.displayName, systemImage: "circle.fill")
                                .foregroundStyle(c.swiftUIColor)
                                .tag(c.rawValue)
                        }
                    }
                } header: {
                    Text("Arrow")
                } footer: {
                    Text("Colour of the cock vane on your arrow. The two hen vanes stay white per archery convention so you can index the nock by feel.")
                        .font(.footnote)
                }
                Section("Sound") {
                    Toggle("Music", isOn: $audio.musicEnabled)
                    Toggle("Sound effects", isOn: $audio.sfxEnabled)
                }
                Section("Feel") {
                    Toggle("Haptics", isOn: $haptics.enabled)
                }
                Section("Help") {
                    Button("Replay tutorial") {
                        session.resetTutorial()
                        haptics.uiSelect()
                        dismiss()
                    }
                }
                Section("About") {
                    LabeledContent("Version", value: Self.appVersion)
                    Link("Support", destination: URL(string: "https://pinline.app/support")!)
                    Link("Privacy", destination: URL(string: "https://pinline.app/privacy")!)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private static var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }
}
