import SwiftUI
import AppKit

struct NotchLectureControl: View {
    let live: LiveLecture
    let recorder: RecorderService
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("실시간 자막",systemImage:"captions.bubble.fill")
                    .font(.system(size:12,weight:.semibold))
                    .foregroundStyle(live.captionsWanted ? Color.mint : Color.white)
                Spacer()
                Text(live.koreanInput ? "한국어 자막" : "영어 → 한국어").font(.system(size:10)).foregroundStyle(.secondary)
                Toggle("실시간 자막",isOn:Binding(get:{live.captionsWanted},set:{ if $0 != live.captionsWanted { live.toggleCaptions() }}))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(.mint)
                    .disabled(live.example && live.busy)
            }
            if live.busy {
                Text(!live.warning.isEmpty ? live.warning : live.korean.isEmpty ? (live.book.last.isEmpty ? live.status : live.translationStatus) : live.korean)
                    .lineLimit(2).truncationMode(.head).font(.system(size:12,weight:.medium))
                if !live.koreanInput { Text(live.book.last).lineLimit(1).truncationMode(.head).font(.system(size:10)).foregroundStyle(.secondary) }
            } else {
                Text(!live.captionFailure.isEmpty ? live.captionFailure : recorder.isRunning ? "녹음을 유지한 채 자막을 켤 수 있어요." : live.captionsWanted ? "녹음을 시작하면 자막도 함께 켜져요." : "녹음 중에도 자막을 켜고 끌 수 있어요.")
                    .font(.system(size:10.5)).foregroundStyle(live.captionFailure.isEmpty ? Color.secondary : .orange).lineLimit(2)
            }
            HStack(spacing: 8) {
                Picker("강의 언어",selection: Binding(get:{live.koreanInput},set:{live.koreanInput=$0})) {
                    Text("영어").tag(false)
                    Text("한국어").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width:108).controlSize(.small).disabled(live.busy)
                Menu {
                    if !live.koreanInput {
                        Button(live.british ? "미국 영어" : "✓ 미국 영어") { live.british = false }
                        Button(live.british ? "✓ 영국 영어" : "영국 영어") { live.british = true }
                    }
                    Toggle("작은 소리 보정",isOn: Binding(get:{live.boost},set:{live.boost=$0}))
                } label: { Image(systemName:"slider.horizontal.3") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(live.busy).help("음성 인식 설정")
                Spacer()
                if live.running && live.translationStatus.contains("실패") {
                    Button("번역 재시도") { live.prepareTranslation() }
                } else {
                    Button(live.koreanInput ? "해설용 복사" : "번역용 복사") { live.bridge.copy(live.book) }.disabled(live.book.last.isEmpty)
                }
            }.font(.caption).buttonStyle(.plain).foregroundStyle(.mint)
        }
    }
}

struct TodayLinks: View {
    private struct Site: Identifiable {
        let id: String
        let icon: String
        let url: String
        let tint: Color
    }
    private let links: [Site] = [
        Site(id:"상황판",icon:"calendar",url:"",tint:NotchPalette.gold),
        Site(id:"아이캠퍼스",icon:"book.closed.fill",url:"https://icampus.skku.edu/",tint:.cyan),
        Site(id:"성대",icon:"building.columns.fill",url:"https://www.skku.edu/",tint:.mint),
        Site(id:"GLS",icon:"person.text.rectangle.fill",url:"https://portal.skku.edu/",tint:.green),
        Site(id:"레스터",icon:"graduationcap.fill",url:"https://le.ac.uk/",tint:Color(red:1,green:0.55,blue:0.61))
    ]
    var body: some View {
        Divider().overlay(.white.opacity(0.12))
        HStack(spacing: 6) {
            ForEach(links) { item in
                Button {
                    if let link = item.url.isEmpty ? WeeklyBoardWeb.boardURL : URL(string:item.url) {
                        NSWorkspace.shared.open(link)
                    } else { NSSound.beep() }
                } label: {
                    VStack(spacing:5) {
                        Image(systemName:item.icon).font(.system(size:16,weight:.medium)).foregroundStyle(item.tint)
                        Text(item.id).font(.system(size:10,weight:.medium)).foregroundStyle(.white.opacity(0.88))
                    }.frame(maxWidth:.infinity).frame(height:52)
                        .background(RoundedRectangle(cornerRadius:10).fill(item.tint.opacity(0.09)))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help(item.id == "GLS" ? "킹고포털에서 GLS 열기" : item.id)
            }
        }
    }
}
