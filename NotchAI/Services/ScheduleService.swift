import Foundation
import Observation

/// Appointments and deadlines for the notch calendar, read from the file DEAN's `schedule-sync`
/// already writes for the 상황판 (`sync_all.py` rebuilds it from the originals). Read-only:
/// nothing here has to be kept up to date by hand, and the notch says when that file is old
/// instead of inventing anything.
@MainActor
@Observable
final class ScheduleService: CalendarSource {
    /// The one copy inside DEAN (2026-09-22). The old copy in Widgy's group container stopped
    /// being written that day and only goes stale.
    nonisolated static let dataURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Documents/DEAN/06_RESOURCES/setup/schedule-sync/dean_schedule.json")
    /// The file is rebuilt by `sync_all.py`; older than this and it is probably stale.
    static let staleAfter: TimeInterval = 36 * 3600

    struct ClassSlot: Equatable, Identifiable, Sendable {
        let id = UUID()
        var start: Date
        var end: Date
        var name: String
        var room: String
        var note: String
    }

    typealias Item = CalendarItem
    typealias ToDo = CalendarToDo

    struct Snapshot: Equatable, Sendable {
        var updated: Date?
        var classes: [ClassSlot] = []
        var deadlines: [Item] = []
        var events: [Item] = []
        var todos: [ToDo] = []

        /// Deadlines and appointments together, in date order (all-day ones first on a day).
        var items: [Item] {
            (deadlines + events).sorted {
                $0.date != $1.date ? $0.date < $1.date : $0.kind == .deadline && $1.kind == .appointment
            }
        }
    }

    private(set) var snapshot = Snapshot()
    private(set) var fileMissing = false
    /// The to-dos live from Reminders; the file's TD snapshot only when Reminders cannot be read.
    let reminders = RemindersToDoReader()

    private var lastModified: Date?
    private var isReading = false

    var isStale: Bool {
        guard let updated = snapshot.updated else { return true }
        return Date.now.timeIntervalSince(updated) > Self.staleAfter
    }

    var notice: CalendarNotice? {
        if fileMissing {
            return CalendarNotice(text: "일정 읽기 실패", help: Self.dataURL.path)
        }
        if isStale {
            return CalendarNotice(text: "오래된 자료", help: "상황판 동기화(sync_all.py)가 하루 넘게 돌지 않았습니다")
        }
        return nil
    }
    var showsKindLegend: Bool { true }
    var emptyWord: String { "약속·마감·할 일" }

    /// Everything on one day.
    func items(on day: Date) -> [Item] {
        snapshot.items.filter { $0.covers(day) }
    }

    /// To-dos for a day. Today also gets the undated ones and the ones left over from earlier days.
    func todos(on day: Date, now: Date = .now) -> [ToDo] {
        Self.todos(reminders.todos ?? snapshot.todos, on: day, now: now)
    }

    @ObservationIgnored private var directoryWatch: DispatchSourceFileSystemObject?
    private(set) var watchFailed = false
    @ObservationIgnored private var openingWatch = false
    @ObservationIgnored private var needsRead = false
    @ObservationIgnored private var isStarted = false

    func start() {
        guard !isStarted else { return }
        isStarted = true
        reminders.start()
        poll()
    }

    nonisolated static func todos(_ todos: [ToDo], on day: Date, now: Date = .now) -> [ToDo] {
        let calendar = Calendar.current
        let target = calendar.startOfDay(for: day)
        let today = calendar.startOfDay(for: now)
        return todos.filter { todo in
            guard let date = todo.date else { return target == today }
            let planned = calendar.startOfDay(for: date)
            return target == today ? planned <= today : planned == target
        }
    }

    /// What is still ahead from today through `last`: anything starting in that window, and a
    /// period that is already running.
    func upcoming(through last: Date, now: Date = .now) -> [Item] {
        Self.upcoming(snapshot.items, through: last, now: now)
    }

