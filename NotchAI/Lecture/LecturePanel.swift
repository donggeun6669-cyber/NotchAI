import SwiftUI
import Translation

struct LectureCaption: View {
    let live: LiveLecture
    var body: some View {
        VStack(spacing: 3) {
            Text(live.korean.isEmpty ? (live.book.last.isEmpty ? live.status : live.translationStatus) : String(live.korean.suffix(80)))
                .foregroundStyle(.white).font(.system(size: 15, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center)
            HStack(spacing: 6) {
                Circle().fill(live.running ? .red : .yellow).frame(width: 6,height: 6)
                Text(live.warning.isEmpty ? (live.koreanInput ? "한국어 자막" : (live.book.last.isEmpty ? "English → 한국어" : String(live.book.last.suffix(105)))) : live.warning)
                    .foregroundStyle(live.warning.isEmpty ? Color.mint : .orange).font(.system(size: 11)).lineLimit(1).truncationMode(.head)
            }
        }.padding(.horizontal,16).frame(maxWidth: .infinity).frame(height: 65)
    }
}

struct LecturePanel: View {
    @Bindable var live: LiveLecture
    var body: some View {
        @Bindable var bridge = live.bridge
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("실시간 강의").font(.title2.bold())
                Spacer()
                if live.running { Text(live.started, style: .timer).monospacedDigit().foregroundStyle(.red) }
                if !live.muted && !live.busy && live.app?.recorder.isBusy != true {
                    Button("예문 테스트") { live.start(example: true) }.help("마이크와 맥 소리 없이 내장 예문으로 자막 지연을 측정합니다.")
                }
                if let folder = live.folder {
                    Button("폴더 열기") { NSWorkspace.shared.open(folder) }
                }
                if let rec = live.app?.recorder {
                    Button(rec.isRunning ? "녹음 정지" : "녹음 시작") { rec.toggle() }
                        .disabled(!rec.isRunning && !rec.canStart)
                    if live.muted { Text("무음 녹음").font(.caption) }
                    else if live.example && live.busy {
                        Button("예문 종료") { live.stop() }
                    } else {
                        Button(live.captionsWanted ? "자막 끄기" : "자막 켜기") { live.toggleCaptions() }
                    }
                }
            }
            HStack {
                if let rec = live.app?.recorder {
                    Picker("입력",selection: Binding(get:{ rec.mode },set:{rec.mode = $0})) {
                        Text("맥 소리").tag(RecorderService.Mode.onlineSpeakers)
                        Text("강의실").tag(RecorderService.Mode.classroom)
                        Text("에어팟").tag(RecorderService.Mode.onlineAirPods)
                        if live.muted { Text("무음").tag(RecorderService.Mode.onlineMuted) }
                    }.frame(width: 156).disabled(rec.isBusy || live.muted)
                }
                Picker("강의",selection:$live.koreanInput) { Text("영어").tag(false); Text("한국어").tag(true) }.frame(width:132)
                Spacer()
                Toggle("작은 소리 보정",isOn: $live.boost).toggleStyle(.switch)
            }.disabled(live.busy || live.muted)
            Text(live.muted ? "무음 녹음에서는 자막과 강의 연결을 사용하지 않아요." : live.status).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            if !live.result.isEmpty { Text(live.result).font(.caption.bold()).foregroundStyle(.teal) }
            if !live.warning.isEmpty { Text(live.warning).font(.caption).foregroundStyle(.orange).lineLimit(2) }
            VStack(alignment: .leading,spacing: 8) {
                Text(live.korean.isEmpty ? "한국어 자막" : live.korean).font(.title3.weight(.semibold)).lineLimit(3).truncationMode(.head)
                if !live.koreanInput { Text(live.book.last.isEmpty ? "English" : live.book.last).foregroundStyle(.secondary).lineLimit(2).truncationMode(.head) }
            }.textSelection(.enabled).frame(maxWidth: .infinity, minHeight: 90, alignment: .leading)
                .padding(14).background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
            HStack {
                Text(live.translationStatus).lineLimit(2)
                Spacer()
                if live.lastDelay > 0 { Text("번역 처리 \(live.lastDelay) ms").monospacedDigit() }
                if live.running && !live.koreanInput { Button("번역 재시도") { live.prepareTranslation() } }
            }.font(.caption).foregroundStyle(.secondary)
            ScrollView {
                Text(live.recent.joined(separator: "\n")).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity,alignment: .leading)
            }.defaultScrollAnchor(.bottom).frame(minHeight: 36, maxHeight: .infinity)
            Divider()
            HStack {
                Text("최근 원문").fontWeight(.medium)
                Picker("길이",selection: $bridge.cap) {
                    ForEach([600,1600,3200],id: \.self) { Text("\($0)자").tag($0) }
                }.labelsHidden().frame(width: 100)
                Button(bridge.pinned == nil ? "구간 고정" : "고정 해제") {
                    bridge.pinned = bridge.pinned == nil ? live.book.excerpt(3200) : nil
                    bridge.update(live.book, force: true)
                }.disabled(live.book.last.isEmpty)
                Spacer()
                Button(live.koreanInput ? "해설용 복사" : "정밀 번역용 복사") { bridge.copy(live.book) }.disabled(live.book.last.isEmpty)
            }
            HStack {
                Button("Codex 열기") { bridge.connect("codex",book:live.book) }.disabled(!live.running || bridge.selected == "codex")
                Button("Claude Code 열기") { bridge.connect("claude",book:live.book) }.disabled(!live.running || bridge.selected == "claude")
                Spacer()
                if bridge.selected.isEmpty { Text("전용 터미널 꺼짐").foregroundStyle(.secondary) }
                else {
                    Text(bridge.modeOn ? "강의 모드 켜짐" : "모드 대기")
                        .font(.caption).foregroundStyle(bridge.modeOn ? Color.teal : Color.secondary)
                    Button("\(bridge.selected) 연결 끊기") { bridge.disconnect() } }
            }
            Text(bridge.notice.isEmpty ? "자동 AI 요청 없음 · Gemini에는 복사한 내용을 직접 붙여넣으세요." : bridge.notice)
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }.padding(20).frame(width: 560,height: 520)
        .onChange(of: bridge.cap) { _, _ in bridge.update(live.book,force:true) }
        .translationTask(live.configuration) { session in await live.translate(session) }
    }
}
