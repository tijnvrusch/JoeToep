// V29 — Kleine vensters en gedeelde tabmenu's: hernoemen, notities, site-instellingen. Mac, iPhone en iPad.
import SwiftUI
import WebKit

enum WorkspacePanel: Identifiable, Equatable {
    case rename(UUID), note, site, tasks
    var id: String { switch self { case .rename(let t): "rename" + t.uuidString; case .note: "note"; case .site: "site"; case .tasks: "tasks" } }
}

extension BrowserWorkspace {
    /// Losse tabs met dezelfde site in een groep zetten (bestaande groep van die site wordt aangevuld).
    @discardableResult func tidyTabs() -> Int {
        let loose = tabs(in: nil).filter { !$0.isPrivate && !$0.session.showsNewTabPage }
        let found = TidyLogic.groups(loose.map { TidyTab(id: $0.id, url: $0.currentURL) }, minimum: 2)
        guard !found.isEmpty else {
            selected.session.showNotice(.information, "Already tidy", "Two or more loose tabs of the same site become a group.")
            return 0
        }
        batching {
            for bundle in found {
                let members = bundle.ids.compactMap { id in tabs.first { $0.id == id } }
                let name = SiteName.label(bundle.site)
                let group = visibleGroups.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } ?? newGroup(named: name, with: members.first)
                members.forEach { setGroup($0, to: group.id) }
            }
        }
        selected.session.showNotice(.success, "Tabs tidied", "\(found.count) group\(found.count == 1 ? "" : "s") made.")
        return found.count
    }
    @discardableResult func closeDuplicateTabs() -> Int {
        // Vastgezette en spelende tabs sluiten we nooit; ze tellen wel mee als het origineel.
        // V34.2: privétabs doen niet mee: die zijn niet terug te halen, en een gewone tab is er geen kopie van.
        let safe = Set(visibleTabs.filter { $0.pinned || $0.session.isPlaying || $0.session.isInPictureInPicture || split?.contains($0.id) == true }.map(\.id))
        let ids = TidyLogic.duplicates(visibleTabs.filter { !$0.session.showsNewTabPage && !$0.isPrivate }.map { TidyTab(id: $0.id, url: $0.currentURL, lastActive: safe.contains($0.id) ? .distantFuture : $0.lastActive) }, keep: selectedID)
            .filter { !safe.contains($0) && $0 != selectedID }
        batching { for id in ids { if let tab = tabs.first(where: { $0.id == id }) { close(tab) } } }
        selected.session.showNotice(.information, ids.isEmpty ? "No duplicates" : "\(ids.count) duplicate\(ids.count == 1 ? "" : "s") closed", ids.isEmpty ? "" : "Reopen them from Recently closed.")
        return ids.count
    }
    func returnToPinnedPage(_ tab: BrowserTab) {
        guard let url = tab.pinnedURL else { return }
        tab.session.load(url); select(tab)
    }
    func copyMarkdown(_ tab: BrowserTab? = nil) {
        let tab = tab ?? selected
        guard let url = tab.currentURL else { return }
        Clipboard.copy(text: LinkFormat.markdown(title: tab.fullTitle, url: url))
        tab.session.showNotice(.success, "Copied as Markdown", tab.fullTitle)
    }
}

/// Het menu van één tab: overal hetzelfde (zijbalk, tabbalk, tabbladoverzicht).
struct TabMenu: View {
    @ObservedObject var workspace: BrowserWorkspace
    @ObservedObject var tab: BrowserTab
    /// Zijbalk: een nieuwe groep meteen hernoemen.
    var onNewGroup: ((TabGroup) -> Void)? = nil
    /// V34.3: het tab-overzicht kan sluiten hiermee ongedaan maken.
    var closing: (() -> Void) -> Void = { $0() }
    @ObservedObject private var library = BrowserLibrary.shared
    @AppStorage(V26Prefs.Key.spacesEnabled) private var spacesEnabled = true
    @AppStorage(V26Prefs.Key.splitEnabled) private var splitEnabled = true

    private var splitOffered: Bool {
        #if os(iOS)
        splitEnabled && UIDevice.current.userInterfaceIdiom != .phone
        #else
        splitEnabled
        #endif
    }

    /// V34.4: de stand van déze tab, voor de namen uit de gedeelde lijst.
    private var context: ActionContext {
        var c = ActionContext(); c.pinned = tab.pinned; c.muted = tab.session.isTabMuted; c.savedForLater = library.isSavedForLater(tab.currentURL); return c
    }

