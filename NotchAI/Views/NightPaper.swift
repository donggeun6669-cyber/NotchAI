import AppKit
import SwiftUI

/// Remain on the desktop except when explicitly summoned from the notch.
@MainActor
final class NightPaperPanel: NSObject, NSWindowDelegate {
    private final class PaperWindow: NSPanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { NightPaperPanel.dismissPeek() }
    }
    private let panel = PaperWindow(contentRect: NSRect(origin: .zero, size: NightPaper.size),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let key = "nightPaper.position"
    private var placing = false

    init(schedule: ScheduleService) {
        super.init()
        panel.title = "별밤 · 오늘 할 일"
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .init(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        panel.isMovableByWindowBackground = false
        panel.animationBehavior = .none
        let host = NSHostingView(rootView: NightPaper(schedule: schedule))
        host.sizingOptions = []
        panel.contentView = host
        panel.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(place),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(place),
            name: .nightPaperChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reveal),
            name: .nightPaperReveal, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(lower),
            name: .nightPaperLower, object: nil)
        place()
    }

    static func dismissPeek() {
        NotificationCenter.default.post(name: .nightPaperLower, object: nil)
    }

    static func peek() {
        NotificationCenter.default.post(name: .nightPaperReveal, object: nil)
    }
    @objc private func reveal() {
        if !panel.isVisible { Self.show(true) }
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        panel.makeKeyAndOrderFront(nil)
    }

    func windowDidResignKey(_ notification: Notification) { lower() }

    @objc private func lower() {
        panel.level = .init(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    }

    @objc private func place() {
        lower()
        placing = true
        defer { placing = false }
        guard !UserDefaults.standard.bool(forKey: "nightPaper.hidden"),
              let first = NSScreen.screens.first else { panel.orderOut(nil); return }
        let old = UserDefaults.standard.string(forKey: key).map { NSRectFromString($0) }
        let saved = old.flatMap { rect in NSScreen.screens.first { $0.visibleFrame.contains(rect) } }
        let f = first.visibleFrame
        let initial = NSPoint(x: f.minX + 22, y: max(f.minY + 16, f.maxY - NightPaper.size.height - 206))
        panel.setFrameOrigin(saved != nil ? old!.origin : initial)
        panel.orderFrontRegardless()
    }

    func windowDidMove(_ notification: Notification) {
        guard !placing, panel.isVisible, NSScreen.screens.contains(where: { $0.visibleFrame.contains(panel.frame) }) else { return }
        UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: key)
    }
    static func show(_ enabled: Bool, reset: Bool = false) {
        if reset { UserDefaults.standard.removeObject(forKey: "nightPaper.position") }
        UserDefaults.standard.set(!enabled, forKey: "nightPaper.hidden")
        NotificationCenter.default.post(name: .nightPaperChanged, object: nil)
    }
}

private extension Notification.Name {
    static let nightPaperLower = Notification.Name("NotchAI.NightPaperLower")
    static let nightPaperReveal = Notification.Name("NotchAI.NightPaperReveal")
    static let nightPaperChanged = Notification.Name("NotchAI.NightPaperChanged")
}

private struct NightPaperDrag: NSViewRepresentable {
    final class Handle: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ nsView: Handle, context: Context) {}
}

struct NightPaper: View {
    static let size = CGSize(width: 374, height: 323)
    let schedule: ScheduleService
    @AppStorage("nightPaper.todayOnly") private var todayOnly = false
    @State private var hover: String?
    private var live: RemindersToDoReader { schedule.reminders }
    private let ink = Color(red: 0.09, green: 0.126, blue: 0.235)
    private let dim = Color(red: 0.32, green: 0.344, blue: 0.425)
    private let moon = Color(red: 1, green: 0.875, blue: 0.64)
    private let red = Color(red: 0.63, green: 0.265, blue: 0.188)

