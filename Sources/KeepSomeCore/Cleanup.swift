// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum CleanupError: LocalizedError, Equatable {
    case stillRunning
    case historyUnreadable

    public var errorDescription: String? {
        switch self {
        case .stillRunning: return "它还在运行。请先退出，再继续。"
        case .historyUnreadable: return "清理记录文件已损坏。为了保证能放回原处，没有执行任何清理。"
        }
    }
}

public struct CleanupResult: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let location: String
    public let bytes: Int64
    /// nil 表示成功。
    public let failure: String?
}

public struct CleanupRecord: Codable, Identifiable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var original: String
        public var trashed: String
        public var bytes: Int64
        /// 废纸篓清空后可能出现同名文件，放回前用它确认还是原来那个。
        public var inode: UInt64
    }
    public var id: UUID
    public var date: Date
    public var toolName: String
    public var entries: [Entry]
    /// 由包管理器卸载、不能放回的内容。
    public var permanent: [String]
    /// 移除的登录项，放回时重新添加。
    public var loginItems: [String]

    public var bytes: Int64 { entries.reduce(0) { $0 + $1.bytes } }
    public var canPutBack: Bool { !entries.isEmpty || !loginItems.isEmpty }
    var isEmpty: Bool { !canPutBack && permanent.isEmpty }
}

/// 会删除或移动文件的操作都集中在这里，测试时可以整体替换。
public struct CleanupSystem: Sendable {
    /// 移到废纸篓，返回废纸篓里的位置。
    public var trash: @Sendable (String) throws -> String
    public var move: @Sendable (_ from: String, _ to: String) throws -> Void
    public var run: @Sendable (_ executable: String, _ arguments: [String], _ environment: [String: String]) -> (status: Int32, output: String)
    public var processes: @Sendable () -> [RunningProcess]
    public var autostart: AutostartSystem

    public static let live = CleanupSystem(
        trash: { path in
            var result: NSURL?
            try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &result)
            guard let trashed = result?.path else { throw CocoaError(.fileWriteUnknown) }
            return trashed
        },
        move: { try FileManager.default.moveItem(atPath: $0, toPath: $1) },
        run: { SystemProbe.run($0, $1, environment: $2) },
        processes: { SystemProbe.listProcesses() },
        autostart: .live)
}

public struct CleanupExecutor: Sendable {
    private let system: CleanupSystem
    private let rules: RuleLibrary
    private let home: String
    private let historyURL: URL

    public init(system: CleanupSystem, rules: RuleLibrary, home: String, historyURL: URL) {
        self.system = system
        self.rules = rules
        self.home = home
        self.historyURL = historyURL
    }

    public static func live(rules: RuleLibrary) -> CleanupExecutor {
        let home = NSHomeDirectory()
        return CleanupExecutor(system: .live, rules: rules, home: home,
                               historyURL: URL(fileURLWithPath: "\(home)/Library/Application Support/KeepSome/cleanup-history.json"))
    }

    // MARK: - 执行

    /// 后台服务会在清理时由我们停止，所以不算“还在运行”。
    public func isRunning(_ plan: CleanupPlan) -> Bool {
        system.processes().contains { process in
            !plan.agentPrograms.contains(process.path)
                && plan.watchedPaths.contains { process.path == $0 || process.path.hasPrefix($0 + "/") }
        }
    }

    public func run(_ plan: CleanupPlan, selected: Set<CleanupItem.ID>) throws -> [CleanupResult] {
        var past = try history()
        let chosen = plan.available.filter { selected.contains($0.id) }
        guard !chosen.isEmpty else { return [] }
        if isRunning(plan) { throw CleanupError.stillRunning }

        var record = CleanupRecord(id: UUID(), date: Date(), toolName: plan.toolName, entries: [], permanent: [], loginItems: [])
        // 先写一次，确认记录能保存，再开始动文件。
        try save(past)
        var results: [CleanupResult] = []
        var programFailed = false

        // 先停自启，再移程序本体，最后才是其余内容。
        func stage(_ item: CleanupItem) -> Int { item.group == .autostart ? 0 : item.isMainProgram ? 1 : 2 }
        let ordered = chosen.enumerated().sorted { (stage($0.element), $0.offset) < (stage($1.element), $1.offset) }.map(\.element)
        for item in ordered {
            var failure: String?
            if programFailed, stage(item) == 2 {
                failure = "程序没有卸载成功，所以保留"
            } else {
                do { try perform(item, plan: plan, record: &record) } catch { failure = Self.explain(error, item: item) }
                if failure != nil, item.isMainProgram, !programFailed {
                    programFailed = true
                    // 程序还在，就把刚停掉的自启恢复原样。
                    let undone = undoAutostart(&record)
                    results = results.map { result in
                        guard undone.contains(result.id) else { return result }
                        return CleanupResult(id: result.id, title: result.title, location: result.location, bytes: result.bytes,
                                             failure: "程序没有卸载成功，已恢复原样")
                    }
                }
                if !record.isEmpty { try? save([record] + past) }
            }
            results.append(CleanupResult(id: item.id, title: item.title, location: item.location, bytes: item.bytes, failure: failure))
        }
        if !record.isEmpty { past.insert(record, at: 0) }
        try save(past)
        return results
    }

