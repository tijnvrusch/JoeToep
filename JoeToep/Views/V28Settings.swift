// V28 — Instellingen voor Ctrl-Tab-overzicht en de nieuwe browserfuncties.
import SwiftUI

struct V28Settings: View {
    @AppStorage("tabSwitcherOverviewV28") private var overview = true
    @AppStorage("tabSwitcherCardWidthV28") private var cardWidth = 260.0
    @AppStorage("tabSwitcherMaxCardsV28") private var maxCards = 12

    @AppStorage(Air.key) private var spacing = 1.0
    @AppStorage(Air.cardKey) private var floatingPage = true
    @AppStorage(Air.cardRadiusKey) private var radius = 12.0
    @AppStorage(Air.quietKey) private var quiet = true
    @AppStorage(Air.mediaButtonsKey) private var mediaButtons = true
    @AppStorage(Air.hintsKey) private var hints = false
    @AppStorage(Air.overlayWidthKey) private var overlayWidth = 700.0

    #if os(macOS)
    @AppStorage(MacInstantFullscreen.modeKey) private var instantFullscreen = MacInstantFullscreen.Mode.all
    #endif

    /// V29: op de iPhone bestaan zijbalk, overlaybreedte en het Ctrl-Tab-overzicht niet.
    static var phone: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }
    var body: some View {
        Form {
            Section {
                LabeledContent("Interface spacing") {
                    HStack {
                        Image(systemName: "rectangle.compress.vertical").foregroundStyle(.secondary)
                        Slider(value: $spacing, in: Air.range, step: 0.05) { Text("Interface spacing") }.labelsHidden().frame(maxWidth: 200)
                        Image(systemName: "rectangle.expand.vertical").foregroundStyle(.secondary)
                    }
                }
                .settingAnchor("Interface spacing")
                Toggle("Floating page", isOn: $floatingPage).settingAnchor("Floating page")
                if floatingPage { Stepper("Corner radius: \(Int(radius))", value: $radius, in: 0...24, step: 2).settingAnchor("Corner radius") }
                if !Self.phone {
                    Toggle("Quiet sidebar", isOn: $quiet).settingAnchor("Quiet sidebar")
                    Toggle("Media buttons only on pages with media", isOn: $mediaButtons).settingAnchor("Media buttons only on pages with media")
                }
            } header: { Text("Look & spacing") } footer: {
                Text(Self.phone ? "Spacing changes the search overlay. Floating page gives the page round corners above the bar."
                     : "Spacing changes the sidebar and the new tab overlay together. Quiet sidebar shows ✕, Clear and ⋯ only while you point at it.")
            }
            #if os(macOS)
            Section {
                Picker("Fullscreen speed", selection: $instantFullscreen) {
                    ForEach(MacInstantFullscreen.Mode.allCases) { Text($0.title).tag($0) }
                }
                .settingAnchor("Fullscreen speed")
            } header: { Text("Fullscreen") } footer: {
                Text("Instant fills the screen right away, without sliding to a separate Space — also when the JoeToep window is already full screen. A change applies to the next page you open.")
            }
            #endif
            if !Self.phone {
            Section("New tab overlay") {
                LabeledContent("Overlay width") {
                    Slider(value: $overlayWidth, in: 520...960, step: 20) { Text("Overlay width") }.labelsHidden().frame(maxWidth: 200)
                }
                .settingAnchor("Overlay width")
                Toggle("Keyboard hints", isOn: $hints).settingAnchor("Keyboard hints")
            }
            Section {
                Toggle("Ctrl-Tab overview", isOn: $overview).settingAnchor("Ctrl-Tab overview")
                if overview {
                    LabeledContent("Preview size") {
                        Slider(value: $cardWidth, in: 180...380, step: 20) { Text("Preview size") }
                            .frame(maxWidth: 220)
                    }
                    .settingAnchor("Preview size")
                    Stepper("Tabs shown: \(maxCards)", value: $maxCards, in: 4...30).settingAnchor("Tabs shown")
                }
            } header: { Text("Tab switcher") } footer: {
                Text("Hold Ctrl and tap Tab to walk through your tabs in recently-used order; ⇧ goes back, Esc cancels, letting go of Ctrl opens the highlighted tab. Off: every Tab switches immediately.")
            }
            }
            if !Self.phone {
            Section("Shortcuts") {
                LabeledContent("Show all tabs", value: "⌥⌘T")
                LabeledContent("Mute / unmute tab", value: "⌃M")
                LabeledContent("Reader view", value: "⌥⌘R")
                LabeledContent("Save for later", value: "⇧⌘L")
                LabeledContent("Loop video", value: "⌥L")
                LabeledContent("Close other tabs", value: "⌥⌘W")
                LabeledContent("Downloads", value: "⌥⌘L")
                #if os(macOS)
                LabeledContent("Print / Export as PDF", value: "⌘P / ⇧⌘P")
                #endif
            }
            }
        }
    }
}