    static func next(_ snapshot: ScheduleService.Snapshot, now: Date) -> (Date, String, String)? {
        let today = Calendar.current.startOfDay(for: now)
        var candidates = snapshot.items.compactMap { item -> (Date, String, String)? in
            guard item.date >= today && (item.time.isEmpty || item.date >= now) else { return nil }
            return (item.date, item.kind == .deadline ? "마감" : "일정", item.title)
        }
        candidates += snapshot.classes.filter { $0.start >= now }.map { ($0.start, "수업", $0.name) }
        return candidates.min(by: { $0.0 < $1.0 })
    }

    static func label(_ date: Date?, now: Date) -> String {
        guard let date else { return "" }
        let d = ScheduleService.daysLeft(date, from: now)
        return d < 0 ? "D+\(-d)" : d == 0 ? "오늘" : d == 1 ? "내일" : "D-\(d)"
    }

    static func clock(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    private func openBoard() {
        NightPaperPanel.dismissPeek()
        if let url = WeeklyBoardWeb.boardURL { NSWorkspace.shared.open(url) }
        else { NSSound.beep() }
    }

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            let now = timeline.date
            let rows = live.todos ?? schedule.snapshot.todos
            let today = ScheduleService.todos(rows, on: now, now: now)
            let entries = todayOnly ? today : rows
            VStack(spacing: 0) {
                sky(now)
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Button { NightPaperPanel.dismissPeek(); live.openList() } label: {
                            HStack(spacing: 5) {
                                Text("오늘 할 일").font(.system(size: 15, weight: .bold))
                                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .bold))
                            }.contentShape(Rectangle())
                        }.help("미리 알림에서 오늘 할 일 열기")
                        Spacer()
                        filter("오늘", today.count, true)
                        filter("전체", rows.count, false)
                    }.frame(height: 40)
                    rule
                    if entries.isEmpty {
                        VStack(spacing: 9) {
                            Image(systemName: "checkmark.circle").font(.system(size: 21))
                            Text(live.todos == nil ? "미리 알림을 확인해 주세요" :
                                    todayOnly ? "오늘 할 일을 모두 마쳤어요" : "남은 할 일이 없어요")
                        }.font(.system(size: 13)).foregroundStyle(dim).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView(.vertical) {
                            VStack(spacing: 0) {
                                ForEach(entries) { row in
                                    task(row, now)
                                    rule
                                }
                            }.scrollTargetLayout()
                        }.scrollTargetBehavior(.viewAligned).id(todayOnly)
                    }
                    HStack(spacing: 8) {
                        if let issue = live.problem {
                            Text(issue).foregroundStyle(red).lineLimit(1).help(issue)
                        } else if let undo = live.undoItem {
                            Button { live.setDone(undo, done: false) } label: {
                                Label("완료 취소", systemImage: "arrow.uturn.backward")
                            }.foregroundStyle(ink).help(undo.title)
                        } else if live.todos == nil || !live.writable {
                            Button(live.todos == nil ? "저장본 · 미리 알림 열기" : "읽기 전용 · 미리 알림 열기") { live.openList() }
                        } else {
                            let past = today.filter { ($0.date ?? now) < Calendar.current.startOfDay(for: now) }.count
                            Text(past > 0 ? "기한 지남  \(past)건" : "남은 할 일  \(rows.count)건")
                                .foregroundStyle(past > 0 ? red : dim)
                        }
                        Spacer(minLength: 0)
                        Button(action: openBoard) {
                            HStack(spacing: 5) {
                                Image(systemName: "calendar")
                                Text("상황판")
                                Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold))
                            }
                        }.fixedSize().help("학기 상황판 열기")
                    }.font(.system(size: 11.5, weight: .semibold)).foregroundStyle(dim).frame(height: 36)
                }.padding(.horizontal, 17).padding(.bottom, 2)
                .background(PaperTexture().padding(.top, -7))
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .background(ink).foregroundStyle(ink).buttonStyle(.plain)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.15)))
            .contextMenu {
                Button("바탕화면으로 보내기") { NightPaperPanel.dismissPeek() }
                Button("미리 알림 열기") { NightPaperPanel.dismissPeek(); live.openList() }
                Button("상황판 열기", action: openBoard)
                Button("새로고침") { schedule.retrySchedule(); live.reload() }
                Divider()
                Button("처음 위치로 이동") { NightPaperPanel.show(true, reset: true) }
                Button("위젯 숨기기") { NightPaperPanel.show(false) }
            }
        }
    }

    private var rule: some View { Rectangle().fill(ink.opacity(0.13)).frame(height: 0.5) }

    private func filter(_ name: String, _ count: Int, _ value: Bool) -> some View {
        let selected = todayOnly == value
        return Button { todayOnly = value } label: {
            Text("\(name) \(count)").font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
                .padding(.horizontal, 8).frame(height: 22)
                .foregroundStyle(selected ? Color.white : dim)
                .background(selected ? ink : ink.opacity(0.055), in: Capsule())
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func task(_ row: CalendarToDo, _ now: Date) -> some View {
        let late = (row.date ?? now) < Calendar.current.startOfDay(for: now)
        let enabled = live.writable && row.reminderID != nil
        return HStack(spacing: 5) {
            Button { live.setDone(row) } label: {
                Image(systemName: hover == row.id ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .regular)).foregroundStyle(hover == row.id ? ink : dim.opacity(0.8))
                    .frame(width: 23, height: 30).contentShape(Rectangle())
            }.accessibilityLabel("\(row.title) 완료").help("완료로 표시")
                .disabled(!enabled).onHover { hover = $0 && enabled ? row.id : nil }
            Button { NightPaperPanel.dismissPeek(); live.openList(row) } label: {
                HStack(spacing: 6) {
                    Text(row.title).lineLimit(1).truncationMode(.tail).font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 0)
                    Text(Self.label(row.date, now: now))
                        .font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(late ? red : dim).fixedSize()
                }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            }.help(row.title)
        }.frame(height: 32.5)
    }

    private func sky(_ now: Date) -> some View {
        let days = ["일","월","화","수","목","금","토"]
        let date = Calendar.current.dateComponents([.month,.day,.weekday], from: now)
        return ZStack(alignment: .leading) {
            NightSky()
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text("\(date.month!)월 \(date.day!)일").font(.system(size: 23, weight: .bold, design: .rounded))
                    Text(days[date.weekday! - 1]+"요일").font(.system(size: 13, weight: .medium))
                    Text(Self.clock(now))
                        .monospacedDigit().font(.system(size: 13, weight: .medium, design: .rounded)).opacity(0.8)
                }.foregroundStyle(Color(red: 1, green: 0.975, blue: 0.91))
                if let (date, kind, title) = Self.next(schedule.snapshot, now: now) {
                    Button(action: openBoard) {
                        HStack(spacing: 7) {
                            Text(schedule.isStale ? "저장본" : Self.label(date, now: now) + " " + kind)
                                .foregroundStyle(moon).fixedSize()
                            Text(title).lineLimit(1).foregroundStyle(.white)
                        }.font(.system(size: 12, weight: .semibold))
                    }.frame(maxWidth: 257, alignment: .leading).help(title)
                } else {
                    Button(action: openBoard) { Text("학기 상황판 열기 ↗").font(.caption).foregroundStyle(moon) }
                }
            }.padding(.leading, 20).padding(.bottom, 6)
            NightPaperDrag().frame(height: 47).offset(y: -17).help("달이나 날짜를 끌어서 이동")
        }.frame(height: 79.5)
    }
}

