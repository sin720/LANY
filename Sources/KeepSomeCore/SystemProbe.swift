// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Darwin
import Foundation

public struct RunningProcess: Sendable {
    public var pid: Int32
    public var path: String
    public var memoryBytes: Int64
    public init(pid: Int32, path: String, memoryBytes: Int64) {
        self.pid = pid
        self.path = path
        self.memoryBytes = memoryBytes
    }
}

/// 扫描器接触系统的唯一入口。全部是只读操作，测试时可以整体替换。
public struct SystemProbe: Sendable {
    public var home: String
    public var appDirectories: [String]
    public var binDirectories: [String]
    public var launchAgentDirectories: [String]
    public var launchDaemonDirectories: [String]
    public var caskrooms: [String]
    public var now: Date
    public var lastUsed: @Sendable (String) -> Date?
    public var locateApp: @Sendable (String) -> String?
    public var processes: @Sendable () -> [RunningProcess]
    public var disabledLaunchLabels: @Sendable () -> [String: Bool]
    /// nil 表示没有检查登录项。
    public var loginItems: @Sendable () -> [LoginItem]?

    public init(
        home: String, appDirectories: [String], binDirectories: [String],
        launchAgentDirectories: [String], launchDaemonDirectories: [String], caskrooms: [String], now: Date,
        lastUsed: @escaping @Sendable (String) -> Date?,
        locateApp: @escaping @Sendable (String) -> String?,
        processes: @escaping @Sendable () -> [RunningProcess],
        disabledLaunchLabels: @escaping @Sendable () -> [String: Bool],
        loginItems: @escaping @Sendable () -> [LoginItem]?
    ) {
        self.home = home
        self.appDirectories = appDirectories
        self.binDirectories = binDirectories
        self.launchAgentDirectories = launchAgentDirectories
        self.launchDaemonDirectories = launchDaemonDirectories
        self.caskrooms = caskrooms
        self.now = now
        self.lastUsed = lastUsed
        self.locateApp = locateApp
        self.processes = processes
        self.disabledLaunchLabels = disabledLaunchLabels
        self.loginItems = loginItems
    }

    public static func live(checkLoginItems: Bool) -> SystemProbe {
        let home = NSHomeDirectory()
        let fixedBins = [
            "\(home)/.local/bin", "\(home)/.bun/bin", "\(home)/.cargo/bin", "\(home)/.opencode/bin",
            "\(home)/.npm-global/bin", "\(home)/.volta/bin", "\(home)/go/bin",
            "/opt/homebrew/bin", "/usr/local/bin",
        ]
        let nvmRoot = "\(home)/.nvm/versions/node"
        let nvmBins = ((try? FileManager.default.contentsOfDirectory(atPath: nvmRoot)) ?? []).sorted()
            .map { "\(nvmRoot)/\($0)/bin" }
        let pathBins = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
            .filter { $0.hasPrefix("/") }
        var seen = Set<String>()
        return SystemProbe(
            home: home,
            appDirectories: ["/Applications", "\(home)/Applications", "/Library/Input Methods", "\(home)/Library/Input Methods"],
            binDirectories: (fixedBins + nvmBins + pathBins).filter { seen.insert($0).inserted },
            launchAgentDirectories: ["\(home)/Library/LaunchAgents", "/Library/LaunchAgents"],
            launchDaemonDirectories: ["/Library/LaunchDaemons"],
            caskrooms: ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"],
            now: Date(),
            lastUsed: { path in
                NSMetadataItem(url: URL(fileURLWithPath: path))?.value(forAttribute: "kMDItemLastUsedDate") as? Date
            },
            locateApp: { bundleId in
                guard let path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)?.path,
                    FileManager.default.fileExists(atPath: path)
                else { return nil }
                return path
            },
            processes: listProcesses,
            disabledLaunchLabels: readDisabledLabels,
            loginItems: { checkLoginItems ? readLoginItems() : nil }
        )
    }

    @Sendable static func readDisabledLabels() -> [String: Bool] {
        parseDisabledLabels(run("/bin/launchctl", ["print-disabled", "gui/\(getuid())"]).output)
    }

    static func parseDisabledLabels(_ text: String) -> [String: Bool] {
        var result: [String: Bool] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.components(separatedBy: "=>")
            guard parts.count == 2 else { continue }
            let label = parts[0].trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            result[label] = value == "disabled" || value == "true"
        }
        return result
    }

    /// 通过 System Events 读取登录项，macOS 可能会请用户授权。
    @Sendable static func readLoginItems() -> [LoginItem]? {
        let script = """
            set out to ""
            tell application "System Events"
                repeat with i in login items
                    set out to out & (name of i) & tab & (path of i) & linefeed
                end repeat
            end tell
            return out
            """
        let result = run("/usr/bin/osascript", ["-e", script])
        guard result.status == 0 else { return nil }
        return result.output.split(separator: "\n").compactMap { line in
            let parts = line.components(separatedBy: "\t")
            return parts.count == 2 ? LoginItem(name: parts[0], path: parts[1]) : nil
        }
    }

    /// 只用于调用系统自带的命令，从不运行被扫描的工具。
    static func run(_ path: String, _ arguments: [String], environment: [String: String] = [:]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        // 只有包管理器会传环境变量，它们的错误信息要给用户看。
        process.standardError = environment.isEmpty ? FileHandle.nullDevice : pipe
        if !environment.isEmpty { process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new } }
        do { try process.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    @Sendable static func listProcesses() -> [RunningProcess] {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        var pids = [Int32](repeating: 0, count: capacity)
        let count = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<Int32>.size)))
        guard count > 0 else { return [] }
        return pids.prefix(min(count, capacity)).compactMap { pid in
            var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            guard pid > 0, proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
            var usage = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            // phys_footprint 与“活动监视器”的内存列一致，不会重复计算共享内存。
            return RunningProcess(pid: pid, path: String(cString: buffer),
                                  memoryBytes: status == 0 ? Int64(usage.ri_phys_footprint) : 0)
        }
    }
}

enum DiskUsage {
    /// 实际占用的磁盘空间。不跟随符号链接，硬链接只算一次。
    static func measure(_ path: String, excluding: [String] = []) -> (bytes: Int64, complete: Bool) {
        guard let cPath = strdup(path) else { return (0, false) }
        defer { free(cPath) }
        var roots: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        guard let stream = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return (0, false) }
        defer { fts_close(stream) }

        let excluded = Set(excluding)
        var total: Int64 = 0
        var complete = true
        var linked = Set<UInt64>()
        while let entry = fts_read(stream) {
            switch Int32(entry.pointee.fts_info) {
            case FTS_DP:
                continue
            case FTS_DNR, FTS_ERR, FTS_NS:
                complete = false
                continue
            default:
                break
            }
            if !excluded.isEmpty, excluded.contains(String(cString: entry.pointee.fts_path)) {
                fts_set(stream, entry, FTS_SKIP)
                continue
            }
            guard let info = entry.pointee.fts_statp?.pointee else { continue }
            if info.st_nlink > 1, (info.st_mode & S_IFMT) == S_IFREG, !linked.insert(info.st_ino).inserted { continue }
            total += Int64(info.st_blocks) * 512
        }
        return (total, complete)
    }
}