    var body: some View {
        let context = context
        Section {
            Button { workspace.togglePin(tab) } label: { BrowserAction.pinTab.label(context) }
            if tab.leftPinnedPage { Button { workspace.returnToPinnedPage(tab) } label: { BrowserAction.backToPinnedPage.label() } }
            Button { workspace.panel = .rename(tab.id) } label: { BrowserAction.renameTab.label() }
            Button { tab.session.toggleTabMuted() } label: { BrowserAction.muteTab.label(context) }
            // V34: slapen of wekken zonder taakbeheer.
            if tab.session.isAsleep {
                Button { tab.session.wake(play: false) } label: { Label("Wake Up", systemImage: "sun.max") }
            } else if SleepRules.allowed(TabSleeper.shared.candidate(tab, in: workspace), exceptions: []) {
                Button { Task { @MainActor in _ = await TabSleeper.shared.sleep(tab, in: workspace, force: true) } } label: { Label("Put to Sleep", systemImage: "moon.zzz") }
            }
            Button { workspace.duplicate(tab) } label: { BrowserAction.duplicateTab.label() }
        }
        Section {
            Menu("Move to Group") {
                Button("New Group…") { let g = workspace.newGroup(with: tab); onNewGroup?(g) }
                ForEach(workspace.visibleGroups) { g in Button(g.name) { workspace.setGroup(tab, to: g.id) } }
                if tab.groupID != nil { Divider(); Button("Remove from Group") { workspace.setGroup(tab, to: nil) } }
            }
            if spacesEnabled && workspace.spaces.count > 1 {
                Menu("Move to Space") {
                    ForEach(workspace.spaces) { space in
                        Button(space.name) { withAnimation(Motion.quick()) { workspace.moveTab(tab, toSpace: space.id) } }.disabled(space.id == workspace.spaceID(of: tab))
                    }
                }
            }
            if splitOffered && tab.id != workspace.selectedID {
                Button { withAnimation(Motion.quick(0.22)) { workspace.openSplit(with: tab) } } label: { Label("Open in Split View", systemImage: "rectangle.split.2x1") }
            }
            if !workspace.otherDevices.isEmpty {
                Menu("Continue on…") { ForEach(workspace.otherDevices, id: \.id) { d in Button(d.name) { workspace.continuePlayback(of: tab, on: d.id) } } }
            }
        }
        if let url = tab.currentURL {
            Section {
                Button { workspace.selected.session.copyLink(url) } label: { BrowserAction.copyLink.label() }
                Button { workspace.copyMarkdown(tab) } label: { BrowserAction.copyMarkdown.label() }
                ShareLink(item: url) { BrowserAction.share.label() }
            }
        }
        if let url = tab.currentURL, ["http", "https"].contains(url.scheme ?? "") {   // V34.3
            Section {
                Button { workspace.toggleSavedForLater(tab) } label: { BrowserAction.saveForLater.label(context) }
                Button { closing { workspace.saveForLaterAndClose([tab]) } } label: { Label("Save for Later & Close", systemImage: "archivebox") }
            }
        }
        Section {
            Button(role: .destructive) { closing { workspace.close(tab) } } label: { BrowserAction.closeTab.label() }
            Button { closing { workspace.closeOthers(tab) } } label: { BrowserAction.closeOtherTabs.label() }
        }
    }
}

struct PanelSheet: View {
    @ObservedObject var workspace: BrowserWorkspace
    let panel: WorkspacePanel
    @Environment(\.joeToepTheme) private var theme
    var body: some View {
        Group {
            switch panel {
            case .rename(let id): if let tab = workspace.tabs.first(where: { $0.id == id }) { RenameSheet(workspace: workspace, tab: tab) }
            case .note: NoteSheet(workspace: workspace, tab: workspace.selected)
            case .site: SiteSheet(workspace: workspace, session: workspace.selected.session)
            case .tasks: TaskManagerView(workspace: workspace)
            }
        }
        #if os(macOS)
        .frame(minWidth: panel == .tasks ? 620 : 400, idealWidth: panel == .tasks ? 680 : 440, minHeight: isRename ? 130 : (panel == .tasks ? 480 : 380))
        #else
        .presentationDetents(isRename ? [.height(230)] : [.medium, .large]).presentationDragIndicator(.visible)
        .presentationBackground(theme.background)   // dekkend: rustig boven elke pagina
        #endif
    }
    private var isRename: Bool { if case .rename = panel { true } else { false } }
}