private struct Seed {
    var value: UInt64 = 33
    mutating func next() -> CGFloat {
        value = value &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(value >> 32) / 4294967296
    }
}

private struct NightSky: View {
    var body: some View {
        Canvas { c, size in
            let w = size.width, h = size.height
            let glow = Color(red: 1,green: 0.86,blue: 0.60)
            let center = CGPoint(x: w - 56, y: 33)
            let bounds = Path(CGRect(origin: .zero, size: size))
            c.fill(bounds, with: .linearGradient(Gradient(colors: [
                Color(red: 0.045, green: 0.068, blue: 0.183),
                Color(red: 0.09, green: 0.128, blue: 0.3),
                Color(red: 0.22, green: 0.185, blue: 0.39)
            ]), startPoint: .zero, endPoint: CGPoint(x: w, y: h)))
            c.fill(bounds, with: .radialGradient(Gradient(colors: [glow.opacity(0.34), .clear]),
                center: center, startRadius: 9, endRadius: 47))
            var rng = Seed()
            for i in 0..<280 {
                let x = rng.next() * w
                let y = i < 125 ? rng.next()*h : (w-x)*0.77 - 12 + (rng.next()+rng.next()-1)*38
                if x < 235 && i >= 125 { continue }
                let r = 0.5 + rng.next()*1.45
                let tint: Color = i % 7 == 0 ? glow : i % 3 == 0 ? .white : Color(red: 0.57,green: 0.69,blue: 1)
                c.fill(Path(ellipseIn: CGRect(x:x,y:y,width:r,height:r)),
                       with: .color(tint.opacity((x < 224 ? 0.25 : 0.86) * rng.next())))
            }
            for (x,y) in [(258.0,23.0),(351.0,38.0),(281.0,48.0)] {
                var p = Path()
                p.move(to: CGPoint(x:x-2.7,y:y)); p.addLine(to: CGPoint(x:x+2.7,y:y))
                p.move(to: CGPoint(x:x,y:y-3.5)); p.addLine(to: CGPoint(x:x,y:y+3.5))
                c.stroke(p,with:.color(.white.opacity(0.8)),lineWidth:0.8)
            }
            c.fill(Path(ellipseIn: CGRect(x:center.x-15,y:center.y-15,width:30,height:30)),
                   with: .linearGradient(Gradient(colors: [.white,glow]),startPoint: CGPoint(x:0,y:16),endPoint:CGPoint(x:0,y:47)))
            for i in 0...1 {
                var hill = Path()
                hill.move(to: CGPoint(x:0,y:h))
                hill.addQuadCurve(to: CGPoint(x:w,y:48+CGFloat(i)*11),control:CGPoint(x:310,y:86-CGFloat(i)*17))
                hill.addLine(to:CGPoint(x:w,y:h));hill.closeSubpath()
                c.fill(hill,with:.color(Color(red:0.035,green:0.049,blue:0.13).opacity(i == 0 ? 0.46 : 0.74)))
            }
        }.allowsHitTesting(false)
    }
}

