// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct Scanner {
    private let rules: RuleLibrary
    private let probe: SystemProbe
    private let idleDays: Int
    private let records: [AutostartRecord]
    private let files = FileManager.default

    public init(rules: RuleLibrary, probe: SystemProbe, idleDays: Int, records: [AutostartRecord] = []) {
        self.rules = rules
        self.probe = probe
        self.idleDays = idleDays
        self.records = records
    }

    // MARK: - 主流程

    public func scan() -> ScanReport {
        let apps = findApps()
        let processes = probe.processes()
        let launchItems = findLaunchItems()
        let loginItems = probe.loginItems()
        let links = findExecutables()

        var found: [String: Presence] = [:]
        for rule in rules.tools {
            found[rule.id] = presence(of: rule, apps: apps, links: links)
        }
        let installedIds = Set(found.filter { !$0.value.installs.isEmpty }.keys)

        var reports: [ToolReport?] = Array(repeating: nil, count: rules.tools.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: rules.tools.count) { index in
            let rule = rules.tools[index]
            let report = buildReport(rule, presence: found[rule.id]!, installedIds: installedIds,
                                     processes: processes, launchItems: launchItems, loginItems: loginItems ?? [])
            lock.lock()
            reports[index] = report
            lock.unlock()
        }

        let known = Set(rules.tools.flatMap { $0.bundleIds.map { $0.lowercased() } })
        return ScanReport(
            generatedAt: probe.now, idleDays: idleDays, loginItemsChecked: loginItems != nil,
            rulesUpdated: rules.updated, tools: reports.compactMap { $0 },
            unlistedApps: apps.filter { !known.contains($0.bundleId.lowercased()) && Self.looksLikeAI($0) }
                .map { UnlistedApp(name: $0.name, bundleId: $0.bundleId, path: display($0.path)) }
                .sorted { $0.name < $1.name })
    }

    // MARK: - 已安装的应用和命令

    struct App {
        var name: String
        var bundleId: String
        var version: String?
        var path: String
    }
    struct Link {
        var name: String
        var path: String
        /// nil 表示链接已失效。
        var target: String?
        /// 链接上写的原始目标，失效时用来判断它原本属于谁。
        var rawTarget: String
    }
    struct Presence {
        var installs: [InstallRecord] = []
        var footprint: [(path: String, kind: String)] = []
        var appPaths: [String] = []
        var executablePaths: [String] = []
        var brokenLinks: [String] = []
    }

    private func findApps() -> [App] {
        var result: [App] = []
        func visit(_ directory: String, depth: Int) {
            for name in (try? files.contentsOfDirectory(atPath: directory)) ?? [] {
                let path = "\(directory)/\(name)"
                if name.hasSuffix(".app") {
                    if let app = readApp(path) { result.append(app) }
                } else if depth < 1, !name.hasPrefix("."), isDirectory(path) {
                    visit(path, depth: depth + 1)
                }
            }
        }
        probe.appDirectories.forEach { visit($0, depth: 0) }
        return result
    }

    private func readApp(_ path: String) -> App? {
        guard let data = files.contents(atPath: "\(path)/Contents/Info.plist"),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let bundleId = info["CFBundleIdentifier"] as? String
        else { return nil }
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return App(name: name, bundleId: bundleId, version: info["CFBundleShortVersionString"] as? String, path: path)
    }

    private func findExecutables() -> [Link] {
        let wanted = Set(rules.tools.flatMap { $0.executables.map(\.name) })
        var result: [Link] = []
        for directory in probe.binDirectories {
            for name in wanted {
                let path = "\(directory)/\(name)"
                let raw = try? files.destinationOfSymbolicLink(atPath: path)
                guard raw != nil || files.fileExists(atPath: path) else { continue }
                result.append(Link(name: name, path: path, target: realPath(path), rawTarget: raw ?? path))
            }
        }
        return result.sorted { $0.path < $1.path }
    }

    private func presence(of rule: ToolRule, apps: [App], links: [Link]) -> Presence {
        var result = Presence()
        let ids = Set(rule.bundleIds.map { $0.lowercased() })
        var matched = apps.filter { ids.contains($0.bundleId.lowercased()) }
        if matched.isEmpty {
            // 应用可能放在别处。先问系统再下“已卸载”的结论。
            // 刚卸载的应用，系统登记的位置会跟到废纸篓里，那不算还装着。
            matched = rule.bundleIds.compactMap(probe.locateApp)
                .filter { !$0.contains("/.Trash/") && !$0.contains("/.Trashes/") }.compactMap(readApp)
        }
        let cask = probe.caskrooms.lazy.flatMap { room in rule.packages.cask.map { (room: room, name: $0) } }
            .first { isDirectory("\($0.room)/\($0.name)") }
        for app in matched {
            result.installs.append(InstallRecord(
                kind: .app, path: display(app.path), resolvedPath: nil, version: app.version,
                source: cask == nil ? .direct : .homebrewCask, lastUsed: probe.lastUsed(app.path),
                packageName: cask?.name, packagePrefix: cask.map { ($0.room as NSString).deletingLastPathComponent }))
            result.footprint.append((app.path, "app"))
            result.appPaths.append(app.path)
        }

        var seenTargets = Set<String>()
        for executable in rule.executables {
            for link in links where link.name == executable.name {
                let probeText = link.target ?? link.rawTarget
                let hints = executable.mustResolveTo
                guard hints.isEmpty || hints.contains(where: { probeText.range(of: $0, options: .caseInsensitive) != nil })
                else { continue }
                guard let target = link.target else {
                    result.brokenLinks.append(display(link.path))
                    continue
                }
                guard seenTargets.insert(target).inserted else { continue }
                let origin = classify(target)
                result.installs.append(InstallRecord(
                    kind: .cli, path: display(link.path), resolvedPath: display(target),
                    version: origin.version, source: origin.source, lastUsed: nil,
                    packageName: origin.package, packagePrefix: origin.prefix,
                    packageRoot: origin.package == nil ? nil : display(origin.root)))
                result.executablePaths.append(target)
                if origin.source != .insideApp { result.footprint.append((origin.root, "cli")) }
            }
        }
        // 命令只是某个应用自带的入口时，应用不在就不算安装。
        return result
    }

    /// 只看路径和 package.json 来判断来源与版本，不运行命令本身。
    private func classify(_ target: String) -> (source: InstallRecord.Source, root: String, version: String?, package: String?, prefix: String?) {
        let parts = target.split(separator: "/").map(String.init)
        func root(_ count: Int) -> String { "/" + parts.prefix(count).joined(separator: "/") }
        for (folder, source) in [("Caskroom", InstallRecord.Source.homebrewCask), ("Cellar", .homebrewFormula)] {
            if let i = parts.firstIndex(of: folder), parts.count > i + 2 { return (source, root(i + 2), parts[i + 2], parts[i + 1], root(i)) }
        }
        if let i = parts.lastIndex(of: "node_modules"), parts.count > i + 1 {
            let length = parts[i + 1].hasPrefix("@") ? 3 : 2
            let package = root(i + length)
            let info = files.contents(atPath: "\(package)/package.json")
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            // 只认 npm 的全局目录；bun 等工具的目录结构不同，不能用 npm 卸载。
            let isGlobal = i > 0 && parts[i - 1] == "lib" && parts.firstIndex(of: "node_modules") == i
            return (.npm, package, info?["version"] as? String, parts[(i + 1)..<(i + length)].joined(separator: "/"), isGlobal ? root(i - 1) : nil)
        }
        if let i = parts.firstIndex(where: { $0.hasSuffix(".app") }) {
            return (.insideApp, root(i + 1), readApp(root(i + 1))?.version, nil, nil)
        }
        if let i = parts.lastIndex(of: "versions"), parts.count > i + 1 { return (.direct, target, parts[i + 1], nil, nil) }
        return (.direct, target, nil, nil, nil)
    }

    // MARK: - 自启项

    struct LaunchItem {
        var item: AutostartItem
        var absoluteProgram: String?
    }

    private func findLaunchItems() -> [LaunchItem] {
        let disabled = probe.disabledLaunchLabels()
        func read(_ directories: [String], _ kind: AutostartItem.Kind) -> [LaunchItem] {
            directories.flatMap { directory -> [LaunchItem] in
                ((try? files.contentsOfDirectory(atPath: directory)) ?? []).sorted().compactMap { name in
                    let path = "\(directory)/\(name)"
                    guard name.hasSuffix(".plist"), let data = files.contents(atPath: path),
                        let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
                    else { return nil }
                    let label = plist["Label"] as? String ?? String(name.dropLast(6))
                    let program = plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first
                    let absolute = program.flatMap { $0.hasPrefix("/") ? $0 : nil }
                    return LaunchItem(
                        item: AutostartItem(
                            kind: kind, label: label, path: display(path), program: program.map(display),
                            programExists: absolute.map { files.fileExists(atPath: $0) },
                            disabled: kind == .launchAgent ? disabled[label] : nil, schedule: Self.schedule(plist)),
                        absoluteProgram: absolute)
                }
            }
        }
        return read(probe.launchAgentDirectories, .launchAgent) + read(probe.launchDaemonDirectories, .launchDaemon)
    }

    private static var opensAtLogin: String { L("登录时打开", "opens at login") }

    static func schedule(_ plist: [String: Any]) -> String? {
        if plist["KeepAlive"] as? Bool == true { return L("一直运行", "always running") }
        if let seconds = plist["StartInterval"] as? Int, seconds > 0 {
            if seconds % 86_400 == 0 { return L("每 \(seconds / 86_400) 天运行一次", "runs \(every(seconds / 86_400, "day"))") }
            if seconds % 3_600 == 0 { return L("每 \(seconds / 3_600) 小时运行一次", "runs \(every(seconds / 3_600, "hour"))") }
            return L("每 \(max(1, seconds / 60)) 分钟运行一次", "runs \(every(max(1, seconds / 60), "minute"))")
        }
        if plist["StartCalendarInterval"] != nil { return L("定时运行", "runs on a schedule") }
        if plist["RunAtLoad"] as? Bool == true { return L("登录时启动", "starts at login") }
        return nil
    }

    // MARK: - 汇总单个工具

    private func buildReport(
        _ rule: ToolRule, presence: Presence, installedIds: Set<String>, processes: [RunningProcess],
        launchItems: [LaunchItem], loginItems: [LoginItem]
    ) -> ToolReport? {
        let dataPaths = rule.dataPaths.map { (rule: $0, path: expand($0.path)) }.filter { files.fileExists(atPath: $0.path) }
        // 共用者都不在时，这个目录就只属于当前工具。
        func activeSharers(_ data: ToolRule.DataPath) -> [String] { data.sharedWith.filter(installedIds.contains) }
        let exclusive = dataPaths.filter { activeSharers($0.rule).isEmpty }

        if presence.installs.isEmpty, exclusive.isEmpty, presence.brokenLinks.isEmpty { return nil }

        // 占用：同一个工具里互相包含的路径只算最外层；别的工具声明的子目录要扣除。
        var sized: [SizedPath] = []
        let claims = presence.footprint.map { (path: $0.path, kind: $0.kind, shared: [String]()) }
            + dataPaths.map { (path: $0.path, kind: $0.rule.kind.rawValue, shared: activeSharers($0.rule)) }
        for (index, claim) in claims.enumerated() {
            let nested = claims.enumerated().contains { other, outer in
                other != index && (isInside(claim.path, outer.path) || (claim.path == outer.path && other < index))
            }
            if nested { continue }
            let foreign = rules.tools.filter { $0.id != rule.id }.flatMap { $0.dataPaths.map { expand($0.path) } }
                .filter { isInside($0, claim.path) && $0 != claim.path }
            let size = DiskUsage.measure(claim.path, excluding: foreign)
            sized.append(SizedPath(path: display(claim.path), kind: claim.kind, bytes: size.bytes,
                                   sharedWith: claim.shared, complete: size.complete))
        }

        let owned = presence.appPaths + exclusive.map(\.path)
        let matching = processes.filter { process in
            presence.executablePaths.contains(process.path) || owned.contains { isInside(process.path, $0) }
        }
        let autostart = launchItems.filter { entry in
            rule.launchLabels.contains { entry.item.label.hasPrefix($0) }
                || entry.absoluteProgram.map { program in owned.contains { isInside(program, $0) } } ?? false
        }.map(\.item) + loginItems.filter { login in owned.contains { isInside(login.path, $0) || login.path == $0 } }
            .map { AutostartItem(kind: .loginItem, label: $0.name, path: display($0.path), program: nil,
                                 programExists: files.fileExists(atPath: $0.path), disabled: nil, schedule: Self.opensAtLogin) }
            // 停用后的登录项已不在系统列表里，用停用记录补上，否则没有地方可以恢复。
            + records.filter { record in
                record.toolId == rule.id && record.item.kind == .loginItem
                    && !loginItems.contains { display($0.path) == record.item.path }
                    && record.item.path.map { files.fileExists(atPath: expand($0)) } == true
            }.map { record in
                var item = record.item
                item.disabled = true
                item.programExists = true
                item.schedule = Self.opensAtLogin
                return item
            }

        let lastUsed = presence.installs.compactMap(\.lastUsed).max()
        let lastChange = exclusive.filter { $0.rule.kind != .cache }.compactMap { newestChange(in: $0.path) }.max()
        var notes: [String] = []
        let status = judge(rule, presence: presence, lastUsed: lastUsed, lastChange: lastChange,
                           isRunning: !matching.isEmpty, notes: &notes)
        if sized.contains(where: { !$0.complete }) { notes.append(L("部分目录没有读取权限，占用是下限。", "Some folders could not be read, so the real size may be larger.")) }

        return ToolReport(
            id: rule.id, name: rule.name, category: rule.category, status: status, installs: presence.installs,
            lastUsed: lastUsed, lastDataChange: lastChange, paths: sized,
            oldVersions: findOldVersions(rule, processes: processes), brokenLinks: presence.brokenLinks,
            runningProcesses: matching.count, memoryBytes: matching.reduce(0) { $0 + $1.memoryBytes },
            autostart: autostart, retirement: rule.retirement, notes: notes)
    }

    /// 只有证据明确时才判为闲置；拿不准一律是“未知”。
    private func judge(
        _ rule: ToolRule, presence: Presence, lastUsed: Date?, lastChange: Date?, isRunning: Bool, notes: inout [String]
    ) -> UsageStatus {
        if rule.kind == .store { return .store }
        if presence.installs.isEmpty {
            if isRunning {
                notes.append(L("没有找到安装位置，但相关进程仍在运行。", "No install location was found, but related processes are still running."))
                return .unknown
            }
            return .leftover
        }
        let cutoff = probe.now.addingTimeInterval(-Double(idleDays) * 86_400)
        guard let lastUsed else {
            notes.append(L("系统没有记录使用时间。", "macOS has no record of when it was used."))
            return .unknown
        }
        if lastUsed >= cutoff { return .active }
        if isRunning {
            notes.append(L("很久没有重新打开，但目前正在运行。", "It has not been reopened for a long time, but it is running now."))
            return .unknown
        }
        if let lastChange, lastChange >= cutoff {
            notes.append(L("很久没有打开，但数据近期有变动。", "It has not been opened for a long time, but its data changed recently."))
            return .unknown
        }
        if presence.installs.contains(where: { $0.kind == .cli && $0.source != .insideApp }) {
            notes.append(L("应用很久没有打开，但还装有命令行版，无法判断是否在用。", "The app has not been opened for a long time, but its command-line version is installed, so it is unclear whether you use it."))
            return .unknown
        }
        return .idle
    }

    private func findOldVersions(_ rule: ToolRule, processes: [RunningProcess]) -> [SizedPath] {
        var result: [SizedPath] = []
        func add(_ path: String) {
            // 会话会一直使用启动时的版本，正在运行的不能算旧版本。
            guard !processes.contains(where: { $0.path == path || isInside($0.path, path) }) else { return }
            let size = DiskUsage.measure(path)
            result.append(SizedPath(path: display(path), kind: "old-version", bytes: size.bytes, sharedWith: [], complete: size.complete))
        }
        for store in rule.versionStores {
            // 用真实路径比较，个人目录本身可能是链接。
            guard let root = realPath(expand(store.path)), let current = realPath(expand(store.currentLink)),
                isInside(current, root), let active = current.dropFirst(root.count + 1).split(separator: "/").first
            else { continue }
            for name in ((try? files.contentsOfDirectory(atPath: root)) ?? []).sorted() where !name.hasPrefix(".") {
                // 更新程序可能已经下载好下一版，所以只认比当前版本旧的。
                if name.compare(String(active), options: .numeric) == .orderedAscending { add("\(expand(store.path))/\(name)") }
            }
        }
        for stale in rule.staleFiles {
            let directory = expand(stale.directory)
            for name in ((try? files.contentsOfDirectory(atPath: directory)) ?? []).sorted()
            where name.hasPrefix(stale.prefix) && name.hasSuffix(stale.suffix) && name.count > stale.prefix.count + stale.suffix.count {
                add("\(directory)/\(name)")
            }
        }
        return result
    }

    // MARK: - 工具函数

    /// 只看目录本身和第一层条目的修改时间，不打开任何文件。
    /// SQLite 的 -shm 文件在别的程序只读打开数据库时也会变，不能当作使用证据。
    private func newestChange(in path: String) -> Date? {
        let names = ((try? files.contentsOfDirectory(atPath: path)) ?? [])
            .filter { $0 != ".DS_Store" && !$0.hasSuffix("-shm") }
        return (names.map { "\(path)/\($0)" } + [path]).compactMap {
            (try? files.attributesOfItem(atPath: $0))?[.modificationDate] as? Date
        }.max()
    }

    static func looksLikeAI(_ app: App) -> Bool {
        if app.bundleId.hasPrefix("com.apple.") { return false }
        let pattern = #"(?i)^ai\.|gpt|copilot|whisper|\bllm|ollama|openai|anthropic|chatbot"#
        return app.bundleId.range(of: pattern, options: .regularExpression) != nil
            || app.name.range(of: pattern, options: .regularExpression) != nil
            || app.name.range(of: #"\bAI\b"#, options: .regularExpression) != nil
    }

    private func isDirectory(_ path: String) -> Bool {
        var flag: ObjCBool = false
        return files.fileExists(atPath: path, isDirectory: &flag) && flag.boolValue
    }

    private func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private func isInside(_ path: String, _ directory: String) -> Bool { path.hasPrefix(directory + "/") }
    private func expand(_ path: String) -> String { path.hasPrefix("~/") ? probe.home + path.dropFirst(1) : path }
    private func display(_ path: String) -> String {
        path == probe.home || isInside(path, probe.home) ? "~" + path.dropFirst(probe.home.count) : path
    }
}