private struct RenameSheet: View {
    @ObservedObject var workspace: BrowserWorkspace
    let tab: BrowserTab
    @State private var name = ""
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Rename Tab").font(.headline)
            TextField(tab.fullTitle, text: $name).textFieldStyle(.plain).padding(.horizontal, 14).frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.primary.opacity(0.08)))   // V34.1
                .focused($focused).onSubmit(save).accessibilityIdentifier("rename.field")
            HStack {
                if tab.customTitle != nil { Button("Use Page Title") { tab.rename(to: nil); workspace.saveTabs(); dismiss() } }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Rename", action: save).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).accessibilityIdentifier("rename.save")
            }
        }
        .padding(24)
        .onAppear { name = tab.customTitle ?? tab.title; DispatchQueue.main.async { focused = true } }
    }
    private func save() { tab.rename(to: name); workspace.saveTabs(); dismiss() }
}

@MainActor final class NoteStore: ObservableObject {
    static let shared = NoteStore()
    @Published private(set) var notes = PageNotes.load()
    func text(for url: URL?) -> String { SiteName.pageKey(url).flatMap { key in notes.first { $0.id == key }?.text } ?? "" }
    func set(_ text: String, title: String, url: URL) { notes = PageNotes.setting(text, title: title, url: url, in: notes); PageNotes.save(notes) }
}

private struct NoteSheet: View {
    @ObservedObject var workspace: BrowserWorkspace
    let tab: BrowserTab
    @ObservedObject private var store = NoteStore.shared
    @State private var text = ""
    @State private var url: URL?
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                if let url {
                    Section {
                        TextEditor(text: $text).frame(minHeight: 130).focused($focused).accessibilityIdentifier("note.field")
                    } header: { Text(tab.fullTitle).lineLimit(1) } footer: { Text("Saved on this device, for this page: \(url.host ?? "").") }
                } else { Text("Open a page to add a note.").foregroundStyle(.secondary) }
                let others = store.notes.filter { $0.id != SiteName.pageKey(url) }
                if !others.isEmpty {
                    Section("All Notes") {
                        ForEach(others) { note in
                            Button { save(); workspace.addTab(url: note.url); dismiss() } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(note.title).lineLimit(1)
                                    Text(note.text).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu { Button("Delete", role: .destructive) { store.set("", title: "", url: note.url) } }
                            .swipeActions { Button("Delete", role: .destructive) { store.set("", title: "", url: note.url) } }
                        }
                    }
                }
            }
            .formStyle(.grouped).scrollContentBackground(.hidden).navigationTitle("Note")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .onAppear { url = tab.currentURL; text = store.text(for: url); DispatchQueue.main.async { focused = true } }
        .onDisappear(perform: save)   // ook bewaren als je het venster wegveegt
    }
    private func save() { if let url, text != store.text(for: url) { store.set(text, title: tab.fullTitle, url: url) } }
}

