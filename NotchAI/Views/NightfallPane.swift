import SwiftUI
import AppKit

struct NightfallPane: View {
    let app: AppModel
    let notch: NotchViewModel
    @State private var tab = "오늘"
    private var tabs: [String] {
        ["오늘","주간"] + (app.jarvis.isEnabled ? ["작업"] : []) +
        ["녹음·전사", "더보기"]
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                ForEach(tabs, id: \.self) { name in
                    Button(name) { tab = name }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tab == name ? NotchPalette.gold : Color.white.opacity(0.78))
                        .padding(.vertical, 4)
                        .overlay(alignment:.bottom) {
                            if tab == name { Capsule().fill(NotchPalette.gold).frame(height: 1.5) }
                        }
                }
                Spacer()
                Button("위젯 보기") { NightPaperPanel.peek() }
                    .font(.caption).buttonStyle(.plain).help("별밤 위젯을 앞으로 가져오기")
                Button("상황판 ↗") { if let url = WeeklyBoardWeb.boardURL { NSWorkspace.shared.open(url) } }
                    .font(.caption).buttonStyle(.plain)
            }
            switch tab {
            case "주간": WeeklyBoardPane()
            case "작업":
                JarvisPane(jarvis: app.jarvis, chat: app.chat, voice: app.voice, approvals: app.approvals,
                           onFocusChange: { notch.setKeepsOpen($0) })
            case "더보기": extras
            case "녹음·전사": recordings
            default:
                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                    agenda(ctx.date)
                }
            }
        }
        .onChange(of: tab) { _, _ in notch.setKeepsOpen(false) }
        .onChange(of: tabs) { _, names in if !names.contains(tab) { tab = "오늘" } }
        .onChange(of: app.desk.shelf.items.count) { a, b in
            if b > a && tabs.contains("더보기") { tab = "더보기" }
        }
    }

    private var extras: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:10) {
                slip("바로 열기")
                appLink("Claude", "com.anthropic.claudefordesktop")
                appLink("Codex", "com.openai.codex")
                Spacer()
                Text("노치 설정").font(.caption)
                MoreMenu(app:app)
            }
            Divider()
            HStack(spacing:14) {
                ForEach([NotchFeatures.Feature.music, .timer, .clips, .shelf, .monitor]) { feature in
                    Toggle(feature == .monitor ? "시스템 모니터" : feature.label, isOn: Binding(
                        get: { app.features.isOn(feature) },
                        set: { enabled in
                            app.features.set(feature, enabled)
                            if enabled, let selected = feature.deskTab { app.desk.tab = selected }
                        }
                    )).toggleStyle(.checkbox).controlSize(.small)
                }
            }
            if !app.features.deskTabs.isEmpty {
                Divider()
                DeskView(app: app, accent: NotchPalette.gold, onFocusChange: { notch.setKeepsOpen($0) },
                         tabs: app.features.deskTabs, showsMenu: false)
            }
            Spacer(minLength:0)
        }
    }

    @ViewBuilder private func appLink(_ name: String, _ id: String) -> some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) {
            Button(name + " ↗") { NSWorkspace.shared.openApplication(at:url,configuration:.init()) }
                .buttonStyle(.plain).font(.caption.weight(.medium))
        }
    }

    private func timestamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier:"ko_KR")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from:date)
    }

    private func slip(_ name: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(Color(red:0.71,green:0.33,blue:0.24)).frame(width:5,height:5)
            Text(name).font(.system(size:11,weight:.bold))
        }
        .foregroundStyle(Color(red:0.12,green:0.15,blue:0.24))
        .padding(.vertical,5).padding(.horizontal,10)
        .background {
            ZStack {
                Color(red:0.967,green:0.936,blue:0.859)
                Canvas { context, size in
                    for n in 0..<155 {
                        let x = CGFloat(n * 47 % 157) / 157 * size.width
                        let y = CGFloat(n * 19 % 53) / 53 * size.height
                        context.fill(Path(ellipseIn: CGRect(x:x,y:y,width:1.3,height:0.65)),with:.color(.brown.opacity(0.11)))
                    }
                }
                RoundedRectangle(cornerRadius:2).strokeBorder(.brown.opacity(0.42),style:StrokeStyle(lineWidth:0.65,dash:[2,2])).padding(2)
            }.clipShape(RoundedRectangle(cornerRadius:3))
        }
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:8) {
            Text(label).font(.caption.monospacedDigit()).foregroundStyle(NotchPalette.gold)
                .frame(minWidth:52,alignment:.leading)
            Text(value).font(.system(size:12)).fixedSize(horizontal:false,vertical:true)
        }
    }

    private func agenda(_ now: Date) -> some View {
        let schedule = app.schedule
        let items = schedule.items(on:now)
        let classes = schedule.snapshot.classes.filter { Calendar.current.isDate($0.start,inSameDayAs:now) }
        let tasks = schedule.todos(on:now,now:now)
        let start = Calendar.current.startOfDay(for:now)
        return ScrollView {
            VStack(alignment:.leading,spacing:9) {
                HStack {
                    slip("일정 · 마감")
                    Spacer()
                    if let notice = schedule.notice { Text(notice.text).foregroundStyle(NotchPalette.gold).help(notice.help) }
                    if let stamp = schedule.snapshot.updated { Text("일정 갱신 \(timestamp(stamp))").foregroundStyle(.secondary) }
                }.font(.caption2)
                ForEach(classes) { course in
                    line(course.start.formatted(date:.omitted,time:.shortened), course.name + "  " + course.room)
                }
                ForEach(items) { event in
                    line(event.time.isEmpty ? "종일" : event.time, (event.kind == .deadline ? "마감  " : "") + event.title)
                }
                if classes.isEmpty && items.isEmpty && schedule.notice == nil { Text("등록된 일정이 없어요.").font(.caption).foregroundStyle(.secondary) }
                Divider()
                HStack {
                    Button { schedule.reminders.openList() } label: {
                        slip("할 일  \(tasks.count) ↗")
                    }.buttonStyle(.plain).help("미리 알림에서 오늘 할 일 열기")
                    if schedule.reminders.todos == nil { Text("저장본").font(.caption2) }
                    let late = tasks.filter { ($0.date ?? start) < start }.count
                    if late > 0 { Text("밀림  \(late)").font(.caption).foregroundStyle(NotchPalette.gold) }
                }
                ForEach(tasks) { todo in
                    line(todo.date.map { $0 < start ? "밀림" : "오늘" } ?? "날짜 없음", todo.title)
                }
                if tasks.isEmpty && schedule.notice == nil { Text("표시할 할 일이 없어요.").font(.caption).foregroundStyle(.secondary) }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,8)
        }
    }

    private struct Files: Sendable {
        var audio: [URL] = []
        var text: [URL] = []
        var failed = false
    }
    @State private var files: Files?

    // A new recording may not have a transcript yet. Rank the two lists independently.
    nonisolated private static func index(_ dir: URL) -> Files {
        do {
            let keys: Set<URLResourceKey> = [.isRegularFileKey,.fileSizeKey,.contentModificationDateKey]
            let urls = try FileManager.default.contentsOfDirectory(at:dir, includingPropertiesForKeys:Array(keys),
                                                                    options:[.skipsHiddenFiles])
            let entries: [(url:URL, date:Date)] = urls.compactMap { url in
                guard ["m4a","txt","srt","vtt"].contains(url.pathExtension.lowercased()),
                      let values = try? url.resourceValues(forKeys:keys), values.isRegularFile == true,
                      (values.fileSize ?? 0) > 0 else { return nil }
                return (url, values.contentModificationDate ?? .distantPast)
            }
            let audio = entries.filter { $0.url.pathExtension.lowercased() == "m4a" }
                .sorted { $0.date > $1.date }
            let names = Set(audio.map { $0.url.deletingPathExtension().lastPathComponent })
            let docs = entries.filter {
                $0.url.pathExtension.lowercased() != "m4a" && names.contains($0.url.deletingPathExtension().lastPathComponent)
            }.sorted { $0.date > $1.date }
            var used = Set<String>()
            let matched = docs.filter { used.insert($0.url.deletingPathExtension().lastPathComponent).inserted }
            return Files(audio:Array(audio.prefix(5).map(\.url)), text:Array(matched.prefix(3).map(\.url)))
        } catch {
            return Files(failed:true)
        }
    }

    private var recordings: some View {
        let jobs = app.jarvis.jobs.filter { $0.title.contains("전사") || $0.title.contains("교정") }
        return ScrollView {
            VStack(alignment:.leading,spacing:9) {
                HStack { slip("전사 · 교정")
                    Spacer()
                    Button("녹음 폴더 ↗") { NSWorkspace.shared.open(RecorderService.folder) }
                        .font(.caption).buttonStyle(.plain)
                }
                ForEach(jobs) { job in line(job.statusWord, job.title) }
                if let files {
                    if files.failed {
                        Text("녹음 폴더를 읽지 못했어요.").font(.caption).foregroundStyle(NotchPalette.gold)
                    } else {
                        ForEach(files.text,id:\.self) { url in
                            Button { NSWorkspace.shared.open(url) } label: {
                                line("전사본 ↗",url.lastPathComponent)
                            }.buttonStyle(.plain).help("전사본 열기")
                        }
                        if files.text.isEmpty && jobs.isEmpty { Text("녹음과 이름이 같은 전사본이 없어요.").font(.caption) }
                        Divider()
                        slip("최근 녹음")
                        ForEach(files.audio,id:\.self) { url in
                            Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                                line("Finder ↗",url.lastPathComponent)
                            }.buttonStyle(.plain).help("Finder에서 녹음 보기")
                        }
                        if files.audio.isEmpty { Text("최근 녹음이 없어요.").font(.caption) }
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
        .task(id: app.recorder.recents.map(\.url)) {
            let folder = RecorderService.folder
            repeat {
                let found = await Task.detached(priority:.utility) { Self.index(folder) }.value
                guard !Task.isCancelled else { return }
                files = found
                try? await Task.sleep(for:.seconds(60))
            } while !Task.isCancelled
        }
    }
}
