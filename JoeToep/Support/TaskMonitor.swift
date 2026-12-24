// V33 — cijfers voor het taakbeheer: geheugen en processor per tab. Meet alleen zolang het scherm open staat.
import Foundation
import WebKit

struct TaskRow: Identifiable, Equatable {
    enum Kind: Equatable { case tab(UUID), app, gpu, network, other }
    var id: String
    var kind: Kind
    var title: String
    var detail: String
    var memory: UInt64 = 0
    var cpu: Double?
    var asleep = false
    var canSleep = false
}
enum TaskSort: String, CaseIterable, Identifiable { case memory = "Memory", cpu = "CPU", name = "Name"; var id: String { rawValue } }

@MainActor
final class TaskMonitor: ObservableObject {
    @Published private(set) var rows: [TaskRow] = []
    @Published private(set) var total: UInt64 = 0
    @Published var sort: TaskSort = .memory { didSet { rows = Self.sorted(rows, by: sort) } }
    private var meter = CPUMeter()
    private var loop: Task<Void, Never>?
    var supported: Bool { !JTWebProcesses().isEmpty }

    func start() {
        guard loop == nil else { return }
        loop = Task { @MainActor [weak self] in
            while !Task.isCancelled { self?.refresh(); try? await Task.sleep(for: .seconds(1.5)) }
        }
    }
    func stop() { loop?.cancel(); loop = nil }

    static func sorted(_ rows: [TaskRow], by sort: TaskSort) -> [TaskRow] {
        rows.sorted { a, b in
            switch sort {
            case .memory: a.memory != b.memory ? a.memory > b.memory : a.id < b.id
            case .cpu: (a.cpu ?? -1) != (b.cpu ?? -1) ? (a.cpu ?? -1) > (b.cpu ?? -1) : a.id < b.id
            case .name: a.title.localizedCaseInsensitiveCompare(b.title) != .orderedSame ? a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending : a.id < b.id
            }
        }
    }
    func refresh(now: Date = Date()) {
        var list: [TaskRow] = [], pids: Set<Int32> = []
        let web = JTWebProcesses()
        var claimed: Set<Int32> = []
        func numbers(_ e: [String: Any]) -> (pid: Int32, memory: UInt64, cpu: Double?) {
            let pid = (e["pid"] as? NSNumber)?.int32Value ?? 0
            pids.insert(pid)
            return (pid, (e["memory"] as? NSNumber)?.uint64Value ?? 0, meter.percent(pid: pid, seconds: (e["cpu"] as? NSNumber)?.doubleValue ?? 0, now: now))
        }
        let measured = web.map { (numbers($0), $0["views"] as? [WKWebView] ?? []) }
        for ws in BrowserWorkspace.registry.allObjects {
            for tab in ws.tabs {
                let s = tab.session, host = tab.currentURL?.host?.replacingOccurrences(of: "www.", with: "") ?? "New tab"
                var row = TaskRow(id: tab.id.uuidString, kind: .tab(tab.id), title: tab.title.isEmpty ? host : tab.title, detail: host, asleep: s.isAsleep)
                if let hit = measured.first(where: { $0.1.contains(s.webView) }), !s.isAsleep {
                    // Delen tabs één proces, dan telt het geheugen maar één keer mee.
                    if claimed.insert(hit.0.pid).inserted { row.memory = hit.0.memory; row.cpu = hit.0.cpu } else { row.detail = host + " · shares a process" }
                }
                if s.isPlaying { row.detail = "Playing · " + host } else if s.isAsleep { row.detail = "Asleep · " + host } else if !s.hasLoadedContent { row.detail = "Not loaded · " + host }
                row.canSleep = SleepRules.allowed(TabSleeper.shared.candidate(tab, in: ws), exceptions: [])
                list.append(row)
            }
        }
        let rest = measured.filter { !claimed.contains($0.0.pid) }
        if !rest.isEmpty {
            list.append(TaskRow(id: "other", kind: .other, title: "WebKit standby", detail: "\(rest.count) spare process\(rest.count == 1 ? "" : "es")",
                                memory: rest.reduce(0) { $0 + $1.0.memory }, cpu: rest.compactMap(\.0.cpu).reduce(0, +)))
        }
        for e in JTHelperProcesses() {
            let n = numbers(e), gpu = e["kind"] as? String == "gpu"
            list.append(TaskRow(id: gpu ? "gpu" : "network\(n.pid)", kind: gpu ? .gpu : .network, title: gpu ? "Video & graphics" : "Network", detail: "Shared by all tabs", memory: n.memory, cpu: n.cpu))
        }
        let own = Self.ownUsage(); pids.insert(0)
        list.append(TaskRow(id: "app", kind: .app, title: "JoeToep", detail: "The app itself", memory: own.memory, cpu: meter.percent(pid: 0, seconds: own.cpu, now: now)))
        meter.keep(pids)
        rows = Self.sorted(list, by: sort)
        total = list.reduce(0) { $0 + $1.memory }
    }
    static func ownUsage() -> (memory: UInt64, cpu: Double) {
        var info = task_vm_info_data_t(); var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { p in p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        var r = rusage(); getrusage(RUSAGE_SELF, &r)
        let s = { (t: timeval) in Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return (info.phys_footprint, s(r.ru_utime) + s(r.ru_stime))
    }
}
