// V27 — Past het batterij-/prestatieprofiel toe.
// Leest batterij, laden, Energiebesparingsmodus en temperatuur; kiest via PowerLogic het geldende profiel en
// zet de knoppen: videoplafond (WebSession.effectiveQuality), animaties (Motion), visualizer, wakker-blijftijd (WidgetBridge).
import Foundation
import Combine
#if os(iOS)
import UIKit
#else
import IOKit.ps
#endif

extension Notification.Name {
    static let joeToepPowerTuningChanged = Notification.Name("JoeToepPowerTuningChanged")
}

@MainActor
final class PowerManager: ObservableObject {
    static let shared = PowerManager()

    enum Key {
        static let profile = "powerProfileV27"
        static let custom = "powerCustomV27"
        // Afgeleide vlaggen die niet-MainActor-code (Motion, de visualizer) direct kan lezen.
        static let animationsOff = "powerAnimationsOffV27"
        static let visualizerOff = "powerVisualizerOffV27"
    }

    @Published private(set) var state = PowerLogic.DeviceState()
    @Published private(set) var effective: PowerProfile = .performance
    @Published private(set) var tuning: PowerTuning = PowerLogic.preset(.performance)
    @Published var chosen: PowerProfile {
        didSet { UserDefaults.standard.set(chosen.rawValue, forKey: Key.profile); recompute() }
    }
    @Published var custom: PowerTuning {
        didSet {
            if let data = try? JSONEncoder().encode(custom) { UserDefaults.standard.set(data, forKey: Key.custom) }
            recompute()
        }
    }

    private var observers: [NSObjectProtocol] = []

    private init() {
        let defaults = UserDefaults.standard
        chosen = PowerProfile(rawValue: defaults.string(forKey: Key.profile) ?? "") ?? .automatic
        custom = (defaults.data(forKey: Key.custom)).flatMap { try? JSONDecoder().decode(PowerTuning.self, from: $0) }
            ?? PowerLogic.preset(.balanced)
        #if os(iOS)
        UIDevice.current.isBatteryMonitoringEnabled = true
        let names: [Notification.Name] = [UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification,
                                          .NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification]
        #else
        // V27: macOS meldt batterijwijzigingen niet; opnieuw lezen bij activeren (geen timer, kost niets).
        let names: [Notification.Name] = [.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification,
                                          Notification.Name("NSApplicationDidBecomeActiveNotification")]
        #endif
        for name in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { PowerManager.shared.refresh() }
            })
        }
        refresh()
    }

    /// Start bij het openen van de app (maakt de singleton aan).
    func start() { refresh() }

    func refresh() {
        state = Self.readDeviceState()
        recompute()
    }

    private func recompute() {
        let result = PowerLogic.tuning(chosen: chosen, custom: custom, state: state)
        let changed = result.tuning != tuning || result.profile != effective
        effective = result.profile; tuning = result.tuning
        UserDefaults.standard.set(!tuning.animations, forKey: Key.animationsOff)
        UserDefaults.standard.set(!tuning.visualizer, forKey: Key.visualizerOff)
        if changed { NotificationCenter.default.post(name: .joeToepPowerTuningChanged, object: nil) }
    }

    /// Voor de instellingenpagina: leesbare status.
    var statusLine: String {
        var parts: [String] = []
        if let level = state.batteryLevel { parts.append("\(Int((level * 100).rounded())) %" + (state.charging ? " charging" : "")) }
        else { parts.append(state.charging ? "on power" : "no battery") }
        if state.lowPowerMode { parts.append("Low Power Mode") }
        parts.append(["cool", "warm", "hot", "critical"][min(max(state.thermal, 0), 3)])
        return parts.joined(separator: " · ")
    }

    static func readDeviceState() -> PowerLogic.DeviceState {
        let info = ProcessInfo.processInfo
        let thermal: Int
        switch info.thermalState {
        case .nominal: thermal = 0
        case .fair: thermal = 1
        case .serious: thermal = 2
        case .critical: thermal = 3
        @unknown default: thermal = 0
        }
        #if os(iOS)
        let device = UIDevice.current
        let level: Double? = device.batteryLevel < 0 ? nil : Double(device.batteryLevel)
        let charging = device.batteryState == .charging || device.batteryState == .full
        return .init(batteryLevel: level, charging: charging, lowPowerMode: info.isLowPowerModeEnabled, thermal: thermal)
        #else
        var level: Double?; var charging = true
        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for source in list {
                guard let d = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                      (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
                if let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 { level = Double(cur) / Double(max) }
                charging = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            }
        }
        return .init(batteryLevel: level, charging: charging, lowPowerMode: info.isLowPowerModeEnabled, thermal: thermal)
        #endif
    }
}