    /// 返回已经恢复的项目 id。
    private func undoAutostart(_ record: inout CleanupRecord) -> Set<CleanupItem.ID> {
        var undone: Set<CleanupItem.ID> = []
        record.entries.removeAll { entry in
            guard isAgentFile(entry.original), (try? restore(entry)) != nil else { return false }
            let label = NSDictionary(contentsOfFile: entry.original)?["Label"] as? String
                ?? ((entry.original as NSString).lastPathComponent as NSString).deletingPathExtension
            undone.insert("\(CleanupItem.Action.agent(label: label, path: entry.original))")
            return true
        }
        record.loginItems.removeAll { path in
            system.autostart.addLoginItem(path)
            undone.insert("\(CleanupItem.Action.loginItem(path: path))")
            return true
        }
        return undone
    }

    private struct Refused: Error { let reason: String }

    private func perform(_ item: CleanupItem, plan: CleanupPlan, record: inout CleanupRecord) throws {
        switch item.action {
        case .trash(let path):
            try trash(path, item: item, owner: plan.toolId, record: &record)
        case .agent(let label, let path):
            guard AutostartManager.isSafeLabel(label) else { throw Refused(reason: "服务名称不规范，请手动处理") }
            let target = "gui/\(getuid())/\(label)"
            let wasLoaded = isLoaded(target)
            if wasLoaded {
                _ = system.autostart.launchctl(["bootout", target])
                guard wait({ !isLoaded(target) }) else { throw Refused(reason: "后台服务没能停止") }
            }
            do {
                try trash(path, item: item, owner: plan.toolId, record: &record)
            } catch {
                if wasLoaded { reload(path) }
                throw error
            }
        case .loginItem(let path):
            system.autostart.removeLoginItem(path)
            guard wait({ system.autostart.loginItems()?.contains { $0.path == path } == false }) else {
                throw Refused(reason: "macOS 不允许其他应用移除它。如果卸载后还在，请到系统设置的“登录项与扩展”里关闭")
            }
            record.loginItems.append(path)
        case .homebrew(let name, let isCask, let prefix):
            // 不自动更新，也不顺带清理其他软件的依赖。
            let result = system.run("\(prefix)/bin/brew", ["uninstall", isCask ? "--cask" : "--formula", name], [
                "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_AUTOREMOVE": "1", "HOMEBREW_NO_ENV_HINTS": "1",
                "PATH": "\(prefix)/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            ])
            let folder = "\(prefix)/\(isCask ? "Caskroom" : "Cellar")/\(name)"
            guard result.status == 0, FileIdentity(folder) == nil else { throw Refused(reason: Self.commandFailure("Homebrew", result.output)) }
            record.permanent.append("\(item.title)（Homebrew：\(name)）")
        case .npm(let name, let prefix):
            // npm 不一定装在同一个前缀下，按 PATH 查找。
            let result = system.run("/usr/bin/env", ["npm", "uninstall", "--global", "--prefix", prefix, name], [
                "PATH": "\(prefix)/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
            ])
            guard result.status == 0, FileIdentity("\(prefix)/lib/node_modules/\(name)") == nil else {
                throw Refused(reason: Self.commandFailure("npm", result.output))
            }
            record.permanent.append("\(item.title)（npm：\(name)）")
        }
    }

    private func trash(_ path: String, item: CleanupItem, owner: String, record: inout CleanupRecord) throws {
        // 预览之后情况可能变化，动手前重新检查一遍。
        guard let now = FileIdentity(path) else { throw Refused(reason: "已经不存在") }
        guard now == item.identity else { throw Refused(reason: "预览之后发生了变化，请重新扫描") }
        if let reason = PathGuard(home: home, rules: rules).reasonToBlock(path, owner: owner, allowsLink: now.isLink) {
            throw Refused(reason: reason)
        }
        if system.processes().contains(where: { $0.path == path || $0.path.hasPrefix(path + "/") }) { throw Refused(reason: "正在使用") }
        let trashed = try system.trash(path)
        record.entries.append(.init(original: path, trashed: trashed, bytes: item.bytes, inode: now.inode))
    }

    private func isLoaded(_ target: String) -> Bool { system.autostart.launchctl(["print", target]) == 0 }

    private func wait(_ condition: () -> Bool) -> Bool {
        for _ in 0..<15 {
            if condition() { return true }
            system.autostart.pause()
        }
        return condition()
    }

    private static func explain(_ error: Error, item: CleanupItem) -> String {
        if let refused = error as? Refused { return refused.reason }
        if item.location.hasSuffix(".app") {
            return "macOS 没有允许。请在“系统设置 › 隐私与安全性 › App 管理”里允许“去留”，或在访达里手动移除"
        }
        return error.localizedDescription
    }

    private static func commandFailure(_ name: String, _ output: String) -> String {
        let last = output.split(separator: "\n").last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return "\(name) 没有卸载成功" + (last.map { "：\($0)" } ?? "")
    }

    // MARK: - 记录与放回原处

    public func history() throws -> [CleanupRecord] {
        guard FileManager.default.fileExists(atPath: historyURL.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode([CleanupRecord].self, from: Data(contentsOf: historyURL))
        } catch { throw CleanupError.historyUnreadable }
    }

    /// 把一次清理的内容从废纸篓放回原处，返回没能放回的项目和原因。
    public func putBack(_ id: CleanupRecord.ID) throws -> [String] {
        var records = try history()
        guard let index = records.firstIndex(where: { $0.id == id }) else { return [] }
        var remaining: [CleanupRecord.Entry] = []
        var problems: [String] = []
        // 反过来放回：外层目录先于里面的内容，程序先于它的后台服务。
        for entry in records[index].entries.reversed() {
            do { try restore(entry) } catch {
                let name = entry.original.hasPrefix(home + "/") ? "~" + entry.original.dropFirst(home.count) : entry.original
                problems.append("\(name)：" + ((error as? Refused)?.reason ?? "没能移回，请在访达的废纸篓里手动放回"))
                remaining.insert(entry, at: 0)
            }
        }
        records[index].entries = remaining
        records[index].loginItems.removeAll { path in
            guard FileIdentity(path) != nil else { return false }
            system.autostart.addLoginItem(path)
            return true
        }
        if records[index].isEmpty { records.remove(at: index) }
        try save(records)
        return problems
    }

    private func restore(_ entry: CleanupRecord.Entry) throws {
        if FileIdentity(entry.original) != nil { throw Refused(reason: "原来的位置已经有内容，没有覆盖") }
        guard let found = FileIdentity(entry.trashed) else {
            throw Refused(reason: errno == ENOENT ? "已经不在废纸篓里" : "没能读取废纸篓，请在访达的废纸篓里手动放回")
        }
        guard found.inode == entry.inode else { throw Refused(reason: "废纸篓里的同名文件不是原来那个，没有放回") }
        try FileManager.default.createDirectory(
            atPath: (entry.original as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try system.move(entry.trashed, entry.original)
        if isAgentFile(entry.original) { reload(entry.original) }
    }

    private func isAgentFile(_ path: String) -> Bool {
        (path as NSString).deletingLastPathComponent == "\(home)/Library/LaunchAgents" && path.hasSuffix(".plist")
    }

    /// 重新加载后台服务，否则要等下次登录才生效。原本就停用的服务，系统会拒绝加载，保持停用。
    private func reload(_ path: String) { _ = system.autostart.launchctl(["bootstrap", "gui/\(getuid())", path]) }

    private func save(_ records: [CleanupRecord]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: historyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(records).write(to: historyURL, options: .atomic)
    }
}
