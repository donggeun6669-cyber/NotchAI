import AppKit
import EventKit
import Observation

/// A single live source for the desktop, calendar and notch. File fallback is always read-only.
@MainActor
@Observable
final class RemindersToDoReader {
    nonisolated static let listName = "오늘 할 일"
    private(set) var todos: [CalendarToDo]?
    private(set) var undoItem: CalendarToDo?
    private(set) var problem: String?
    private(set) var writable = false
    @ObservationIgnored private var store = EKEventStore()
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var status = EKEventStore.authorizationStatus(for: .reminder)
    @ObservationIgnored private var fetching = false
    @ObservationIgnored private var again = false
    @ObservationIgnored private var listID: String?
    @ObservationIgnored private var resetFeedback: Task<Void, Never>?

    func start() {
        if status == .notDetermined {
            store.requestFullAccessToReminders { @Sendable [weak self] _, _ in
                Task { @MainActor in self?.poll() }
            }
        }
        listen()
        reload()
    }

    func poll() {
        let now = EKEventStore.authorizationStatus(for: .reminder)
        guard now != status else { return }
        status = now
        // An EKEventStore created before the grant may not receive change events.
        store = EKEventStore()
        listen()
        reload()
    }

    private func listen() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    private var list: EKCalendar? {
        guard status == .fullAccess else { return nil }
        let matches = store.calendars(for: .reminder).filter { $0.title == Self.listName }
        return matches.count == 1 ? matches.first : nil
    }

    func openList(_ selected: CalendarToDo? = nil) {
        // On macOS opening a REMCDList link alone may leave the smart Today view selected.
        // An item link also selects its containing list.
        if let list {
            let row = selected ?? todos?.first
            if let id = row?.reminderID, let item = store.calendarItem(withIdentifier: id) as? EKReminder,
               item.calendar.calendarIdentifier == list.calendarIdentifier,
               let link = URL(string: "x-apple-reminderkit://REMCDReminder/")?.appendingPathComponent(id),
               NSWorkspace.shared.open(link) { return }
            if let link = URL(string: "x-apple-reminderkit://REMCDList/")?.appendingPathComponent(list.calendarIdentifier),
               NSWorkspace.shared.open(link) { return }
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.reminders") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    func reload() {
        if fetching { again = true; return }
        guard let list else {
            todos = nil
            listID = nil
            writable = false
            undoItem = nil
            return
        }
        let id = list.calendarIdentifier
        let canEdit = list.allowsContentModifications
        fetching = true
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil,
                                                               calendars: [list])
        store.fetchReminders(matching: predicate) { @Sendable [weak self] reminders in
            let rows = reminders.map { values in
                Self.rows(values.map {
                    ($0.calendarItemIdentifier, $0.title, $0.dueDateComponents, $0.creationDate)
                })
            }
            Task { @MainActor in
                guard let self else { return }
                self.fetching = false
                // Never put a stale pre-save result back on either surface.
                if self.again {
                    self.again = false
                    self.reload()
                    return
                }
                self.listID = id
                self.writable = canEdit && rows != nil
                self.todos = rows
            }
        }
    }

    private func feedback(_ error: String? = nil, undo: CalendarToDo? = nil) {
        resetFeedback?.cancel()
        problem = error
        undoItem = undo
        resetFeedback = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            self?.undoItem = nil
            self?.problem = nil
        }
    }

    /// Resolve again by identifier. Titles, order and even dates can be duplicated or changed.
    func setDone(_ row: CalendarToDo, done: Bool = true) {
        guard let id = row.reminderID, writable, let list, list.calendarIdentifier == listID,
              list.allowsContentModifications,
              let item = store.calendarItem(withIdentifier: id) as? EKReminder,
              item.calendar.calendarIdentifier == listID,
              Self.matches(row, id: item.calendarItemIdentifier, title: item.title, due: item.dueDateComponents),
              item.isCompleted != done, done || undoItem?.reminderID == id else {
            feedback("목록이 변경됐어요. 다시 확인해 주세요.")
            reload()
            return
        }
        if item.hasRecurrenceRules {
            feedback("반복 항목은 미리 알림에서 체크해 주세요.")
            openList(row)
            return
        }
        item.isCompleted = done
        do {
            try store.save(item, commit: true)
            if done { todos?.removeAll { $0.reminderID == id } }
            feedback(undo: done ? row : nil)
        } catch {
            _ = item.refresh()
            feedback("저장하지 못했어요. 미리 알림을 확인해 주세요.")
        }
        reload()
    }

    nonisolated static func matches(_ row: CalendarToDo, id: String, title: String?, due: DateComponents?) -> Bool {
        row.reminderID == id && row.title == title?.trimmingCharacters(in: .whitespacesAndNewlines)
            && row.date == day(due, .current)
    }

    nonisolated private static func day(_ due: DateComponents?, _ calendar: Calendar) -> Date? {
        guard let year = due?.year, let month = due?.month, let day = due?.day else { return nil }
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    nonisolated static func todos(from reminders: [(title: String?, due: DateComponents?, created: Date?)],
                                  calendar: Calendar = .current) -> [CalendarToDo] {
        rows(reminders.map { (nil, $0.title, $0.due, $0.created) }, calendar: calendar)
    }

    nonisolated static func rows(_ reminders: [(String?, String?, DateComponents?, Date?)],
                                 calendar: Calendar = .current) -> [CalendarToDo] {
        reminders.compactMap { id, name, due, created -> (CalendarToDo, Date)? in
            let title = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            return (CalendarToDo(reminderID: id, title: title, date: day(due, calendar)), created ?? .distantPast)
        }.sorted {
            let a = $0.0.date ?? .distantFuture, b = $1.0.date ?? .distantFuture
            return a != b ? a < b : $0.1 < $1.1
        }.map(\.0)
    }
}
