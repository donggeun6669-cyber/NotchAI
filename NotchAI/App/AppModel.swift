import AppKit
import Foundation
import Observation
import os

/// The recorder and Jarvis, which are always there, and the parts that can be switched on in the
/// `…` menu: providers, the desk (music, clipboard, shelf, timer), the calendar, the launcher.
/// Only what is switched on is started and polled (2026-11-01).
@MainActor
@Observable
final class AppModel {
    let providers: [any AIProvider]
    let desk: DeskModel
    /// DEAN's schedule file (appointments, deadlines, Reminders to-dos) for the calendar.
    let schedule = ScheduleService()
    /// One-click openers: the sites in daily use and each project's own page.
    let launcher = LauncherService()
    /// The assistant on the always-on desktop (2026-11-01): its light beside the notch, and in the
    /// open panel its jobs and a conversation with it.
    let jarvis: JarvisService
    let chat: JarvisChat
    let approvals: JarvisApprovals
    /// Push-to-talk with Jarvis (2026-11-01): hold the light or the hold key.
    let voice: JarvisVoice
    /// Whether the hold key is in use, or why not (for the `…` menu).
    private(set) var talkKeyOutcome: GlobalHoldHotKey.Outcome = .off
    @ObservationIgnored private var talkKey: GlobalHoldHotKey?
    /// What is shown, and so what runs.
    let features: NotchFeatures
    /// CPU · memory · network · temperature, shared by the menu bar cat and the notch's strip.
    let monitor = SystemMonitor()
    @ObservationIgnored private var cat: RunCatStatusItem?
    /// The cat was clicked: open or close the notch on that screen (set by the app delegate).
    @ObservationIgnored var onCatClick: ((NSScreen?) -> Void)?

    var recorder: RecorderService { desk.recorder }

    func provider(_ kind: ProviderKind) -> any AIProvider {
        providers.first { $0.kind == kind } ?? providers[0]
    }

    /// Every agent idle: the collapsed notch can shrink to just the characters.
    var allIdle: Bool { providers.allSatisfy { $0.displayState == .idle } }

    /// A recording is on (or being checked or closed), or the last one failed and has not been
    /// dismissed: the wings widen for its clock or its warning. Otherwise they stay narrow.
    var collapsedIsNarrow: Bool {
        !recorder.isBusy && !recorder.needsAttention && approvals.pill == nil && !voice.showsInStrip
    }

    /// The recorder is all the wings have to show: narrower, so the menu bar's temperature stays
    /// readable (2026-11-02). The 결재 pill and Jarvis's words still get the full width.
    var collapsedIsClock: Bool {
        !collapsedIsNarrow && approvals.pill == nil && !voice.showsInStrip
    }

    var notchLayout: NotchLayout { Self.layout(features: features, jarvis: jarvis.isEnabled) }

    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var started: Set<NotchFeatures.Feature> = []

    init(providers: [any AIProvider] = [ClaudeProvider(), GPTProvider()],
         features: NotchFeatures = NotchFeatures()) {
        self.providers = providers
        self.features = features
        let desk = DeskModel()
        self.desk = desk
        let jarvis = JarvisService()
        self.jarvis = jarvis
        chat = JarvisChat(jarvis: jarvis)
        approvals = JarvisApprovals(jarvis: jarvis)
        jarvis.onApprovalCount = { [weak approvals] count in approvals?.countChanged(to: count) }
        let holdKey = { JarvisTalkKey.current.combo?.flags ?? [] }
        voice = JarvisVoice(jarvis: jarvis, chat: chat, isRecording: { [weak desk] in desk?.recorder.isBusy ?? false },
                            modifiersDown: { NSEvent.modifierFlags.isSuperset(of: holdKey()) })
    }

    /// Registers the hold key while Jarvis has an address (called at start, and when the address or
    /// the key changes). Without Jarvis the key is left to other apps.
    func updateTalkKey() {
        if talkKey == nil {
            talkKey = GlobalHoldHotKey(onPress: { [weak self] in self?.voice.press(.hotKey) },
                                       onRelease: { [weak self] in self?.voice.release(.hotKey) })
        }
        talkKeyOutcome = talkKey?.register(jarvis.isEnabled ? JarvisTalkKey.current.combo : nil) ?? .off
        Logger(subsystem: "com.dongeun.NotchAI", category: "voice")
            .notice("talk key \(JarvisTalkKey.current.rawValue, privacy: .public): \(String(describing: self.talkKeyOutcome), privacy: .public)")
    }

