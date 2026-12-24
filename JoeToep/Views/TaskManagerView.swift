// V33 — taakbeheer: wat kost elke tab aan geheugen en processor, en zet hem met één klik in slaap (zoals in Chrome en cra).
import SwiftUI

struct TaskManagerView: View {
    @ObservedObject var workspace: BrowserWorkspace
    @StateObject private var monitor = TaskMonitor()
    @ObservedObject private var sleeper = TabSleeper.shared
    @AppStorage(SleepDelay.key) private var delay = SleepDelay.m30.rawValue
    @State private var hovered: String?
    @State private var working = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.joeToepTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 12)
            Divider().opacity(0.4)
            if monitor.supported || !monitor.rows.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 2) { ForEach(monitor.rows) { row($0) } }.padding(10)
                }
                .scrollIndicators(.never)
            } else {
                Text("This version of the system doesn't share memory figures.").foregroundStyle(.secondary).frame(maxHeight: .infinity)
            }
            Divider().opacity(0.4)
            footer.padding(.horizontal, 20).padding(.vertical, 12)
        }
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
        .accessibilityIdentifier("taskManager")
    }
    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Task Manager").font(.title3.weight(.semibold))
                Text(summary).font(.caption).foregroundStyle(.secondary).monospacedDigit().accessibilityIdentifier("taskManager.summary")
            }
            Spacer()
            Picker("Sort by", selection: $monitor.sort) { ForEach(TaskSort.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().frame(width: 190)
        }
    }
    private var summary: String {
        let asleep = monitor.rows.filter(\.asleep).count
        return [ByteText.megabytes(monitor.total) + " in use", asleep > 0 ? "\(asleep) asleep" : nil,
                sleeper.freed > 0 ? ByteText.megabytes(sleeper.freed) + " given back" : nil].compactMap { $0 }.joined(separator: " · ")
    }
    private func tab(_ row: TaskRow) -> BrowserTab? {
        guard case .tab(let id) = row.kind else { return nil }
        return BrowserWorkspace.registry.allObjects.lazy.compactMap { ws in ws.tabs.first { $0.id == id } }.first
    }
    private func owner(_ row: TaskRow) -> BrowserWorkspace? { tab(row).flatMap { t in BrowserWorkspace.registry.allObjects.first { $0.tabs.contains { $0.id == t.id } } } }
    private func symbol(_ row: TaskRow) -> String {
        switch row.kind {
        case .tab: row.asleep ? "moon.zzz" : "square.on.square"
        case .app: "app"
        case .gpu: "film"
        case .network: "network"
        case .other: "shippingbox"
        }
    }
    @ViewBuilder private func row(_ row: TaskRow) -> some View {
        let isTab = { if case .tab = row.kind { true } else { false } }()
        HStack(spacing: 10) {
            Image(systemName: symbol(row)).frame(width: 20).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).lineLimit(1).foregroundStyle(row.asleep ? .secondary : .primary)
                Text(row.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if isTab, hovered == row.id || alwaysShowsButtons {
                if row.canSleep { iconButton("moon.zzz", "Put to sleep") { act { ws, t in _ = await sleeper.sleep(t, in: ws, force: true) }(row) } }
                iconButton("xmark", "Close tab") { if let ws = owner(row), let t = tab(row) { ws.close(t); monitor.refresh() } }
            }
            Text(row.cpu.map { $0 < 0.05 ? "0%" : String(format: "%.1f%%", $0) } ?? "–").frame(width: 54, alignment: .trailing)
                .foregroundStyle((row.cpu ?? 0) > 50 ? Color.orange : Color.secondary)
            Text(row.memory == 0 ? "–" : ByteText.megabytes(row.memory)).frame(width: 66, alignment: .trailing)
        }
        .font(.callout).monospacedDigit()
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hovered == row.id ? theme.foreground.opacity(0.07) : .clear))
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? row.id : (hovered == row.id ? nil : hovered) }
        .onTapGesture { if let ws = owner(row), let t = tab(row) { ws.select(t); dismiss() } }
        .accessibilityElement(children: .combine)
        .accessibilityAction { if let ws = owner(row), let t = tab(row) { ws.select(t); dismiss() } }
    }
    private var alwaysShowsButtons: Bool {
        #if os(macOS)
        false
        #else
        true
        #endif
    }
    private func iconButton(_ name: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.caption).frame(width: 24, height: 24).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(.secondary).help(help).accessibilityLabel(help)
    }
    private func act(_ work: @escaping (BrowserWorkspace, BrowserTab) async -> Void) -> (TaskRow) -> Void {
        { row in
            guard let ws = owner(row), let t = tab(row) else { return }
            Task { @MainActor in await work(ws, t); try? await Task.sleep(for: .milliseconds(450)); monitor.refresh() }
        }
    }
    private var footer: some View {
        HStack(spacing: 12) {
            Picker("Sleep after", selection: $delay) { ForEach(SleepDelay.allCases) { Text($0.title).tag($0.rawValue) } }.fixedSize()
            Spacer()
            Button(working ? "Working…" : "Sleep Idle Tabs") {
                working = true
                Task { @MainActor in _ = await sleeper.sleepAllIdle(); try? await Task.sleep(for: .milliseconds(450)); monitor.refresh(); working = false }
            }
            .disabled(working || !monitor.rows.contains(where: \.canSleep)).accessibilityIdentifier("taskManager.sleepAll")
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
        }
    }
}

/// Instellingen › Tabs: slapende tabs.
struct SleepSettingsSection: View {
    @AppStorage(SleepDelay.key) private var delay = SleepDelay.m30.rawValue
    @State private var sites = SleepRules.exceptions().sorted()
    var body: some View {
        Section {
            Picker("Put inactive tabs to sleep after", selection: $delay) { ForEach(SleepDelay.allCases) { Text($0.title).tag($0.rawValue) } }
                .settingAnchor("Put inactive tabs to sleep after").accessibilityIdentifier("settings.tabSleep")
            ForEach(sites, id: \.self) { site in
                HStack {
                    Text(site); Spacer()
                    Button { SleepRules.setException(site, false); sites = SleepRules.exceptions().sorted() } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).accessibilityLabel("Let \(site) sleep again")
                }
            }
        } header: { Text("Sleeping tabs") } footer: {
            Text("A sleeping tab gives its memory back and returns to the same place when you open it: a video at the same second, a page with its history and scroll position. Playing, pinned and private tabs, calls and half-filled forms stay awake. To keep a site awake, open Site Settings there.")
        }
        .onAppear { sites = SleepRules.exceptions().sorted() }
    }
}
