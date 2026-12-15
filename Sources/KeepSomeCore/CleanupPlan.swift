// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// 用来确认执行时的文件还是预览时的那一个。
public struct FileIdentity: Equatable, Sendable {
    var device: Int32
    var inode: UInt64
    var type: UInt16

    init?(_ path: String) {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        device = info.st_dev
        inode = info.st_ino
        type = info.st_mode & S_IFMT
    }
    var isLink: Bool { type == S_IFLNK }
}

public enum CleanupMode: String, Codable, Sendable { case uninstall, leftover, oldVersions }

public struct CleanupItem: Identifiable, Sendable {
    public enum Action: Equatable, Sendable {
        case trash(path: String)
        /// 停止后台服务，再把它的配置文件移到废纸篓。
        case agent(label: String, path: String)
        case loginItem(path: String)
        case homebrew(name: String, isCask: Bool, prefix: String)
        case npm(name: String, prefix: String)
    }
    public enum Group: Int, CaseIterable, Sendable {
        case autostart, program, oldVersion, cache, personal
        public var title: String {
            switch self {
            case .autostart: return L("自启与后台服务", "Autostart & Background")
            case .program: return L("程序", "Program")
            case .oldVersion: return L("旧版本", "Old Versions")
            case .cache: return L("缓存和运行组件", "Caches & Components")
            case .personal: return L("个人数据和设置", "Personal Data & Settings")
            }
        }
    }

    public let id: String
    public let action: Action
    public let group: Group
    public let title: String
    public let location: String
    public let bytes: Int64
    /// 非空表示不允许处理，内容是给用户看的原因。
    public let blockedReason: String?
    public let warning: String?
    let identity: FileIdentity?
    /// 程序本体，而不是指向它的链接。它卸载失败时，其余内容都要保留。
    let isMainProgram: Bool

    var trashPath: String? {
        if case .trash(let path) = action { return path }
        return nil
    }
    public var isReversible: Bool {
        switch action {
        case .homebrew, .npm: return false
        default: return true
        }
    }
}

public struct CleanupPlan: Identifiable, Sendable {
    public let id = UUID()
    public let toolId: String
    public let toolName: String
    public let mode: CleanupMode
    public let items: [CleanupItem]
    public let notice: String?
    public let appPaths: [String]
    /// 这些位置有进程在运行时，不允许卸载。
    let watchedPaths: [String]
    let agentPrograms: [String]

    public var available: [CleanupItem] { items.filter { $0.blockedReason == nil } }
    public var blocked: [CleanupItem] { items.filter { $0.blockedReason != nil } }
    /// 程序本体要用户自己移除。
    public var needsManualRemoval: Bool { blocked.contains(where: \.isMainProgram) }

    /// 只默认勾选能重新得到的内容。程序还移不走时什么都不勾，免得把留下的程序弄坏。
    public var defaultSelection: Set<CleanupItem.ID> {
        needsManualRemoval ? [] : Set(available.filter { $0.group != .personal }.map(\.id))
    }

    /// 选中内容的总大小，互相包含的只算外层。
    public func bytes(of selected: Set<CleanupItem.ID>) -> Int64 {
        let chosen = available.filter { selected.contains($0.id) }
        let paths = chosen.compactMap(\.trashPath)
        return chosen.filter { item in
            guard let path = item.trashPath else { return true }
            return !paths.contains { path.hasPrefix($0 + "/") }
        }.reduce(0) { $0 + $1.bytes }
    }
}

/// 判断一个路径能不能移到废纸篓。宁可多拦，不可误删。
struct PathGuard {
    let home: String
    let rules: RuleLibrary

    static let tooBroad: Set<String> = [
        "~", "~/Library", "~/Library/Application Support", "~/Library/Caches", "~/Library/Logs", "~/Library/Preferences",
        "~/Library/LaunchAgents", "~/Library/HTTPStorages", "~/Library/WebKit", "~/Library/Saved Application State",
        "~/Library/Containers", "~/Library/Group Containers", "~/Library/Input Methods",
        "~/.config", "~/.cache", "~/.local", "~/.local/bin", "~/.local/share", "~/.ssh", "~/.npm",
        "~/Applications", "~/Documents", "~/Desktop", "~/Downloads", "~/Pictures", "~/Movies", "~/Music", "~/.Trash",
    ]

