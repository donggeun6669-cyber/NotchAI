import Foundation
import Observation

/// Optional features. The four tools in More are always visible together.
@MainActor
@Observable
final class NotchFeatures {
    enum Feature: String, CaseIterable, Identifiable {
        case calendar
        case launcher
        case agents
        /// RunCat Neo's cat in the menu bar, running as fast as the CPU is busy (2026-11-09).
        case runCat

        var id: String { rawValue }

        var label: String {
            switch self {
            case .calendar: "달력 · 오늘 할 일"
            case .launcher: "자주 가는 곳"
            case .agents: "Claude · GPT 상태"
            case .runCat: "메뉴바 고양이 (CPU)"
            }
        }

        var isOnByDefault: Bool { self == .launcher || self == .runCat }
    }

    private(set) var enabled: Set<Feature>
    /// Called after a feature is switched, to start or stop what it runs.
    @ObservationIgnored var onChange: ((Feature, Bool) -> Void)?

    @ObservationIgnored private let defaults: UserDefaults?

    /// `defaults: nil` keeps the switches in memory only (tests).
    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        enabled = Set(Feature.allCases.filter {
            defaults?.object(forKey: Self.key($0)) as? Bool ?? $0.isOnByDefault
        })
    }

    static func key(_ feature: Feature) -> String { "show." + feature.rawValue }

    func isOn(_ feature: Feature) -> Bool { enabled.contains(feature) }

    func set(_ feature: Feature, _ on: Bool) {
        guard on != isOn(feature) else { return }
        if on { enabled.insert(feature) } else { enabled.remove(feature) }
        defaults?.set(on, forKey: Self.key(feature))
        onChange?(feature, on)
    }
}
