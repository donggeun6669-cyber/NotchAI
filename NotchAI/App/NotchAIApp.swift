import AppKit
import SwiftUI
import os

@main
struct NotchAIApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // No regular windows; the notch panel is managed by AppKit in AppDelegate.
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notchController: NotchWindowController?
    private let app = AppModel()
    private var desktop: NightPaperPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests load the app as their host; don't put a panel over the notch then.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        // Put the panel on screen before anything reads files: if a read waits on a macOS privacy
        // prompt, the notch is already there (and the prompt has an app with a window to show for).
        let controller = NotchWindowController(app: app)
        controller.show(startExpanded: UserDefaults.standard.bool(forKey: "startExpanded"))
        notchController = controller
        app.onCatClick = { [weak controller] screen in controller?.toggle(on: screen) }
        app.start()
        if CommandLine.arguments.contains("--lecture-live") { LiveLecture.shared.open(app) }
        desktop = NightPaperPanel(schedule: app.schedule)
        Logger(subsystem: "com.dongeun.NotchAI", category: "permissions")
            .info("accessibility (media keys) allowed: \(MediaKeys.isAllowed, privacy: .public)")
        // `open NotchAI.app --args -requestPermissions YES` shows all permission prompts at once.
        if UserDefaults.standard.bool(forKey: "requestPermissions") { Permissions.requestAll() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if app.recorder.isBusy {
            let alert = NSAlert()
            alert.messageText = "녹음을 먼저 마쳐 주세요."
            alert.informativeText = "노치에서 녹음을 정지하고 저장이 끝난 뒤 종료할 수 있어요."
            alert.runModal()
            return .terminateCancel
        }
        guard LiveLecture.shared.busy else { return .terminateNow }
        LiveLecture.shared.quitAfterSave = true
        LiveLecture.shared.stop()
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        app.desk.music.stop()   // do not leave the Now Playing helper running
    }
}