    func start() {
        features.onChange = { [weak self] feature, on in self?.switched(feature, on: on) }
        // Nightfall's Today tab is always present, even with the old calendar column off.
        schedule.start()
        for feature in features.enabled { switched(feature, on: true, resize: false) }
        if !features.deskTabs.contains(desk.tab), let first = features.deskTabs.first { desk.tab = first }
        jarvis.start()   // polls on its own clock, with its own back-off
        monitor.onCPU = { [weak self] cpu in self?.cat?.update(cpu: cpu) }
        updateMonitor()
        updateTalkKey()
        pollAll()
        let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollAll() }
        }
        timer.tolerance = 0.3
        pollTimer = timer
    }

    /// Starts what a part needs the first time it is switched on; music's helper process is also
    /// stopped when it is switched off. The panels are resized to what is now shown.
    private func switched(_ feature: NotchFeatures.Feature, on: Bool, resize: Bool = true) {
        if on, !started.contains(feature) {
            started.insert(feature)
            switch feature {
            case .agents: providers.forEach { $0.start() }
            case .music: desk.music.start()
            case .calendar: schedule.poll()
            default: break
            }
        }
        if feature == .monitor || feature == .runCat { updateMonitor() }
        if !on, feature == .music {
            desk.music.stop()
            started.remove(.music)
        }
        if let tab = feature.deskTab, !on, desk.tab == tab {
            desk.tab = features.deskTabs.first ?? .music
        } else if let tab = feature.deskTab, on, resize {
            desk.tab = tab
        }
        if resize { resizePanels() }
    }

    /// Puts the cat in the menu bar or takes it out, and tells the monitor what to measure.
    private func updateMonitor() {
        let catOn = features.isOn(.runCat)
        if catOn, cat == nil {
            cat = RunCatStatusItem()
            cat?.onClick = { [weak self] screen in self?.onCatClick?(screen) }
            cat?.onHide = { [weak self] in self?.features.set(.runCat, false) }
            if let cpu = monitor.cpu { cat?.update(cpu: cpu) }
        } else if !catOn, let cat {
            cat.remove()
            self.cat = nil
        }
        monitor.configure(cat: catOn, strip: features.isOn(.monitor))
    }

    /// Something that changes the panel's size was switched (a part, or Jarvis's address).
    func resizePanels() {
        NotificationCenter.default.post(name: .notchScreensChanged, object: nil)
    }

    private func pollAll() {
        recorder.poll()
        if features.isOn(.agents) { providers.forEach { $0.poll() } }
        if features.isOn(.music) { desk.music.poll() }
        if features.isOn(.clips) { desk.clipboard.poll() }
        if features.isOn(.timer) { desk.focus.poll() }
        schedule.maintenance()
    }

    // MARK: Sizes

    /// The open panel (2026-11-01, 「노치 화면 아까처럼 더 크게」): Jarvis on the left where the
    /// calendar was, the recorder and the sites on the right — the size it had before. Without
    /// Jarvis or anything else for the left, just the right column.
    static let panelSize = CGSize(width: 850, height: 408)
    static let rightColumnWidth: CGFloat = 236
    static let panelPadding = (horizontal: CGFloat(18), top: CGFloat(6), bottom: CGFloat(12))
    static let sectionSpacing: CGFloat = 8
    /// The compact recorder: the four situations, the device, the 3-second check.
    static let recorderHeight: CGFloat = 182
    /// The title and three rows of two sites; more scroll.
    static let launcherHeight: CGFloat = 96
    static let agentsHeight: CGFloat = 58

    /// The strip and the divider above it (2026-11-09). Two lines when only the right column shows.
    static func monitorStripHeight(stacked: Bool) -> CGFloat {
        MonitorStrip.gap * 2 + 1 + (stacked ? MonitorStrip.stackedHeight : MonitorStrip.height)
    }

    static func layout(features: NotchFeatures, jarvis: Bool) -> NotchLayout {
        let agents = features.isOn(.agents)
        // The characters share the wings with the recorder's mark and Jarvis's light.
        var layout = NotchLayout(narrowWing: agents ? 54 : NotchGeometry.compactWingWidth,
                                 clockWing: agents ? 96 : NotchGeometry.clockWingWidth,
                                 wideWing: agents ? 130 : 112, body: panelSize)
        let narrow = !jarvis && !features.hasLeftColumn
        if narrow {
            let gap = sectionSpacing * 2 + 1
            var height = recorderHeight
            if features.isOn(.launcher) { height += gap + launcherHeight }
            if agents { height += gap + agentsHeight }
            layout.body = CGSize(width: rightColumnWidth + panelPadding.horizontal * 2,
                                 height: panelPadding.top + height + panelPadding.bottom)
        }
        // The monitor strip is added below what was there, so nothing above it gets smaller.
        if features.isOn(.monitor) { layout.body.height += monitorStripHeight(stacked: narrow) }
        return layout
    }
}
