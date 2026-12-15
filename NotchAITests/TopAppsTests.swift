import Foundation
import Testing
@testable import NotchAI

/// The cat's menu of the apps using the most CPU, memory and energy (2026-11-10).
struct TopAppsTests {
    static let sample = """
    Processes: 512 total, 3 running, 509 sleeping, 2731 threads
    PID   COMMAND          %CPU MEM   POWER
    413   WindowServer     12.0 600M  20.0
    PID   COMMAND          %CPU MEM    POWER
    413   WindowServer     49.1 697M+  72.9
    0     kernel_task      18.2 25M    0.0
    1318  Claude Helper (R 6.0  769M-  6.5
    1281  Claude           5.8  1.2G   4.0
    414   tccd             4.8  5728K  4.8
    """

    @Test func readsOnlyTheLastSample() {
        let rows = TopOutputParser.parse(Self.sample)
        #expect(rows.count == 5)
        #expect(rows[0] == TopProcessRow(pid: 413, command: "WindowServer", cpu: 49.1,
                                         memoryBytes: 697 * 1_048_576, power: 72.9))
        #expect(rows[2].command == "Claude Helper (R")   // a name with spaces
        #expect(rows[3].memoryBytes == 1.2 * 1_073_741_824)
        #expect(rows[4].memoryBytes == 5728 * 1024)
    }

    @Test func memorySuffixes() {
        #expect(TopOutputParser.bytes("12B") == 12)
        #expect(TopOutputParser.bytes("3K+") == 3072)
        let two = TopOutputParser.bytes("2M-")
        #expect(two == 2_097_152, "\(String(describing: two))")
        #expect(TopOutputParser.bytes("x") == nil)
    }

    @Test func helpersBelongToTheirOutermostApp() {
        #expect(TopAppGrouping.bundlePath(forExecutable:
            "/Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/Claude Helper (Renderer)")
            == "/Applications/Claude.app")
        #expect(TopAppGrouping.bundlePath(forExecutable: "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer") == nil)
        #expect(TopAppGrouping.bundlePath(forExecutable: "/Applications/Foo.app") == "/Applications/Foo.app")
    }

    @Test func groupsHelpersAndRanks() throws {
        let rows = TopOutputParser.parse(Self.sample)
        let paths: [Int32: String] = [
            413: "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer",
            1318: "/Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/Claude Helper (Renderer)",
            1281: "/Applications/Claude.app/Contents/MacOS/Claude",
            414: "/System/Library/PrivateFrameworks/TCC.framework/Support/tccd",
        ]   // kernel_task has no path: top's name is used
        let apps = TopAppGrouping.group(rows, path: { paths[$0] })
        #expect(apps.count == 4)
        let claude = try #require(apps.first { $0.bundlePath == "/Applications/Claude.app" })
        #expect(abs(claude.cpu - 11.8) < 0.001)
        #expect(claude.memoryBytes == 769 * 1_048_576 + 1.2 * 1_073_741_824)
        let window = try #require(apps.first { $0.name == "WindowServer" })
        #expect(window.note == "화면 그리기")
        #expect(apps.contains { $0.name == "kernel_task" && $0.note != nil })

        let byCPU = TopAppGrouping.top(apps, by: \.cpu, count: 2)
        #expect(byCPU.map(\.name) == ["WindowServer", "kernel_task"])
        let byEnergy = TopAppGrouping.top(apps, by: \.power)
        #expect(!byEnergy.contains { $0.name == "kernel_task" })   // 0 is left out
    }
}