private struct PaperTexture: View {
    var body: some View {
        Canvas { c, size in
            var rng = Seed()
            var p = Path()
            p.move(to: CGPoint(x: 0, y: 3))
            for i in stride(from: 0, through: Int(size.width)+3, by: 3) {
                p.addLine(to: CGPoint(x: CGFloat(i), y: 2 + rng.next()*2.1 + sin(CGFloat(i)*0.09)*1.3))
            }
            p.addLine(to: CGPoint(x:size.width,y:size.height)); p.addLine(to: CGPoint(x:0,y:size.height));p.closeSubpath()
            c.fill(p, with: .linearGradient(Gradient(colors: [
                Color(red:0.978,green:0.961,blue:0.9), Color(red:0.945,green:0.923,blue:0.864),
                Color(red:0.975,green:0.962,blue:0.918)]),startPoint:.zero,endPoint:CGPoint(x:size.width,y:size.height)))
            c.stroke(p,with:.color(.white.opacity(0.85)),lineWidth:1.6)
            c.clip(to:p)
            for i in 0...1 {
                var lines = Path()
                for _ in 0..<3600 {
                    let x = rng.next()*size.width, y = rng.next()*size.height
                    lines.move(to:CGPoint(x:x,y:y)); lines.addLine(to:CGPoint(x:x+rng.next()*2.2,y:y-rng.next()*1.25))
                }
                c.stroke(lines, with:.color(i == 0 ? .brown.opacity(0.085) : .white.opacity(0.32)),lineWidth:0.52)
            }
        }.allowsHitTesting(false)
    }
}