    func reasonToBlock(_ path: String, owner: String, allowsLink: Bool) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        guard path.hasPrefix("/"), !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return L("路径不规范", "The path is unusual") }
        guard let identity = FileIdentity(path) else { return L("已经不存在", "It no longer exists") }
        if identity.isLink, !allowsLink { return L("这是一个链接，实际内容在别处，请手动处理", "This is a link and the content is elsewhere. Please handle it yourself") }
        if !isAllowedPlace(path) { return L("不在允许处理的位置", "It is outside the places KeepSome may change") }
        guard let parent = Self.realPath((path as NSString).deletingLastPathComponent) else { return L("无法确认实际位置", "Its real location could not be confirmed") }
        // 上级目录可能是链接，确认实际位置仍然在允许的范围里。
        let realHome = Self.realPath(home) ?? home
        guard parent == realHome || parent.hasPrefix(realHome + "/") || parent == "/Applications" || parent.hasPrefix("/Applications/")
            || parent == "/usr/local/bin" || parent == "/opt/homebrew/bin" || parent.hasPrefix("/Library/")
        else { return L("实际位置在个人目录之外，请手动处理", "Its real location is outside your home folder. Please handle it yourself") }
        if let other = otherOwner(of: path, owner: owner) { return L("里面有 \(other) 的数据", "It contains data from \(other)") }
        if !Self.isWritable((path as NSString).deletingLastPathComponent) || (!identity.isLink && !Self.isWritable(path)) {
            return path.hasSuffix(".app") ? L("需要管理员权限，请在访达里把它拖到废纸篓", "It needs administrator rights. Drag it to the Trash in Finder") : L("需要管理员权限，请手动处理", "It needs administrator rights. Please handle it yourself")
        }
        return nil
    }

    private func isAllowedPlace(_ path: String) -> Bool {
        if path.hasPrefix(home + "/") {
            let relative = path.dropFirst(home.count + 1).split(separator: "/")
            let tilde = "~/" + relative.joined(separator: "/")
            if Self.tooBroad.contains(where: { $0 == tilde || $0.hasPrefix(tilde + "/") }) { return false }
            guard let first = relative.first else { return false }
            if first.hasPrefix(".") { return true }
            if first == "Library" { return relative.count >= 3 }
            return first == "Applications" && path.hasSuffix(".app")
        }
        let parts = path.split(separator: "/")
        if parts.first == "Applications" { return path.hasSuffix(".app") && (2...3).contains(parts.count) }
        if path.hasPrefix("/Library/Input Methods/") { return path.hasSuffix(".app") && parts.count == 3 }
        // 命令目录里只处理链接，不碰实体文件。
        return (path.hasPrefix("/usr/local/bin/") || path.hasPrefix("/opt/homebrew/bin/")) && FileIdentity(path)?.isLink == true
    }

    /// 目录里如果还有其他工具声明的、真实存在的数据，就不能整个移走。
    private func otherOwner(of path: String, owner: String) -> String? {
        rules.tools.first { tool in
            tool.id != owner && tool.dataPaths.contains { data in
                let other = expand(data.path)
                return other.hasPrefix(path + "/") && FileIdentity(other) != nil
            }
        }?.name
    }

    func expand(_ path: String) -> String { path.hasPrefix("~/") ? home + path.dropFirst(1) : path }

    /// 只看归属和权限位。`access()` 对受“App 管理”保护的应用也会返回失败，
    /// 但那不需要管理员权限，用户允许“去留”管理应用即可。
    static func isWritable(_ path: String) -> Bool {
        var info = stat()
        guard stat(path, &info) == 0 else { return false }
        if info.st_uid == getuid() { return info.st_mode & S_IWUSR != 0 }
        var groups = [gid_t](repeating: 0, count: Int(NGROUPS_MAX))
        let count = max(0, Int(getgroups(Int32(groups.count), &groups)))
        if info.st_gid == getegid() || groups.prefix(count).contains(info.st_gid) { return info.st_mode & S_IWGRP != 0 }
        return info.st_mode & S_IWOTH != 0
    }

    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

public struct CleanupPlanner: Sendable {
    private let rules: RuleLibrary
    private let home: String

    public init(rules: RuleLibrary, home: String) {
        self.rules = rules
        self.home = home
    }

