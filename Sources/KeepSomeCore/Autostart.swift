// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct LoginItem: Equatable, Sendable {
    public var name: String
    public var path: String
    public init(name: String, path: String) {
        self.name = name
        self.path = path
    }
}

/// 停用前保存的信息。登录项停用后会从系统列表里消失，恢复全靠它。
public struct AutostartRecord: Codable, Sendable {
    public var toolId: String
    public var item: AutostartItem
    public var wasLoaded: Bool
    public var disabledAt: Date
}

public enum AutostartError: LocalizedError, Equatable {
    case notManageable
    case loginItemsUnreadable
    case registeredByApp
    case programMissing
    case recordsUnreadable
    case notApplied

    public var errorDescription: String? {
        switch self {
        case .notManageable: return L("这一项需要管理员权限，请在系统设置里处理。", "This item needs administrator rights. Change it in System Settings.")
        case .loginItemsUnreadable: return L("没能读取登录项。请在“系统设置 › 隐私与安全性 › 自动化”里允许访问 System Events。", "Could not read login items. Allow access to System Events in System Settings › Privacy & Security › Automation.")
        case .registeredByApp: return L("这个登录项由应用自己注册，macOS 不允许其他应用停用。请在系统设置的“登录项与扩展”里关闭。", "The app registered this login item itself, and macOS does not let other apps turn it off. Turn it off in System Settings › Login Items & Extensions.")
        case .programMissing: return L("要启动的程序已经不在原来的位置，无法恢复。", "The program it starts is no longer where it was, so it can't be turned back on.")
        case .recordsUnreadable: return L("停用记录文件已损坏。为了不丢失恢复信息，没有执行任何改动。", "The autostart record file is damaged. Nothing was changed, so no restore information is lost.")
        case .notApplied: return L("系统没有接受这次改动，自启状态保持不变。", "macOS did not accept the change. Autostart stays as it was.")
        }
    }

    public var needsSystemSettings: Bool { self == .registeredByApp || self == .notManageable }
}

/// 会改动系统的操作都集中在这里，测试时可以整体替换。
public struct AutostartSystem: Sendable {
    /// 运行 launchctl，返回退出码。
    public var launchctl: @Sendable ([String]) -> Int32
    public var disabledLabels: @Sendable () -> [String: Bool]
    public var loginItems: @Sendable () -> [LoginItem]?
    public var removeLoginItem: @Sendable (String) -> Void
    public var addLoginItem: @Sendable (String) -> Void
    public var fileExists: @Sendable (String) -> Bool
    public var pause: @Sendable () -> Void

    public static let live = AutostartSystem(
        launchctl: { SystemProbe.run("/bin/launchctl", $0).status },
        disabledLabels: SystemProbe.readDisabledLabels,
        loginItems: SystemProbe.readLoginItems,
        // 路径作为参数传入，不拼进脚本，避免特殊字符被当成代码。
        removeLoginItem: { path in
            _ = SystemProbe.run("/usr/bin/osascript", ["-e", """
                on run argv
                    tell application "System Events" to delete (every login item whose path is (item 1 of argv))
                end run
                """, path])
        },
        addLoginItem: { path in
            _ = SystemProbe.run("/usr/bin/osascript", ["-e", """
                on run argv
                    tell application "System Events" to make login item at end with properties {path:(item 1 of argv), hidden:false}
                end run
                """, path])
        },
        fileExists: { FileManager.default.fileExists(atPath: $0) },
        pause: { Thread.sleep(forTimeInterval: 0.2) })
}

/// 停用和恢复自启。每一步都先留记录，做完再向系统核对，不以命令返回成功为准。
public struct AutostartManager: Sendable {
    private let system: AutostartSystem
    private let recordsURL: URL
    private let home: String
    private let agentDirectories: [String]
    private let domain = "gui/\(getuid())"

    public init(system: AutostartSystem, recordsURL: URL, home: String, agentDirectories: [String]) {
        self.system = system
        self.recordsURL = recordsURL
        self.home = home
        self.agentDirectories = agentDirectories
    }

    public static func live() -> AutostartManager {
        let home = NSHomeDirectory()
        return AutostartManager(
            system: .live,
            recordsURL: URL(fileURLWithPath: "\(home)/Library/Application Support/KeepSome/autostart.json"),
            home: home, agentDirectories: ["\(home)/Library/LaunchAgents", "/Library/LaunchAgents"])
    }