    nonisolated static func upcoming(_ items: [Item], through last: Date, now: Date = .now) -> [Item] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let lastDay = calendar.startOfDay(for: last)
        return items.filter {
            calendar.startOfDay(for: $0.end) >= today && calendar.startOfDay(for: $0.date) <= lastDay
        }
    }

    nonisolated static func daysLeft(_ date: Date, from now: Date = .now) -> Int {
        CalendarMath.daysLeft(date, from: now)
    }

    nonisolated static func weeks(from now: Date, before: Int = 0, count: Int = 3) -> [[Date]] {
        CalendarMath.weeks(from: now, before: before, count: count)
    }

    /// The file is read off the main thread: a main-thread read here once froze the app before
    /// its window even appeared (it used to live in another app's container).
    // Both the board and the one-minute TD export replace the file atomically.
    // Watch its directory so replacing the inode does not break the subscription.
    private func watchDirectory() {
        guard directoryWatch == nil, !openingWatch, !watchFailed, !fileMissing else { return }
        openingWatch = true
        let path = Self.dataURL.deletingLastPathComponent().path
        Task.detached(priority: .utility) { [weak self] in
            let fd = open(path, O_EVTONLY | O_CLOEXEC)
            await MainActor.run {
                self?.openingWatch = false
                guard fd >= 0 else { self?.watchFailed = true; return }
                guard let self, self.directoryWatch == nil, !self.fileMissing, !self.watchFailed else { close(fd); return }
                let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                    eventMask: [.write, .rename, .delete, .revoke], queue: .main)
                source.setCancelHandler { close(fd) }
                source.setEventHandler { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, let watch = self.directoryWatch else { return }
                        if !watch.data.intersection([.delete, .rename, .revoke]).isEmpty {
                            watch.cancel()
                            self.directoryWatch = nil
                            self.watchFailed = true
                            return
                        }
                        self.poll()
                    }
                }
                self.directoryWatch = source
                source.resume()
                self.poll()
            }
        }
    }

    // Reading is attempted once on launch. A denied read never schedules another one.
    func retrySchedule() {
        watchFailed = false
        fileMissing = false
        lastModified = nil
        poll()
    }

    func poll() {
        reminders.poll()
        guard !fileMissing, !watchFailed else { return }
        guard !isReading else { needsRead = true; return }
        isReading = true
        let known = lastModified
        Task.detached(priority: .utility) {
            let url = ScheduleService.dataURL
            let modified = ScheduleService.modificationDate(of: url)
            let data = modified != nil && modified != known ? try? Data(contentsOf: url) : nil
            let parsed = data.map { ScheduleService.parse($0) }
            await MainActor.run {
                self.isReading = false
                defer {
                    if self.needsRead { self.needsRead = false; self.poll() }
                }
                if modified == nil || (modified != known && data == nil) {
                    self.fileMissing = true
                    self.needsRead = false
                    self.directoryWatch?.cancel()
                    self.directoryWatch = nil
                    return
                }
                self.watchDirectory()
                guard let modified, modified != known else { return }
                guard let parsed, parsed.updated != nil else { return }
                self.lastModified = modified
                self.snapshot = parsed
            }
        }
    }

    /// When the file last changed, asked of the file system every time. `URL.resourceValues` keeps
    /// the answer inside the URL, and off the main thread nothing ever clears it: asked of the one
    /// static `dataURL`, the date stayed at its first value, so from 2026-09-20 to 2026-10-20 the
    /// notch read the file once at launch and never again (a sync showed only after a restart).
    nonisolated static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// The widget file: CL = classes, DL = deadlines, EV = events, TD = open to-dos (dates are
    /// "MM-DD"). EV rows are [first day, last day, start, end, title]; TD rows are [title, day].
    nonisolated static func parse(_ data: Data, now: Date = .now) -> Snapshot {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return Snapshot() }
        var snapshot = Snapshot()

        if let updated = object["updated"] as? String {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
            formatter.timeZone = .current
            snapshot.updated = formatter.date(from: updated)
        }

        for row in object["CL"] as? [[String]] ?? [] where row.count >= 5 {
            guard let start = date(row[0], time: row[1], now: now),
                  let end = date(row[0], time: row[2], now: now) else { continue }
            snapshot.classes.append(ClassSlot(start: start, end: end, name: row[3], room: row[4],
                                              note: row.count > 5 ? row[5] : ""))
        }
        snapshot.classes.sort { $0.start < $1.start }

        for row in object["DL"] as? [[String]] ?? [] where row.count >= 3 {
            guard let day = date(row[0], time: row[1].isEmpty ? "23:59" : row[1], now: now) else { continue }
            snapshot.deadlines.append(Item(date: day, end: day, time: row[1], title: row[2], kind: .deadline))
        }

        for row in object["EV"] as? [[String]] ?? [] where row.count >= 5 {
            guard let day = date(row[0], time: row[2], now: now) else { continue }
            // The last day is read relative to the first, so a period over New Year stays in order.
            var last = date(row[1], time: "00:00", now: day) ?? day
            if last < Calendar.current.startOfDay(for: day) { last = day }
            snapshot.events.append(Item(date: day, end: last, time: row[2], title: row[4], kind: .appointment))
        }

        for row in object["TD"] as? [[String]] ?? [] where !row.isEmpty {
            let title = row[0].trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { continue }
            let day = row.count > 1 && !row[1].isEmpty ? date(row[1], time: "00:00", now: now) : nil
            snapshot.todos.append(ToDo(title: title, date: day))
        }

        return snapshot
    }

    /// "09-21" + "13:30" → a date this school year: months far in the past belong to next year.
    nonisolated static func date(_ monthDay: String, time: String, now: Date = .now) -> Date? {
        let dayParts = monthDay.split(separator: "-").compactMap { Int($0) }
        guard dayParts.count == 2 else { return nil }
        let timeParts = time.split(separator: ":").compactMap { Int($0) }
        let calendar = Calendar.current
        var components = DateComponents()
        components.year = calendar.component(.year, from: now)
        components.month = dayParts[0]
        components.day = dayParts[1]
        components.hour = timeParts.first ?? 0
        components.minute = timeParts.count > 1 ? timeParts[1] : 0
        guard let candidate = calendar.date(from: components) else { return nil }
        // A date more than half a year behind is next year's (December → January).
        if candidate.timeIntervalSince(now) < -180 * 24 * 3600 {
            components.year = (components.year ?? 0) + 1
            return calendar.date(from: components)
        }
        return candidate
    }
}
