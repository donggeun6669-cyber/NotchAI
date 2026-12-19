#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
s=NotchAI
mkdir -p test-out
t=$(mktemp -d "$PWD/test-out/docs.XXXXXX")
sed '/nonisolated static let dataURL = /,/appendingPathComponent/c\
    nonisolated static let dataURL = URL(fileURLWithPath: CommandLine.arguments[1])
' "$s/Services/ScheduleService.swift" > "$t/Schedule.swift"
cat > "$t/Test.swift" <<'SW'
import Foundation
@MainActor final class RemindersToDoReader {
    var todos: [CalendarToDo]? = nil
    func start() {}
    func poll() {}
}
@main enum Run {
    @MainActor static func main() async throws {
        let schedule = ScheduleService()
        let file = ScheduleService.dataURL
        func write(_ minute: Int) throws {
            try Data("{\"updated\":\"2026-12-19T14:0\(minute)\"}".utf8).write(to:file, options:.atomic)
        }
        func waitFor(_ condition: () -> Bool) async throws {
            for _ in 0..<100 {
                if condition() { return }
                try await Task.sleep(for:.milliseconds(40))
            }
            fatalError("Schedule did not update \(schedule.fileMissing) \(schedule.watchFailed) \(String(describing:schedule.snapshot.updated))")
        }
        schedule.start()
        try await waitFor { schedule.fileMissing }
        try write(1)
        for _ in 0..<10 { schedule.poll() }
        try await Task.sleep(for:.milliseconds(200))
        precondition(schedule.snapshot.updated == nil && schedule.fileMissing)
        schedule.retrySchedule()
        try await waitFor { schedule.snapshot.updated != nil }
        let before = schedule.snapshot.updated
        try await Task.sleep(for:.milliseconds(200))
        try write(2)
        try await waitFor { schedule.snapshot.updated != before }
        try FileManager.default.removeItem(at:file)
        try await waitFor { schedule.fileMissing }
        let last = schedule.snapshot.updated
        try write(3)
        try await Task.sleep(for:.milliseconds(250))
        precondition(schedule.snapshot.updated == last && schedule.fileMissing)
        print("PASS schedule failure stops retries, manual reconnect, file updates, revoked watch")
    }
}
SW
swiftc -swift-version 6 -parse-as-library -module-cache-path "$PWD/test-out/modules" "$s/Services/CalendarSource.swift" "$t/Schedule.swift" "$t/Test.swift" -o "$t/test"
"$t/test" "$t/test-schedule.json"