private struct SiteSheet: View {
    @ObservedObject var workspace: BrowserWorkspace
    @ObservedObject var session: WebSession
    @State private var rules = SiteRules.load()
    @State private var confirmClear = false
    @AppStorage(V26Prefs.Key.spacesEnabled) private var spacesEnabled = true
    @Environment(\.dismiss) private var dismiss
    // V34.3.1: het adres dat je ziet, ook als de pagina (nog) niet geladen is of niet opende.
    private var host: String { session.shownURL?.host ?? "" }
    private var site: String { SiteRules.clean(host) }
    private var sleepSite: String { SiteName.site(session.shownURL) ?? site }
    @State private var neverSleeps = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if session.currentURL != nil {   // V34.3.1: van een pagina die niet geladen is, weten we dit nog niet
                        let secure = session.currentURL?.scheme == "https" && session.webView.hasOnlySecureContent
                        HStack(spacing: 6) {
                            Text("Connection"); Spacer()
                            Image(systemName: secure ? "lock.fill" : "lock.open").font(.caption)
                            Text(secure ? "Secure" : "Not fully secure")
                        }
                        .foregroundStyle(secure ? Color.primary : Color.orange)
                    }
                    Picker("Website", selection: Binding(get: { session.effectivePresentation == .desktop }, set: { session.requestSite($0 ? .desktop : .mobile) })) {
                        Text("Mobile").tag(false); Text("Desktop").tag(true)
                    }
                    LabeledContent("Zoom") {
                        HStack(spacing: 14) {
                            Button { session.zoom(by: -0.1) } label: { Image(systemName: "minus") }
                            Text("\(Int((session.effectiveZoom * 100).rounded()))%").monospacedDigit().frame(minWidth: 46)
                            Button { session.zoom(by: 0.1) } label: { Image(systemName: "plus") }
                        }.buttonStyle(.borderless)
                    }
                    if !site.isEmpty { Toggle("Never put to sleep", isOn: Binding(get: { neverSleeps }, set: { neverSleeps = $0; SleepRules.setException(sleepSite, $0) })) }   // V33
                    Toggle("Mute this tab", isOn: Binding(get: { session.isTabMuted }, set: { session.setTabMuted($0) }))
                } header: { Text(site) }
                if spacesEnabled && workspace.spaces.count > 1 && !site.isEmpty {   // V34.3.1: een nieuw tabblad heeft geen site
                    Section {
                        Picker("Always open in", selection: Binding(
                            get: { rules.first { $0.site == site }.flatMap { r in workspace.spaces.contains { $0.id == r.spaceID } ? r.spaceID : nil } },
                            set: { id in
                                rules.removeAll { $0.site == site }
                                if let id { rules.append(SiteRule(site: site, spaceID: id)) }
                                SiteRules.save(rules)
                            })) {
                            Text("Current Space").tag(UUID?.none)
                            ForEach(workspace.spaces) { Text($0.name).tag(Optional($0.id)) }
                        }
                    } footer: { Text("New tabs for \(site) open in this Space.") }
                }
                if !site.isEmpty {
                    Section {
                        Button("Clear Data for This Site…", role: .destructive) { confirmClear = true }
                    } footer: { Text("Removes cookies and stored data, so you will be signed out here. Other sites are not affected.") }
                }
            }
            .formStyle(.grouped).scrollContentBackground(.hidden).navigationTitle("Site Settings")
            .onAppear { neverSleeps = SleepRules.exceptions().contains(sleepSite) }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Clear data for \(site)?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear and Reload", role: .destructive) { session.clearSiteData(); dismiss() }
            }
        }
    }
}

extension WebSession {
    /// Cookies en opslag van alleen deze site wissen en opnieuw laden.
    func clearSiteData() {
        guard let site = SiteName.site(shownURL) else { return }
        let store = webView.configuration.websiteDataStore, types = WKWebsiteDataStore.allWebsiteDataTypes()
        store.fetchDataRecords(ofTypes: types) { [weak self] records in
            let mine = records.filter { $0.displayName == site || site.hasSuffix("." + $0.displayName) }
            store.removeData(ofTypes: types, for: mine) {
                self?.showNotice(.success, "Data cleared", site); self?.reload()
            }
        }
    }
    /// Wat je nu ziet als afbeelding op het klembord.
    func copyScreenshot() {
        webView.takeSnapshot(with: nil) { [weak self] image, _ in
            guard let self else { return }
            guard let image else { self.showNotice(.information, "No screenshot", "Try again once the page has loaded."); return }
            #if os(macOS)
            NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([image])
            #else
            UIPasteboard.general.image = image
            #endif
            self.showNotice(.success, "Screenshot copied", "Paste it anywhere.")
        }
    }
    #if os(iOS)
    func sharePDF() {
        exportPDF { [weak self] url in
            guard let self else { return }
            guard let url else { self.showNotice(.information, "Could not make a PDF", "Try again once the page has loaded."); return }
            let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            var top = self.webView.window?.rootViewController
            while let next = top?.presentedViewController { top = next }
            sheet.popoverPresentationController?.sourceView = top?.view
            top?.present(sheet, animated: true)
        }
    }
    #endif
}

/// V29.2: kort zichtbaar bij het wisselen van Space.
struct SpaceToast: View {
    let space: BrowserSpace
    @Environment(\.joeToepTheme) private var theme
    var body: some View {
        HStack(spacing: 8) {
            SpaceIcon(space: space, active: true, size: 20)
            Text(space.name).font(.callout.weight(.semibold)).lineLimit(1)
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .joeToepGlass(in: Capsule())
        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
        .accessibilityElement(children: .combine)
    }
}
