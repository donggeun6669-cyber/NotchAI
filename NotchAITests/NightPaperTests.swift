import Foundation
import SwiftUI
import Testing
@testable import NotchAI

@MainActor
struct NightPaperTests {
    private let day = DateComponents(year: 2026, month: 12, day: 15)
    private var now: Date { Calendar.current.date(from: day)! }

    @Test func clockDoesNotLoseTheAfternoon() {
        #expect(NightPaper.clock(now.addingTimeInterval(13 * 3600 + 29 * 60)) == "13:29")
        #expect(NightPaper.clock(now) == "00:00")
    }

    @Test func duplicatesHaveSeparateTargets() {
        let rows = RemindersToDoReader.rows([("A","읽기",day,nil), ("B","읽기",day,nil)])
        #expect(Set(rows.map(\.id)) == Set(["A","B"]))
        let item = rows.first { $0.id == "B" }!
        #expect(RemindersToDoReader.matches(item,id:"B",title:"읽기",due:day))
        #expect(!RemindersToDoReader.matches(item,id:"A",title:"읽기",due:day))
        #expect(!RemindersToDoReader.matches(item,id:"B",title:"다른 일",due:day))
        #expect(!RemindersToDoReader.matches(item,id:"B",title:"읽기",due:nil))
    }

    @Test func scheduleFallbackHasNoWritableIDs() {
        let saved = ScheduleService.parse(Data(#"{"TD":[["읽기","12-15"]]}"#.utf8), now:now)
        #expect(saved.todos.count == 1)
        #expect(saved.todos.first?.reminderID == nil)
        #expect(!RemindersToDoReader.matches(saved.todos[0],id:"B",title:"읽기",due:day))
    }

    @Test func todayIncludesLateButNotFuture() {
        let rows = RemindersToDoReader.rows([("1","오늘",day,nil),("2","미정",nil,nil),
            ("3","나중",DateComponents(year:2026,month:12,day:18),nil),
            ("4","먼저",DateComponents(year:2026,month:12,day:14),nil)])
        #expect(ScheduleService.todos(rows,on:now,now:now).map(\.id) == ["4","1","2"])
        #expect(rows.map { NightPaper.label($0.date,now:now) } == ["D+1","오늘","D-3",""])
    }

    @Test func upcomingSkipsFinishedAndOrdersAcrossSources() {
        let json = #"{"DL":[["12-15","09:00","지난 시험"],["12-16","","제출"]],"CL":[["12-15","13:00","13:50","수업","101"]],"EV":[["12-15","12-15","17:00","18:00","미팅"]]}"#
        let snapshot = ScheduleService.parse(Data(json.utf8),now:now)
        #expect(NightPaper.next(snapshot,now:now.addingTimeInterval(36000))?.2 == "수업")
        #expect(NightPaper.next(snapshot,now:now.addingTimeInterval(54000))?.2 == "미팅")
        #expect(NightPaper.next(snapshot,now:now.addingTimeInterval(72000))?.2 == "제출")
        #expect(NightPaper.next(snapshot,now:now.addingTimeInterval(172800)) == nil)
    }
}