    public func records() throws -> [AutostartRecord] {
        guard FileManager.default.fileExists(atPath: recordsURL.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode([AutostartRecord].self, from: Data(contentsOf: recordsURL))
        } catch { throw AutostartError.recordsUnreadable }
    }

    /// 标签会拼进 launchctl 的目标里。空标签等于指向整个登录会话，绝不能放行。
    static func isSafeLabel(_ label: String) -> Bool {
        label.range(of: #"\A[A-Za-z0-9][A-Za-z0-9 ._+-]*\z"#, options: .regularExpression) != nil
    }

    public func canManage(_ item: AutostartItem) -> Bool {
        switch item.kind {
        case .launchDaemon: return false
        case .loginItem: return item.path != nil
        case .launchAgent:
            guard let path = expanded(item.path) else { return false }
            return Self.isSafeLabel(item.label) && agentDirectories.contains((path as NSString).deletingLastPathComponent)
        }
    }

    public func disable(_ item: AutostartItem, toolId: String, now: Date = Date()) throws {
        guard canManage(item), let path = expanded(item.path) else { throw AutostartError.notManageable }
        var saved = try records()
        saved.removeAll { same($0.item, item) }

        switch item.kind {
        case .launchDaemon: throw AutostartError.notManageable
        case .launchAgent:
            let target = "\(domain)/\(item.label)"
            let loaded = isLoaded(target)
            try save(saved + [.init(toolId: toolId, item: item, wasLoaded: loaded, disabledAt: now)])
            _ = system.launchctl(["disable", target])
            guard system.disabledLabels()[item.label] == true else {
                try save(saved)
                throw AutostartError.notApplied
            }
            if loaded {
                _ = system.launchctl(["bootout", target])
                // 停不下来也不算失败：下次登录已经不会启动。
                _ = wait { !isLoaded(target) }
            }
        case .loginItem:
            guard let current = system.loginItems() else { throw AutostartError.loginItemsUnreadable }
            guard current.contains(where: { $0.path == path }) else { throw AutostartError.notApplied }
            try save(saved + [.init(toolId: toolId, item: item, wasLoaded: false, disabledAt: now)])
            system.removeLoginItem(path)
            // 应用自己注册的登录项，系统会不报错地忽略删除，必须重新读一遍。
            guard wait({ system.loginItems()?.contains { $0.path == path } == false }) else {
                try save(saved)
                throw AutostartError.registeredByApp
            }
        }
    }

    public func restore(_ item: AutostartItem) throws {
        guard canManage(item), let path = expanded(item.path) else { throw AutostartError.notManageable }
        guard system.fileExists(path) else { throw AutostartError.programMissing }
        let saved = try records()
        let record = saved.first { same($0.item, item) }

        switch item.kind {
        case .launchDaemon: throw AutostartError.notManageable
        case .launchAgent:
            let target = "\(domain)/\(item.label)"
            _ = system.launchctl(["enable", target])
            guard system.disabledLabels()[item.label] != true else { throw AutostartError.notApplied }
            if record?.wasLoaded ?? true, !isLoaded(target) {
                _ = system.launchctl(["bootstrap", domain, path])
                _ = wait { isLoaded(target) }
            }
        case .loginItem:
            guard let current = system.loginItems() else { throw AutostartError.loginItemsUnreadable }
            if !current.contains(where: { $0.path == path }) {
                system.addLoginItem(path)
                guard wait({ system.loginItems()?.contains { $0.path == path } == true }) else { throw AutostartError.notApplied }
            }
        }
        try save(saved.filter { !same($0.item, item) })
    }

    // MARK: - 内部

    private func isLoaded(_ target: String) -> Bool { system.launchctl(["print", target]) == 0 }

    private func wait(_ condition: () -> Bool) -> Bool {
        for _ in 0..<10 {
            if condition() { return true }
            system.pause()
        }
        return condition()
    }

    private func same(_ a: AutostartItem, _ b: AutostartItem) -> Bool { a.kind == b.kind && a.path == b.path }

    private func expanded(_ path: String?) -> String? {
        path.map { $0.hasPrefix("~/") ? home + $0.dropFirst(1) : $0 }
    }

    private func save(_ records: [AutostartRecord]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: recordsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(records).write(to: recordsURL, options: .atomic)
    }
}
