import AppKit
import Foundation
import Observation
import os

/// Shared state for the notch, lecture controls and menu bar cat.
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
    /// The menu bar cat only needs CPU usage. Never start the notch strip.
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
        !recorder.isBusy && !recorder.needsAttention
    }

    /// The recorder is all the wings have to show: narrower, so the menu bar's temperature stays
    /// readable (2026-11-02). The 결재 pill and Jarvis's words still get the full width.
    var collapsedIsClock: Bool {
        !collapsedIsNarrow
    }

    var notchLayout: NotchLayout { Self.layout(features: features) }

    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var started: Set<NotchFeatures.Feature> = []

    init(providers: [any AIProvider] = [ClaudeProvider(), GPTProvider()],
         features: NotchFeatures = NotchFeatures()) {
        self.providers = providers
        self.features = features
        let desk = DeskModel(recorder: RecorderService(macSound: .systemTap))
        self.desk = desk
        let jarvis = JarvisService()
        self.jarvis = jarvis
        chat = JarvisChat(jarvis: jarvis)
        approvals = JarvisApprovals(jarvis: jarvis)
        jarvis.onApprovalCount = { [weak approvals] count in approvals?.countChanged(to: count) }
        let holdKey = { JarvisTalkKey.current.combo?.flags ?? [] }
        voice = JarvisVoice(jarvis: jarvis, chat: chat, isRecording: { [weak desk] in (desk?.recorder.isBusy ?? false) || (desk?.recorder.lectureBusy ?? false) },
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
        LiveLecture.shared.bind(self)
        monitor.onCPU = { [weak self] cpu in self?.cat?.update(cpu: cpu) }
        updateMonitor()
        pollAll()
        let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollAll() }
        }
        timer.tolerance = 0.3
        pollTimer = timer
    }

    private func switched(_ feature: NotchFeatures.Feature, on: Bool, resize: Bool = true) {
        if on, started.insert(feature).inserted {
            if feature == .agents { providers.forEach { $0.start() } }
            if feature == .calendar { schedule.poll() }
        }
        if feature == .runCat { updateMonitor() }
        if resize && feature == .agents { resizePanels() }
    }

    // A single service is shared across screens. Opening More never opts a user
    // into background clipboard history if they had it turned off.
    @ObservationIgnored private var openMoreCount = 0

    func openMore() {
        openMoreCount += 1
        guard openMoreCount == 1 else { return }
        desk.music.start()
        desk.music.poll(interval: 0)
        desk.clipboard.poll()
        desk.focus.poll()
    }

    func closeMore() {
        guard openMoreCount > 0 else { return }
        openMoreCount -= 1
        if openMoreCount == 0 { desk.music.stop() }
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
        monitor.configure(cat: catOn, strip: false)
    }

    /// Something that changes the panel's size was switched (a part, or Jarvis's address).
    func resizePanels() {
        NotificationCenter.default.post(name: .notchScreensChanged, object: nil)
    }

    private func pollAll() {
        recorder.poll()
        LiveLecture.shared.reportInput()
        if features.isOn(.agents) { providers.forEach { $0.poll() } }
        if openMoreCount > 0 { desk.music.poll() }
        if openMoreCount > 0 || UserDefaults.standard.bool(forKey: "show.clips") { desk.clipboard.poll() }
        desk.focus.poll()
        schedule.reminders.poll()
    }

    // MARK: Sizes

    static let panelSize = CGSize(width: 850, height: 408)
    static let rightColumnWidth: CGFloat = 263
    static let panelPadding = (horizontal: CGFloat(18), top: CGFloat(6), bottom: CGFloat(12))
    static let sectionSpacing: CGFloat = 8
    static let agentsHeight: CGFloat = 58

    static func layout(features: NotchFeatures) -> NotchLayout {
        let agents = features.isOn(.agents)
        return NotchLayout(narrowWing: agents ? 54 : NotchGeometry.compactWingWidth,
                           clockWing: agents ? 96 : NotchGeometry.clockWingWidth,
                           wideWing: agents ? 130 : 112, body: panelSize)
    }
}
