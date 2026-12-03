// V27 — Instellingenpagina "Battery & performance".
import SwiftUI

struct PowerSettings: View {
    @ObservedObject private var power = PowerManager.shared

    var body: some View {
        Form {
            Section {
                Picker("Power profile", selection: $power.chosen) {
                    ForEach(PowerProfile.allCases) { p in Label(p.title, systemImage: p.symbol).tag(p) }
                }
                .settingAnchor("Power profile")
                Text(power.chosen.detail).font(.footnote).foregroundStyle(.secondary)
            } header: { Text("Profile") }

            Section {
                LabeledContent("Device", value: power.statusLine)
                LabeledContent("Active now", value: power.effective.title)
                LabeledContent("Video quality", value: power.tuning.qualityCap == .automatic ? "No limit" : power.tuning.qualityCap.title)
                LabeledContent("Background time", value: power.tuning.keepAliveSeconds == 0 ? "Off" : "\(power.tuning.keepAliveSeconds) s")
                Button("Refresh") { power.refresh() }
            } header: { Text("Status") } footer: {
                Text("Too hot always drops to a lighter profile, except with Custom.")
            }

            Section {
                Picker("Highest video quality", selection: $power.custom.qualityCap) {
                    ForEach(PlaybackQualityPreference.allCases) { q in Text(q == .automatic ? "No limit" : q.title).tag(q) }
                }
                .settingAnchor("Highest video quality")
                Toggle("Interface animations", isOn: $power.custom.animations).settingAnchor("Interface animations")
                Toggle("Moving visualizer", isOn: $power.custom.visualizer).settingAnchor("Moving visualizer")
                Stepper(value: $power.custom.keepAliveSeconds, in: PowerTuning.ranges.keepAlive, step: PowerTuning.ranges.step) {
                    Text("Stay awake in the background: \(power.custom.keepAliveSeconds == 0 ? "off" : "\(power.custom.keepAliveSeconds) s")")
                }
                .settingAnchor("Stay awake in the background")
                Toggle("Pause hidden tabs in the background", isOn: $power.custom.pauseHiddenTabsInBackground)
                    .settingAnchor("Pause hidden tabs in the background")
            } header: { Text("Custom profile") } footer: {
                Text(power.chosen == .custom ? "These settings are active now." : "Used when the profile is Custom. Choosing a value here switches nothing until you pick Custom.")
            }
        }
    }
}