    public func plan(for tool: ToolReport, mode: CleanupMode) -> CleanupPlan? {
        guard let rule = rules.tools.first(where: { $0.id == tool.id }), rule.kind == .tool else { return nil }
        let pathGuard = PathGuard(home: home, rules: rules)
        func expand(_ path: String) -> String { pathGuard.expand(path) }
        func display(_ path: String) -> String { path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path }
        let names = Dictionary(rules.tools.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let knownSizes = Dictionary(tool.paths.map { (expand($0.path), $0.bytes) }, uniquingKeysWith: { a, _ in a })
        var items: [CleanupItem] = []

        func add(_ action: CleanupItem.Action, _ group: CleanupItem.Group, _ title: String, path: String, bytes: Int64? = nil,
                 allowsLink: Bool = false, blocked: String? = nil, warning: String? = nil, checksPath: Bool = true, main: Bool = false) {
            let id = "\(action)"
            guard !items.contains(where: { $0.id == id }) else { return }
            let reason = blocked ?? (checksPath ? pathGuard.reasonToBlock(path, owner: tool.id, allowsLink: allowsLink) : nil)
            items.append(CleanupItem(
                id: id, action: action, group: group, title: title, location: display(path),
                bytes: bytes ?? knownSizes[path] ?? DiskUsage.measure(path).bytes,
                blockedReason: reason, warning: warning, identity: FileIdentity(path), isMainProgram: main))
        }

        func addOldVersions() {
            for old in tool.oldVersions {
                let path = expand(old.path)
                add(.trash(path: path), .oldVersion, (path as NSString).lastPathComponent, path: path, bytes: old.bytes)
            }
        }

        if mode == .oldVersions {
            addOldVersions()
        } else {
            for item in tool.autostart { addAutostart(item) }
            for install in tool.installs { addProgram(install) }
            for link in tool.brokenLinks { add(.trash(path: expand(link)), .program, L("失效的命令链接", "Broken Command Link"), path: expand(link), bytes: 0, allowsLink: true) }
            for data in tool.paths where DataKind(rawValue: data.kind) != nil { addData(data) }
            for id in rule.bundleIds { addStandardFiles(id) }
            addOldVersions()
        }

        func addAutostart(_ item: AutostartItem) {
            guard let path = item.path.map(expand) else { return }
            switch item.kind {
            case .loginItem:
                if item.disabled != true { add(.loginItem(path: path), .autostart, L("登录项：\(item.label)", "Login Item: \(item.label)"), path: path, bytes: 0, checksPath: false) }
            case .launchAgent where (path as NSString).deletingLastPathComponent == "\(home)/Library/LaunchAgents":
                add(.agent(label: item.label, path: path), .autostart, item.label, path: path,
                    blocked: AutostartManager.isSafeLabel(item.label) ? nil : L("服务名称不规范，请手动处理", "The service name is unusual. Please handle it yourself"))
            case .launchAgent, .launchDaemon:
                add(.agent(label: item.label, path: path), .autostart, item.label, path: path, blocked: L("需要管理员权限，请手动处理", "It needs administrator rights. Please handle it yourself"))
            }
        }

        func addProgram(_ install: InstallRecord) {
            let path = expand(install.path)
            let target = install.resolvedPath.map(expand) ?? path
            let title = install.kind == .app ? L("应用", "App") : L("命令行工具", "Command-Line Tool")
            let size = install.kind == .app ? knownSizes[path] : install.packageRoot.flatMap { knownSizes[expand($0)] }
            switch install.source {
            case .homebrewCask, .homebrewFormula:
                guard let name = install.packageName, let prefix = install.packagePrefix else {
                    return add(.trash(path: path), .program, title, path: path, bytes: size, blocked: L("请用 Homebrew 卸载", "Uninstall it with Homebrew"), main: true)
                }
                add(.homebrew(name: name, isCask: install.source == .homebrewCask, prefix: prefix), .program, title, path: path,
                    bytes: size, warning: L("由 Homebrew 卸载，不进废纸篓，不能放回", "Uninstalled by Homebrew. It skips the Trash and can't be put back"), checksPath: false, main: true)
            case .npm:
                guard let name = install.packageName, let prefix = install.packagePrefix else {
                    return add(.trash(path: path), .program, title, path: path, bytes: size, allowsLink: true, blocked: L("请用安装它的包管理器卸载", "Uninstall it with the package manager that installed it"), main: true)
                }
                add(.npm(name: name, prefix: prefix), .program, title, path: path, bytes: size,
                    warning: L("由 npm 卸载，不进废纸篓，不能放回", "Uninstalled by npm. It skips the Trash and can't be put back"), checksPath: false, main: true)
            case .insideApp:
                if FileIdentity(path)?.isLink == true {
                    add(.trash(path: path), .program, L("应用自带的命令链接", "Command Link Added by the App"), path: path, bytes: 0, allowsLink: true)
                }
            case .direct:
                // 这些工具把程序拆放在好几处，只移走其中一个文件并不算卸载。
                let managers = ["/uv/tools/": "uv", "/pipx/": "pipx", "/.bun/": "bun", "/.volta/": "Volta", "/pnpm/": "pnpm"]
                let manager = managers.first { target.contains($0.key) }?.value
                let isLink = install.kind == .cli && FileIdentity(path)?.isLink == true
                if isLink, manager == nil { add(.trash(path: path), .program, L("命令链接", "Command Link"), path: path, bytes: 0, allowsLink: true) }
                add(.trash(path: isLink ? target : path), .program, title, path: isLink ? target : path,
                    blocked: manager.map { L("请用安装它的 \($0) 卸载", "Uninstall it with \($0), which installed it") }, main: true)
            }
        }

        func addData(_ data: SizedPath) {
            let path = expand(data.path)
            let kind = DataKind(rawValue: data.kind)!
            let sharers = data.sharedWith.map { names[$0] ?? $0 }.listed()
            let disposable = kind == .cache || kind == .runtime
            let title: String
            switch kind {
            case .cache: title = L("缓存", "Cache")
            case .runtime: title = L("运行组件", "Components")
            case .models: title = L("模型", "Models")
            case .config: title = L("设置", "Settings")
            case .data: title = L("数据", "Data")
            }
            let worktrees = (try? FileManager.default.contentsOfDirectory(atPath: "\(path)/worktrees"))?.contains { !$0.hasPrefix(".") } == true
            add(.trash(path: path), disposable ? .cache : .personal, title, path: path, bytes: data.bytes,
                blocked: sharers.isEmpty ? nil : L("\(sharers) 还在使用", "Still used by \(sharers)"),
                warning: worktrees ? L("里面有项目的工作副本，可能包含没提交的代码", "It holds working copies of projects and may include uncommitted code") : kind == .data ? L("可能包含聊天记录、登录状态等个人内容", "It may include chats, sign-ins and other personal content") : nil)
        }

        /// macOS 按应用标识存放的标准文件，名称完全一致才算。
        func addStandardFiles(_ bundleId: String) {
            let library = "\(home)/Library"
            let files: [(String, CleanupItem.Group, String)] = [
                ("Caches/\(bundleId)", .cache, L("缓存", "Cache")),
                ("Saved Application State/\(bundleId).savedState", .cache, L("窗口状态", "Window State")),
                ("Preferences/\(bundleId).plist", .personal, L("偏好设置", "Preferences")),
                ("HTTPStorages/\(bundleId)", .personal, L("网络数据", "Network Data")),
                ("HTTPStorages/\(bundleId).binarycookies", .personal, L("网络数据", "Network Data")),
                ("WebKit/\(bundleId)", .personal, L("网页数据", "Web Data")),
            ]
            for (relative, group, title) in files where FileIdentity("\(library)/\(relative)") != nil {
                add(.trash(path: "\(library)/\(relative)"), group, title, path: "\(library)/\(relative)")
            }
        }

        // 同一组里外层目录能处理时，里面的条目不用重复列。不同组要分开，
        // 否则放在个人数据目录里的程序会跟着外层一起变成“默认不勾选”。
        let roots = items.filter { $0.blockedReason == nil && $0.trashPath != nil }
        items.removeAll { item in
            guard let path = item.trashPath else { return false }
            return roots.contains { $0.group == item.group && path.hasPrefix($0.trashPath! + "/") }
        }

        let apps = tool.installs.filter { $0.kind == .app }.map { expand($0.path) }
        let exclusive = tool.paths.filter { $0.sharedWith.isEmpty }.map { expand($0.path) }
        return CleanupPlan(
            toolId: tool.id, toolName: tool.name, mode: mode,
            items: items.sorted { ($0.group.rawValue, -$0.bytes, $0.location) < ($1.group.rawValue, -$1.bytes, $1.location) },
            notice: mode == .uninstall ? tool.retirement?.note : nil, appPaths: apps,
            watchedPaths: mode == .oldVersions ? [] : Array(Set(apps + exclusive + tool.installs.compactMap { $0.resolvedPath.map(expand) })),
            agentPrograms: tool.autostart.compactMap { $0.program.map(expand) })
    }
}
