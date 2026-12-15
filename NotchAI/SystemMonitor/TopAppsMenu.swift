import AppKit

/// The cat's menu (2026-11-10): the five apps using the most CPU, memory and energy, as Stats showed
/// when its menu bar numbers were clicked, then the notch and the cat's own items.
///
/// The menu opens at once with the last numbers (or 「재는 중…」) and refreshes itself while it is
/// open: `top` runs only between `menuWillOpen` and `menuDidClose`.
@MainActor
final class TopAppsMenu: NSObject, NSMenuDelegate {
    static let rowsPerSection = 5
    /// Pause between measurements while the menu stays open (each one takes about 1.5 s).
    static let refreshPause: TimeInterval = 1.5

    let menu = NSMenu()
    private let sampler = TopAppsSampler()
    private let status = NSMenuItem(title: "재는 중…", action: nil, keyEquivalent: "")
    private var sections: [Section] = []
    private var isOpen = false
    /// The last measurement, shown first the next time the menu opens.
    private static var lastApps: [TopApp] = []

    private struct Section {
        let metric: Metric
        let rows: [NSMenuItem]
    }

    enum Metric: CaseIterable {
        case cpu, memory, energy

        var title: String {
            switch self {
            case .cpu: "CPU"
            case .memory: "메모리"
            case .energy: "에너지 영향"
            }
        }

        func value(_ app: TopApp) -> Double {
            switch self {
            case .cpu: app.cpu
            case .memory: app.memoryBytes
            case .energy: app.power
            }
        }

        func format(_ app: TopApp) -> String {
            switch self {
            case .cpu: String(format: "%.0f%%", app.cpu)
            case .memory: TopAppsMenu.memory(app.memoryBytes)
            case .energy: String(format: "%.1f", app.power)
            }
        }
    }

    /// `extra` are the items under the lists (notch, hide, credit, quit).
    init(extra: [NSMenuItem]) {
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        status.isEnabled = false
        menu.addItem(status)
        for metric in Metric.allCases {
            menu.addItem(.sectionHeader(title: metric.title))
            let rows = (0..<Self.rowsPerSection).map { _ in
                let row = NSMenuItem(title: "", action: #selector(openActivityMonitor), keyEquivalent: "")
                row.target = self
                row.toolTip = "누르면 「활성 상태 보기」가 열려요 (앱 종료는 거기서)"
                menu.addItem(row)
                return row
            }
            sections.append(Section(metric: metric, rows: rows))
        }
        menu.addItem(.separator())
        let monitor = NSMenuItem(title: "활성 상태 보기 열기", action: #selector(openActivityMonitor), keyEquivalent: "")
        monitor.target = self
        menu.addItem(monitor)
        extra.forEach(menu.addItem)
        show(Self.lastApps, fresh: false)
    }

    // MARK: NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) {
        isOpen = true
        measure()
    }

    func menuDidClose(_ menu: NSMenu) {
        isOpen = false
    }

    private func measure() {
        guard isOpen else { return }
        sampler.sample { [weak self] apps in
            guard let self else { return }
            Self.lastApps = apps
            self.show(apps, fresh: true)
            // DispatchQueue.main runs in the menu's tracking mode too, so this refreshes while open.
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.refreshPause) { [weak self] in
                MainActor.assumeIsolated { self?.measure() }
            }
        }
    }

    // MARK: Rows

    private func show(_ apps: [TopApp], fresh: Bool) {
        if apps.isEmpty {
            status.title = fresh ? "앱 목록을 읽지 못했어요" : "많이 쓰는 앱 · 재는 중…"
        } else {
            status.title = fresh ? "많이 쓰는 앱 · 지난 1초 · 열려 있는 동안 새로 고침" : "많이 쓰는 앱 · 재는 중…"
        }
        for section in sections {
            let top = TopAppGrouping.top(apps, by: section.metric.value, count: Self.rowsPerSection)
            for (index, row) in section.rows.enumerated() {
                guard index < top.count else {
                    // An empty list keeps one 「—」 row so the heading is not left alone.
                    let placeholder = index == 0
                    row.isHidden = !placeholder
                    if placeholder {
                        row.attributedTitle = Self.line("—", note: nil, value: "")
                        row.image = nil
                    }
                    continue
                }
                let app = top[index]
                row.isHidden = false
                row.attributedTitle = Self.line(app.name, note: app.note, value: section.metric.format(app))
                row.image = Self.icon(for: app)
            }
        }
    }

    /// 「Claude   ·   21%」 with the value right-aligned.
    static func line(_ name: String, note: String?, value: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [NSTextTab(textAlignment: .right, location: 300)]
        paragraph.lineBreakMode = .byTruncatingTail
        let font = NSFont.menuFont(ofSize: 0)
        let text = NSMutableAttributedString(string: name, attributes: [.font: font, .paragraphStyle: paragraph])
        if let note {
            text.append(NSAttributedString(string: "  \(note)", attributes: [
                .font: NSFont.menuFont(ofSize: font.pointSize - 1.5),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph,
            ]))
        }
        text.append(NSAttributedString(string: "\t\(value)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .medium),
            .paragraphStyle: paragraph,
        ]))
        return text
    }

    private static var iconCache: [String: NSImage] = [:]

    static func icon(for app: TopApp) -> NSImage? {
        guard let path = app.bundlePath else {
            let image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "시스템")
            image?.isTemplate = true
            return image
        }
        if let cached = iconCache[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        image.size = NSSize(width: 16, height: 16)
        iconCache[path] = image
        return image
    }

    /// 「1.2 GB」「640 MB」 (binary units, as `top` and Activity Monitor count).
    nonisolated static func memory(_ bytes: Double) -> String {
        let mb = bytes / 1_048_576
        if mb >= 1024 { return String(format: "%.1f GB", mb / 1024) }
        return String(format: "%.0f MB", mb)
    }

    @objc private func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
