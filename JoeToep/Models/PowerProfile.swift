// V27 — Batterij- en prestatieprofielen.
// Pure logica (alleen Foundation): welk profiel geldt nu en wat betekent dat voor de knoppen van de app.
// De toepassing (batterij uitlezen, voorkeuren schrijven) zit in Support/PowerManager.swift.
import Foundation

enum PowerProfile: String, CaseIterable, Codable, Sendable, Identifiable {
    case automatic, performance, balanced, batterySaver, ultraSaver, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .performance: return "Performance"
        case .balanced: return "Balanced"
        case .batterySaver: return "Battery saver"
        case .ultraSaver: return "Ultra saver"
        case .custom: return "Custom"
        }
    }
    var symbol: String {
        switch self {
        case .automatic: return "wand.and.stars"
        case .performance: return "bolt.fill"
        case .balanced: return "scalemass.fill"
        case .batterySaver: return "battery.50percent"
        case .ultraSaver: return "battery.25percent"
        case .custom: return "slider.horizontal.3"
        }
    }
    var detail: String {
        switch self {
        case .automatic: return "Picks a profile from battery level, charging, Low Power Mode and temperature."
        case .performance: return "Highest quality, every animation, the iPhone stays ready for the Live Activity the longest."
        case .balanced: return "Full HD at most, all animations; a good everyday choice."
        case .batterySaver: return "720p at most, no visualizer, quicker animations off, shorter background time."
        case .ultraSaver: return "480p at most, no animations or visualizer, the iPhone sleeps as soon as possible."
        case .custom: return "Your own choice for every setting below."
        }
    }
}

/// Wat een profiel concreet doet. Elk veld is ook los in te stellen (profiel "Custom").
struct PowerTuning: Equatable, Codable, Sendable {
    /// Hoogste videokwaliteit die gevraagd wordt (`.automatic` = geen plafond).
    var qualityCap: PlaybackQualityPreference
    /// Animaties in de interface.
    var animations: Bool
    /// Bewegende audiovisualizer achter de bediening.
    var visualizer: Bool
    /// Hoe lang (seconden) de iPhone na het wegleggen wakker blijft om de Live Activity/sync te bedienen; 0 = niet.
    var keepAliveSeconds: Int
    /// Pauzeer video's in tabs die niet in beeld zijn als je de app wegzet (audio in PiP/achtergrond blijft).
    var pauseHiddenTabsInBackground: Bool

    static let ranges = (keepAlive: 0...600, step: 15)
}

enum PowerLogic {
    static func preset(_ profile: PowerProfile) -> PowerTuning {
        switch profile {
        case .performance, .automatic, .custom:
            return PowerTuning(qualityCap: .automatic, animations: true, visualizer: true, keepAliveSeconds: 300, pauseHiddenTabsInBackground: false)
        case .balanced:
            return PowerTuning(qualityCap: .p1080, animations: true, visualizer: true, keepAliveSeconds: 180, pauseHiddenTabsInBackground: false)
        case .batterySaver:
            return PowerTuning(qualityCap: .p720, animations: true, visualizer: false, keepAliveSeconds: 60, pauseHiddenTabsInBackground: true)
        case .ultraSaver:
            return PowerTuning(qualityCap: .p480, animations: false, visualizer: false, keepAliveSeconds: 0, pauseHiddenTabsInBackground: true)
        }
    }

    /// De toestand van het apparaat die "Automatic" gebruikt.
    struct DeviceState: Equatable, Sendable {
        var batteryLevel: Double?        // 0…1, nil = onbekend / geen batterij (desktop-Mac)
        var charging: Bool
        var lowPowerMode: Bool
        var thermal: Int                 // 0 nominal, 1 fair, 2 serious, 3 critical
        init(batteryLevel: Double? = nil, charging: Bool = false, lowPowerMode: Bool = false, thermal: Int = 0) {
            self.batteryLevel = batteryLevel; self.charging = charging; self.lowPowerMode = lowPowerMode; self.thermal = thermal
        }
    }

    /// Welk profiel er nu echt geldt. Te warm gaat altijd voor (behalve bij Custom: dan beslis je zelf).
    static func effectiveProfile(_ chosen: PowerProfile, _ state: DeviceState) -> PowerProfile {
        if chosen == .custom { return .custom }
        if state.thermal >= 3 { return .ultraSaver }
        guard chosen == .automatic else {
            return state.thermal >= 2 && chosen == .performance ? .balanced : chosen
        }
        if state.thermal >= 2 { return .batterySaver }
        if state.lowPowerMode { return .batterySaver }
        if state.charging || state.batteryLevel == nil { return .performance }
        let level = state.batteryLevel ?? 1
        if level < 0.15 { return .ultraSaver }
        if level < 0.35 { return .batterySaver }
        if level < 0.70 { return .balanced }
        return .performance
    }

    static func tuning(chosen: PowerProfile, custom: PowerTuning, state: DeviceState) -> (profile: PowerProfile, tuning: PowerTuning) {
        let profile = effectiveProfile(chosen, state)
        return (profile, profile == .custom ? clamp(custom) : preset(profile))
    }

    static func clamp(_ t: PowerTuning) -> PowerTuning {
        var c = t
        c.keepAliveSeconds = min(max(c.keepAliveSeconds, PowerTuning.ranges.keepAlive.lowerBound), PowerTuning.ranges.keepAlive.upperBound)
        return c
    }

    /// Videokwaliteit met plafond. `.automatic` als wens = "zo hoog als kan" → dan geldt het plafond.
    static func cap(_ wanted: PlaybackQualityPreference, to cap: PlaybackQualityPreference) -> PlaybackQualityPreference {
        guard cap != .automatic else { return wanted }
        guard wanted != .automatic else { return cap }
        let order = PlaybackQualityPreference.allCases
        let w = order.firstIndex(of: wanted) ?? 0, c = order.firstIndex(of: cap) ?? 0
        return w <= c ? wanted : cap
    }
}
