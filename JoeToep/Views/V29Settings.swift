// V29 — Instellingen voor de nieuwe browserfuncties: iPhone-balk, zoekwoorden, siteregels en koppelingen.
import SwiftUI

enum V29Prefs {
    static let externalPeek = "externalLinksInPeekV29"
    static let sidebarSwipe = "sidebarSwipeV29"
    static var opensExternalInPeek: Bool { UserDefaults.standard.bool(forKey: externalPeek) }
}

struct V29Settings: View {
    @AppStorage(V29Prefs.externalPeek) private var externalPeek = false
    @AppStorage(V29Prefs.sidebarSwipe) private var sidebarSwipe = true
    #if os(iOS)
    @AppStorage(PhoneLayout.key) private var simpleBar = true
    @AppStorage(PhoneNowPlaying.key) private var miniPlayer = true
    #endif
    @State private var shortcuts = SearchShortcuts.load()
    @State private var rules = SiteRules.load()
    @State private var spaces = SpaceStore.load()
    @State private var newSite = ""

    var body: some View {
        Form {
            #if os(iOS)
            if UIDevice.current.userInterfaceIdiom == .phone {
                Section {
                    Toggle("One simple bar", isOn: $simpleBar).settingAnchor("One simple bar")
                    Toggle("Mini player above the bar", isOn: $miniPlayer).settingAnchor("Mini player above the bar")   // V34
                } header: { Text("iPhone") } footer: {
                    Text("One bar at the bottom: tap the address to search, swipe it left or right to switch tabs, swipe up for all tabs. Off: tabs at the top and every button at the bottom.")
                }
            }
            #endif
            Section {
                Toggle("Open links from other apps in Peek", isOn: $externalPeek).settingAnchor("Open links from other apps in Peek")
                #if os(macOS)
                Toggle("Swipe the sidebar to switch Spaces", isOn: $sidebarSwipe).settingAnchor("Swipe the sidebar to switch Spaces")
                #endif
            } header: { Text("Links & gestures") } footer: {
                Text("Peek shows a page in a floating window. Close it and nothing is left behind, or turn it into a tab.")
            }
            Section {
                ForEach($shortcuts) { $item in
                    HStack(spacing: 10) {
                        TextField("key", text: $item.keyword).frame(width: 52).autocorrectionDisabled()
                        TextField("Name", text: $item.name).frame(width: 96)
                        TextField("https://…%s", text: $item.template).autocorrectionDisabled().foregroundStyle(.secondary)
                        Button { shortcuts.removeAll { $0.id == item.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).accessibilityLabel("Remove \(item.name)")
                    }
                    .labelsHidden()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                }
                HStack {
                    Button("Add") { shortcuts.append(SearchShortcut(keyword: "", name: "New", template: "https://example.com/search?q=%s")) }
                    Spacer()
                    Button("Restore Defaults") { shortcuts = SearchShortcuts.defaults }
                }.buttonStyle(.borderless)
            } header: { Text("Search shortcuts").settingAnchor("Search shortcuts") } footer: {
                Text("Type the key and a space in the search bar: “w otters” searches Wikipedia. %s is where your words go.")
            }
            Section {
                ForEach(rules) { rule in
                    HStack {
                        Text(rule.site)
                        Spacer()
                        Text(spaces.first { $0.id == rule.spaceID }?.name ?? "Deleted Space").foregroundStyle(.secondary)
                        Button { rules.removeAll { $0.id == rule.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).accessibilityLabel("Remove \(rule.site)")
                    }
                }
                HStack {
                    TextField("example.com", text: $newSite).autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never).keyboardType(.URL)
                        #endif
                    Menu("Add to…") {
                        ForEach(spaces) { space in
                            Button(space.name) {
                                let site = SiteRules.clean(newSite); guard !site.isEmpty else { return }
                                rules.removeAll { $0.site == site }; rules.append(SiteRule(site: site, spaceID: space.id)); newSite = ""
                            }
                        }
                    }
                    .fixedSize().disabled(newSite.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: { Text("Sites and Spaces").settingAnchor("Sites and Spaces") } footer: {
                Text("New tabs for these sites always open in the Space you choose.")
            }
            #if os(macOS)
            Section("Shortcuts") {
                LabeledContent("Copy link as Markdown", value: "⌥⇧⌘C")
                LabeledContent("Copy screenshot", value: "⇧⌘2")
                LabeledContent("Note for this page", value: "⌥⌘N")
                LabeledContent("Rename tab", value: "⌥⌘E")
            }
            #endif
        }
        .formStyle(.grouped)
        .onChange(of: shortcuts) { _, list in SearchShortcuts.save(list) }
        .onChange(of: rules) { _, list in SiteRules.save(list) }
    }
}
