import AppKit
import Darwin
import Foundation

/// Which apps are using the CPU, memory and energy (2026-11-10). Stats showed this when its menu
/// bar numbers were clicked; after Stats was removed on 2026-11-09 nothing did, and a 70° Mac had no
/// visible cause. The cat's menu now lists the top five of each.
///
/// The numbers come from `/usr/bin/top` (two samples one second apart, so CPU and energy are
/// the last second, not an average since launch): it reads every process, including the system's
/// (WindowServer, kernel_task), without admin rights. It runs only while the menu is open.
struct TopProcessRow: Equatable, Sendable {
    let pid: Int32
    /// `top`'s name (cut to 16 characters).
    let command: String
    /// Percent of one core (Activity Monitor's %CPU): can pass 100.
    let cpu: Double
    /// Physical footprint in bytes (`top`'s MEM, Activity Monitor's 「메모리」).
    let memoryBytes: Double
    /// Activity Monitor's 「에너지 영향」.
    let power: Double
}

enum TopOutputParser {
    /// The rows of the last sample in `top -l N -stats pid,command,cpu,mem,power` output.
    static func parse(_ text: String) -> [TopProcessRow] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let header = lines.lastIndex(where: { $0.hasPrefix("PID") }) else { return [] }
        return lines[(header + 1)...].compactMap(row)
    }

    /// 「413   WindowServer     49.1 697M+ 72.9」: the name can hold spaces, so the numbers are
    /// read from both ends.
    static func row<S: StringProtocol>(_ line: S) -> TopProcessRow? {
        let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard parts.count >= 5, let pid = Int32(parts[0]),
              let power = Double(parts[parts.count - 1]),
              let memory = bytes(parts[parts.count - 2]),
              let cpu = Double(parts[parts.count - 3]) else { return nil }
        let command = parts[1..<(parts.count - 3)].joined(separator: " ")
        return TopProcessRow(pid: pid, command: command, cpu: cpu, memoryBytes: memory, power: power)
    }

    /// 「697M+」「5728K」「1.2G-」「12B」 → bytes (the trailing +/- is the change since the last sample).
    static func bytes<S: StringProtocol>(_ text: S) -> Double? {
        var value = String(text)
        while let last = value.last, last == "+" || last == "-" { value.removeLast() }
        guard let unit = value.last else { return nil }
        let multiplier: Double
        switch unit {
        case "B": multiplier = 1
        case "K": multiplier = 1024
        case "M": multiplier = 1024 * 1024
        case "G": multiplier = 1024 * 1024 * 1024
        case "T": multiplier = 1024 * 1024 * 1024 * 1024
        default: return Double(value)
        }
        value.removeLast()
        return Double(value).map { $0 * multiplier }
    }
}

/// One line of the menu: an app with its helpers added up (Claude's renderer and GPU helpers are
/// 「Claude」), or a system process by itself.
struct TopApp: Equatable, Sendable {
    let name: String
    /// What a system process does, in a few words (「화면 그리기」), when it is a well-known one.
    let note: String?
    /// The `.app` bundle, for the icon.
    let bundlePath: String?
    var cpu: Double
    var memoryBytes: Double
    var power: Double
}

enum TopAppGrouping {
    /// The outermost `.app` in an executable's path: helpers inside an app belong to that app.
    /// 「/Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/…」 → 「/Applications/Claude.app」.
    static func bundlePath(forExecutable path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return path.hasSuffix(".app") ? path : nil }
        return String(path[..<path.index(range.lowerBound, offsetBy: 4)])
    }

    /// System processes people meet in this list, in plain words.
    static let notes: [String: String] = [
        "WindowServer": "화면 그리기",
        "kernel_task": "맥이 뜨거울 때 식히는 중",
        "mds_stores": "Spotlight 색인",
        "mds": "Spotlight 색인",
        "mdworker_shared": "Spotlight 색인",
        "backupd": "Time Machine 백업",
        "photoanalysisd": "사진 분석",
        "bird": "iCloud 동기화",
        "cloudd": "iCloud 동기화",
        "fileproviderd": "iCloud·드라이브 파일",
        "coreaudiod": "소리",
        "softwareupdated": "소프트웨어 업데이트",
        "launchd": "시스템 시작 관리",
        "logd": "시스템 기록",
        "airportd": "Wi-Fi",
        "bluetoothd": "블루투스",
        "MenuBarAgent": "메뉴 막대",
        "ControlCenter": "제어 센터",
        "Dock": "Dock",
        "Finder": "Finder",
        "syspolicyd": "앱 보안 검사",
        "XprotectService": "악성 코드 검사",
        "trustd": "인증서 확인",
        "tccd": "개인정보 권한",
        "corespotlightd": "Spotlight 색인",
    ]

    /// Adds helpers up into their app. `path(pid)` gives a process's executable path.
    static func group(_ rows: [TopProcessRow], path: (Int32) -> String?) -> [TopApp] {
        var apps: [String: TopApp] = [:]
        for row in rows {
            let executable = path(row.pid)
            let bundle = executable.flatMap(bundlePath(forExecutable:))
            let key: String
            let name: String
            if let bundle {
                key = bundle
                name = displayName(ofBundle: bundle)
            } else {
                // A system process: the full executable name (top cuts it to 16 characters).
                name = executable.map { ($0 as NSString).lastPathComponent } ?? row.command
                key = "process:\(name)"
            }
            if var app = apps[key] {
                app.cpu += row.cpu
                app.memoryBytes += row.memoryBytes
                app.power += row.power
                apps[key] = app
            } else {
                apps[key] = TopApp(name: name, note: bundle == nil ? notes[name] : nil, bundlePath: bundle,
                                   cpu: row.cpu, memoryBytes: row.memoryBytes, power: row.power)
            }
        }
        return Array(apps.values)
    }

    /// 「Claude」 for /Applications/Claude.app (Finder's name, in the Mac's language).
    static func displayName(ofBundle path: String) -> String {
        let shown = FileManager.default.displayName(atPath: path)
        return shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
    }

    static func top(_ apps: [TopApp], by value: (TopApp) -> Double, count: Int = 5) -> [TopApp] {
        Array(apps.filter { value($0) > 0 }
            .sorted { value($0) != value($1) ? value($0) > value($1) : $0.name < $1.name }
            .prefix(count))
    }
}

/// Runs `top` off the main thread and hands back the grouped apps.
final class TopAppsSampler: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.dongeun.NotchAI.top-apps", qos: .utility)
    private let lock = NSLock()
    private var running = false

    /// Measures (about 1.5 s) and calls `done` on the main thread. A call while one is running is dropped.
    func sample(_ done: @escaping @MainActor ([TopApp]) -> Void) {
        lock.lock()
        if running { lock.unlock(); return }
        running = true
        lock.unlock()
        queue.async { [weak self] in
            let apps = Self.measure()
            self?.lock.lock()
            self?.running = false
            self?.lock.unlock()
            DispatchQueue.main.async { MainActor.assumeIsolated { done(apps) } }
        }
    }

    static func measure() -> [TopApp] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/top")
        process.arguments = ["-l", "2", "-s", "1", "-n", "1000", "-stats", "pid,command,cpu,mem,power"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let rows = TopOutputParser.parse(String(decoding: data, as: UTF8.self))
        return TopAppGrouping.group(rows, path: executablePath)
    }

    static func executablePath(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }
}
