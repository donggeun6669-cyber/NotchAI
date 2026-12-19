import AppKit
import AVFoundation
import Speech
import SwiftUI
@preconcurrency import Translation

struct LectureText {
    var rows: [String] = []
    var draft = ""
    var last: String { draft.isEmpty ? (rows.last ?? "") : draft }
    var full: String { (rows + (draft.isEmpty ? [] : [draft])).joined(separator: "\n") }
    func excerpt(_ cap: Int) -> String {
        String((Array(rows.suffix(60)) + [draft]).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines).suffix(cap))
    }
    mutating func accept(_ value: String, final: Bool) {
        draft = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if final && !draft.isEmpty { rows.append(draft); draft = "" }
    }
}

@MainActor @Observable
final class LiveLecture {
    static let shared = LiveLecture()
    var window: NSWindow?
    weak var app: AppModel?
    var busy = false
    var running = false
    var example = false
    private var exampleTask: Task<Void,Never>?
    private var firstEnglish: Int?
    private var firstKorean: Int?
    private var raw = false
    var result = ""
    private static nonisolated func makeExample(korean: Bool) throws -> ([Float], Double) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".aiff")
        defer { try? FileManager.default.removeItem(at: url) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath:"/usr/bin/say")
        p.arguments = ["-v",korean ? "Yuna" : "Samantha","-r","145","-o",url.path,korean ? "오늘은 언어와 정체성의 관계를 살펴보겠습니다. 우리가 외국어를 배울 때 어떤 변화가 생길까요?" : "Today we will discuss the relationship between language and identity. What happens when we learn a second language?"]
        try p.run()
        p.waitUntilExit()
        let source = try AVAudioFile(forReading:url)
        guard source.length > 0, let pcm = AVAudioPCMBuffer(pcmFormat:source.processingFormat, frameCapacity: AVAudioFrameCount(source.length)) else { throw LiveIssue("예문을 생성하지 못했어요.") }
        try source.read(into: pcm)
        guard let data = pcm.floatChannelData?[0] else { throw LiveIssue("예문 오디오 변환 실패") }
        return (Array(UnsafeBufferPointer(start:data,count:Int(pcm.frameLength))),source.processingFormat.sampleRate)
    }
    var quitAfterSave = false
    var captionsWanted = false
    var captionFailure = ""
    private var translationWorker: Task<Void,Never>?
    private var attached = false
    private var segmentOffset: Double = 0
    private var lastTake: URL?
    private var lastGeneration = UUID().uuidString
    private var checkSince = Date.now
    private var previousState = ""
    private var lastReport = Date.distantPast
    func reportInput() {
        guard let recorder = app?.recorder else { return }
        let state: String
        if example && busy { state = "example" }
        else if !recorder.isRunning { state = "idle" }
        else if recorder.mode == .onlineMuted { state = "muted" }
        else if !captionFailure.isEmpty { state = "failed" }
        else if !captionsWanted { state = "captionsOff" }
        else if !running { state = "preparing" }
        else if recorder.inputQuietFor >= 6 || recorder.silenceAlarm {
            state = recorder.mode == .classroom ? "quietMic" : "quietMac"
        } else if book.last.isEmpty && Date.now.timeIntervalSince(checkSince) >= 8 {
            state = "noSpeech"
        } else { state = "ready" }
        let now = Date.now
        guard state != previousState || (state != "idle" && now.timeIntervalSince(lastReport) >= 5) else { return }
        do {
            try FileManager.default.createDirectory(at:LectureBridge.sharedDir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let payload: [String:Any] = ["state":state,"timestamp":now.timeIntervalSince1970]
            try JSONSerialization.data(withJSONObject:payload).write(to:LectureBridge.sharedDir.appendingPathComponent("Recording.json"),options:.atomic)
            previousState = state
            lastReport = now
        } catch { bridge.notice = "녹음 상태를 공유할 수 없어요." }
    }
    func bind(_ app: AppModel) {
        self.app = app
        bridge.closeShared()
        reportInput()
        app.recorder.recordingChanged = { [weak self] recording in
            guard let self else { return }
            if recording {
                self.captionFailure = ""
                self.lastGeneration = UUID().uuidString
                if self.muted { self.captionsWanted = false }
                else if self.captionsWanted { self.start() }
            } else {
                self.captionsWanted = false
                if self.attached { self.stop() }
                self.bridge.closeShared()
            }
            self.reportInput()
        }
    }
    func toggleCaptions() {
        guard let recorder = app?.recorder, !muted, !example || !busy else { return }
        captionsWanted.toggle()
        captionFailure = ""
        if !captionsWanted {
            if attached { stop() }
        } else if recorder.isRunning && !busy { start() }
        reportInput()
    }
    var boost = true
    var koreanInput = UserDefaults.standard.bool(forKey:"lecture.koreanInput") {
        didSet {
            UserDefaults.standard.set(koreanInput,forKey:"lecture.koreanInput")
            if oldValue != koreanInput && !busy {
                book = LectureText()
                korean = ""
                recent = []
                result = ""
                bridge.pinned = nil
                lastDelay = 0
                captionFailure = ""
                translationStatus = koreanInput ? "한국어 원문 자막" : "Apple 번역 · 영어 → 한국어"
            }
        }
    }
    var british = UserDefaults.standard.bool(forKey:"lecture.british") {
        didSet { UserDefaults.standard.set(british,forKey:"lecture.british") }
    }
    var language: String { koreanInput ? "한국어" : "영어" }
    var sourceLocale: String { koreanInput ? "ko-KR" : (british ? "en-GB" : "en-US") }
    var muted: Bool { app?.recorder.mode == .onlineMuted }
    var book = LectureText()
    var korean = ""
    var status = "노치에서 녹음과 자막을 따로 제어할 수 있어요."
    var translationStatus = "Apple 번역 · 영어 → 한국어"
    var warning = ""
    var bridge = LectureBridge()
    var configuration: TranslationSession.Configuration?
    var folder: URL?
    var started = Date()
    var sessionID = UUID()
    var recent: [String] = []
    var lastDelay = 0
    private var capture: SystemAudioCapture?

    private var audio: LiveAudio?
    private var analyzer: SpeechAnalyzer?
    private var listener: Task<Void,Never>?
    private var setup: Task<Void,Never>?
    private var stopping = false
    private var journal: FileHandle?
    private var requests: AsyncStream<String>.Continuation?
    private var input: AsyncStream<String>?
    private var monitor: Task<Void,Never>?

    func open(_ app: AppModel) {
        self.app = app
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 500),
                             styleMask: [.titled,.closable,.miniaturizable], backing: .buffered, defer: false)
            w.title = "NotchAI  ·  실시간 강의"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: LecturePanel(live: self))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func start(example test: Bool = false) {
        guard !busy, !muted, let app else { return }
        if test {
            guard !app.recorder.isBusy else { return }
            app.recorder.lectureBusy = true
        } else {
            guard app.recorder.isRunning, let take = app.recorder.activeFile else { return }
            lastTake = take
        }
        attached = !test
        example = test
        firstEnglish = nil
        firstKorean = nil
        result = ""
        raw = false
        busy = true
        stopping = false
        warning = ""
        sessionID = UUID()
        book = LectureText()
        korean = ""
        recent = []
        lastDelay = 0
        folder = nil
        status = "Apple " + language + " 인식 준비 중…"
        translationStatus = "번역 대기 중"
        bridge.reset()
        setup = Task {
            do {
                try Task.checkCancellation()
                let requested = Locale(identifier:sourceLocale)
                let module: any SpeechModule
                if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) {
                    module = SpeechTranscriber(locale:locale,transcriptionOptions:[],reportingOptions:[.volatileResults,.fastResults],attributeOptions:[])
                } else if let locale = await DictationTranscriber.supportedLocale(equivalentTo: requested) {
                    module = DictationTranscriber(locale:locale,preset:.progressiveLongDictation)
                } else {
                    throw LiveIssue(language + " 음성 인식을 사용할 수 없어요. macOS 음성 인식 설정을 확인하세요.")
                }
                if let assets = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                    status = "Apple " + language + " 음성 인식 다운로드 중…"
                    try await assets.downloadAndInstall()
                }
                try Task.checkCancellation()
                guard let fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { throw LiveIssue("인식 오디오 형식을 찾지 못했어요.") }
                let pipe = LiveAudio(format: fmt, boost: boost) { message in
                    Task { @MainActor in LiveLecture.shared.warning = message }
                }
                let engine = SpeechAnalyzer(modules: [module])
                analyzer = engine
                audio = pipe
                try await engine.prepareToAnalyze(in: fmt)
                try Task.checkCancellation()
                listener = Task {
                    do {
                        if let transcriber = module as? SpeechTranscriber {
                            for try await result in transcriber.results { self.accept(String(result.text.characters),final:result.isFinal) }
                        } else if let transcriber = module as? DictationTranscriber {
                            for try await result in transcriber.results { self.accept(String(result.text.characters),final:result.isFinal) }
                        }
                    } catch { self.warning = "음성 인식 중단 · " + error.localizedDescription }
                }
                try await engine.start(inputSequence: pipe.stream)
                try Task.checkCancellation()
                let file: URL
                if test {
                    let dir = AppPaths.recordings.appendingPathComponent("Live").appendingPathComponent(Date.now.formatted(.iso8601).replacingOccurrences(of: ":", with: "-") + "-" + sessionID.uuidString.prefix(5))
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    folder = dir
                    file = dir.appendingPathComponent("자막.txt")
                    segmentOffset = 0
                } else {
                    guard app.recorder.isRunning, let take = app.recorder.activeFile, take == lastTake, captionsWanted else { throw CancellationError() }
                    guard app.recorder.supportsCaptions else { throw LiveIssue("이 입력의 자막을 사용할 수 없어요. 녹음은 유지됩니다.") }
                    folder = take.deletingLastPathComponent()
                    file = take.deletingPathExtension().appendingPathExtension("live.txt")
                    segmentOffset = max(0, app.recorder.elapsed)
                }
                if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to:file,options:.withoutOverwriting) }
                journal = try FileHandle(forWritingTo: file)
                try journal?.seekToEnd()
                if test {
                    let ko = koreanInput
                    let (samples, rate) = try await Task.detached { try Self.makeExample(korean:ko) }.value
                    try Task.checkCancellation()
                    let c = SystemAudioCapture(muted:false,clockUID:"example",url:file.deletingLastPathComponent().appendingPathComponent("예문.mov")) { chunk, sr in pipe.feed(chunk, rate:sr) }
                    try c.beginExample(rate:rate)
                    capture = c
                    exampleTask = Task {
                        let step = Int(rate/50)
                        for i in stride(from:0,to:samples.count,by:step) {
                            guard !Task.isCancelled && running else { return }
                            c.exampleChunk(Array(samples[i..<min(samples.count,i+step)]))
                            try? await Task.sleep(for:.milliseconds(20))
                        }
                        try? await Task.sleep(for:.seconds(2))
                        if !Task.isCancelled && running { stop() }
                    }
                } else {
                    app.recorder.captions.set { samples, rate in pipe.feed(samples, rate: rate) }
                }
                started = Date()
                running = true
                checkSince = .now
                bridge.language = sourceLocale
                bridge.openShared(generation: test ? sessionID.uuidString : lastGeneration, book: book)
                reportInput()
                raw = capture?.rawAudio ?? false
                status = test ? "예문 테스트 중 · 마이크와 맥 소리 입력 없음" : (raw ? "녹음 중 · 무압축 저장 (48 kHz에서 약 690 MB/시간)" : "녹음 중")
                setup = nil
                prepareTranslation()
            } catch {
                status = stopping ? "자막 꺼짐" : error.localizedDescription
                if !test && !stopping { captionsWanted = false; captionFailure = status }
                audio?.finish()
                await analyzer?.cancelAndFinishNow()
                listener?.cancel()
                release()
            }
        }
    }
    func prepareTranslation() {
        if koreanInput { translationStatus = "한국어 원문 자막"; return }
        requests?.finish()
        let pair = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(1))
        input = pair.stream
        requests = pair.continuation
        if !book.last.isEmpty { requests?.yield(book.last) }
        let en = Locale.Language(identifier: "en")
        let ko = Locale.Language(identifier: "ko")
        translationWorker?.cancel()
        if attached {
            translationStatus = "Apple 번역 준비 중…"
            translationWorker = Task {
                let session: TranslationSession
                if #available(macOS 26.4, *) {
                    session = .init(installedSource: en, target: ko, preferredStrategy: .lowLatency)
                } else {
                    session = .init(installedSource: en, target: ko)
                }
                await translate(session)
            }
            return
        }
        if var config = configuration {
            config.invalidate()
            configuration = config
        } else if #available(macOS 26.4, *) {
            configuration = .init(source: en, target: ko, preferredStrategy: .lowLatency)
        } else {
            configuration = .init(source: en, target: ko)
        }
        translationStatus = "Apple 번역 준비 중…"
    }
    func translate(_ session: TranslationSession) async {
        guard let input else { return }
        let token = sessionID
        do {
            try await session.prepareTranslation()
            guard token == sessionID && running && !Task.isCancelled else { return }
            translationStatus = "Apple 번역 준비 완료"
            var last = ""
            for await text in input {
                guard running && sessionID == token && !Task.isCancelled else { return }
                if text == last || text.isEmpty { continue }
                let t = Date()
                let result = try await session.translate(text)
                guard token == sessionID && running && !Task.isCancelled else { return }
                korean = result.targetText
                if firstKorean == nil { firstKorean = Int(Date().timeIntervalSince(started)*1000) }
                lastDelay = Int(Date().timeIntervalSince(t) * 1000)
                last = text
                try await Task.sleep(for: .milliseconds(160))
            }
        } catch {
            if running && token == sessionID && !Task.isCancelled { translationStatus = "번역 준비 실패 · " + error.localizedDescription }
        }
    }
    private func accept(_ text: String, final: Bool) {
        guard !text.isEmpty else { return }
        if firstEnglish == nil { firstEnglish = Int(Date().timeIntervalSince(started)*1000) }
        book.accept(text, final: final)
        if final { log(text) }
        if koreanInput {
            korean = book.last
            if firstKorean == nil { firstKorean = firstEnglish }
        } else { requests?.yield(String(book.last.suffix(500))) }
        if running { bridge.update(book) }
        if warning.hasPrefix("소리가 들어오지") { warning = "" }
    }
    private func log(_ text: String) {
        let t = max(0, Int(segmentOffset + Date().timeIntervalSince(started)))
        let row = String(format: "[%02d:%02d] ", t/60, t%60) + text
        recent = Array((recent + [row]).suffix(8))
        do { try journal?.write(contentsOf: Data((row + "\n").utf8)) }
        catch { warning = "자막 저장 실패 · " + error.localizedDescription }
    }
    func stop() {
        guard busy && !stopping else { return }
        stopping = true
        if attached { app?.recorder.captions.set(nil) }
        bridge.pauseShared()
        if example { bridge.closeShared() }
        translationWorker?.cancel()
        translationWorker = nil
        status = "정리 중…"
        if let setup { setup.cancel(); return }
        running = false
        bridge.reset()
        monitor?.cancel()
        exampleTask?.cancel()
        exampleTask = nil
        configuration = nil
        requests?.finish()
        Task {
            var failure: Error?
            if let capture {
                failure = await withCheckedContinuation { continuation in
                    capture.stop { error in continuation.resume(returning: error) }
                }
            }
            audio?.finish()
            do { try await analyzer?.finalizeAndFinishThroughEndOfInput() }
            catch { warning = "마지막 자막 확인 필요 · " + error.localizedDescription; listener?.cancel() }
            await listener?.value
            if !book.draft.isEmpty { log(book.draft) }
            if example {
                let en = firstEnglish.map { "\($0) ms" } ?? "미수신"
                let ko = firstKorean.map { "\($0) ms" } ?? "미수신"
                result = koreanInput ? "첫 한국어 자막 " + ko : "예문 시작 후 첫 영어 " + en + "  ·  첫 한국어 " + ko
            }
            if let failure { status = "녹음 확인 필요 · " + failure.localizedDescription }
            else if attached { status = app?.recorder.isRunning == true ? "자막 꺼짐 · 녹음 유지 중" : "녹음 종료" }
            else { status = "예문 테스트 종료" }
            release()
        }
    }
    private func release() {
        try? journal?.close()
        journal = nil
        capture = nil
        attached = false
        audio = nil
        analyzer = nil
        listener = nil
        setup = nil
        monitor = nil
        requests = nil
        input = nil
        busy = false
        stopping = false
        app?.recorder.lectureBusy = false
        reportInput()
        if quitAfterSave { NSApp.reply(toApplicationShouldTerminate: true) }
        else if captionsWanted && app?.recorder.isRunning == true { start() }
    }
}
