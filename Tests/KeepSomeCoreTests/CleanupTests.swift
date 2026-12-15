// SPDX-License-Identifier: GPL-3.0-only
import XCTest

@testable import KeepSomeCore

/// 假废纸篓和假命令，文件操作只发生在临时目录里。
private final class FakeCleanup: @unchecked Sendable {
    let trashDirectory: String
    var trashed: [String] = []
    var refuses: Set<String> = []
    var commands: [[String]] = []
    var commandStatus: Int32 = 0
    var onCommand: () -> Void = {}
    var running: [RunningProcess] = []
    var loaded: Set<String> = []
    var launchctl: [[String]] = []
    var logins: [LoginItem] = []
    var appRegistered = false

    init(_ directory: String) { trashDirectory = directory }

    var system: CleanupSystem {
        CleanupSystem(
            trash: { [self] path in
                if refuses.contains(path) { throw CocoaError(.fileWriteNoPermission) }
                let target = "\(trashDirectory)/\(trashed.count)-\((path as NSString).lastPathComponent)"
                try FileManager.default.moveItem(atPath: path, toPath: target)
                trashed.append(path)
                return target
            },
            move: { try FileManager.default.moveItem(atPath: $0, toPath: $1) },
            run: { [self] path, arguments, _ in
                commands.append([path] + arguments)
                if commandStatus == 0 { onCommand() }
                return (commandStatus, commandStatus == 0 ? "" : "Error: 还有别的软件依赖它\n")
            },
            processes: { [self] in running },
            autostart: AutostartSystem(
                launchctl: { [self] arguments in
                    if arguments[0] != "print" { launchctl.append(arguments) }
                    let label = ((arguments.last! as NSString).lastPathComponent).replacingOccurrences(of: ".plist", with: "")
                    switch arguments[0] {
                    case "print": return loaded.contains(label) ? 0 : 113
                    case "bootout": loaded.remove(label)
                    case "bootstrap": loaded.insert(label)
                    default: XCTFail("没料到的命令：\(arguments)")
                    }
                    return 0
                },
                disabledLabels: { [:] }, loginItems: { [self] in logins },
                removeLoginItem: { [self] path in if !appRegistered { logins.removeAll { $0.path == path } } },
                addLoginItem: { [self] path in logins.append(LoginItem(name: "A", path: path)) },
                fileExists: { FileManager.default.fileExists(atPath: $0) }, pause: {}))
    }
}

final class CleanupTests: XCTestCase {
    private var root = ""
    private var home: String { "\(root)/home" }
    private var fake: FakeCleanup!
    private var historyURL: URL { URL(fileURLWithPath: "\(root)/support/history.json") }

    override func setUpWithError() throws {
        root = try XCTUnwrap(PathGuard.realPath(FileManager.default.temporaryDirectory.path)) + "/keepsome-\(UUID().uuidString)"
        for directory in ["home/Applications", "home/.local/bin", "home/Library/LaunchAgents", "trash", "outside"] {
            try FileManager.default.createDirectory(atPath: "\(root)/\(directory)", withIntermediateDirectories: true)
        }
        fake = FakeCleanup("\(root)/trash")
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(atPath: root) }

    // MARK: 搭建环境

    private func exists(_ path: String) -> Bool { FileIdentity(path) != nil }
    @discardableResult
    private func write(_ path: String, _ text: String = "x") throws -> String {
        let full = path.hasPrefix("~/") ? home + path.dropFirst(1) : path
        try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: full))
        return full
    }
    private func link(_ path: String, to target: String) throws {
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
    }
    private func rule(_ id: String, bundle: String? = nil, data: [ToolRule.DataPath] = []) -> ToolRule {
        ToolRule(id: id, name: id, category: .coding, kind: .tool, source: "local-install", bundleIds: bundle.map { [$0] } ?? [],
                 executables: [], packages: .init(cask: [], brew: [], npm: []), dataPaths: data, launchLabels: [],
                 versionStores: [], staleFiles: [], retirement: nil)
    }
    private func data(_ path: String, _ kind: DataKind, shared: [String] = []) -> ToolRule.DataPath {
        .init(path: path, kind: kind, sharedWith: shared)
    }
    private func tool(
        installs: [InstallRecord] = [], paths: [SizedPath] = [], old: [SizedPath] = [], links: [String] = [], autostart: [AutostartItem] = []
    ) -> ToolReport {
        ToolReport(id: "a", name: "A", category: .coding, status: .idle, installs: installs, lastUsed: nil, lastDataChange: nil,
                   paths: paths, oldVersions: old, brokenLinks: links, runningProcesses: 0, memoryBytes: 0, autostart: autostart,
                   retirement: nil, notes: [])
    }
    private func sized(_ path: String, _ kind: String, _ bytes: Int64 = 100, shared: [String] = []) -> SizedPath {
        SizedPath(path: path, kind: kind, bytes: bytes, sharedWith: shared, complete: true)
    }
    private func app(_ source: InstallRecord.Source = .direct, package: String? = nil) -> InstallRecord {
        InstallRecord(kind: .app, path: "~/Applications/A.app", resolvedPath: nil, version: nil, source: source, lastUsed: nil,
                      packageName: package, packagePrefix: package == nil ? nil : "\(root)/brew")
    }
    private func agent(_ label: String = "a.b") throws -> AutostartItem {
        let plist = ["Label": label, "Program": "/x"]
        let path = "\(home)/Library/LaunchAgents/a.b.plist"
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: URL(fileURLWithPath: path))
        return AutostartItem(kind: .launchAgent, label: label, path: "~/Library/LaunchAgents/a.b.plist", program: "/x",
                             programExists: true, disabled: nil, schedule: nil)
    }
    private func login() -> AutostartItem {
        fake.logins = [LoginItem(name: "A", path: "\(home)/Applications/A.app"), LoginItem(name: "B", path: "/B.app")]
        return AutostartItem(kind: .loginItem, label: "A", path: "~/Applications/A.app", program: nil, programExists: true, disabled: nil, schedule: nil)
    }
    private func library(_ extra: [ToolRule] = []) -> RuleLibrary {
        RuleLibrary(schemaVersion: 1, updated: "test", tools: [rule("a", bundle: "a.id")] + extra)
    }
    private func plan(_ tool: ToolReport, _ mode: CleanupMode = .uninstall, extra: [ToolRule] = []) throws -> CleanupPlan {
        try XCTUnwrap(CleanupPlanner(rules: library(extra), home: home).plan(for: tool, mode: mode))
    }
    private func executor(extra: [ToolRule] = []) -> CleanupExecutor {
        CleanupExecutor(system: fake.system, rules: library(extra), home: home, historyURL: historyURL)
    }
    private func item(_ plan: CleanupPlan, _ suffix: String) throws -> CleanupItem {
        try XCTUnwrap(plan.items.first { $0.location.hasSuffix(suffix) }, "没有 \(suffix)")
    }
    private func selected(_ plan: CleanupPlan) -> [String] {
        plan.items.filter { plan.defaultSelection.contains($0.id) }.map(\.location)
    }

    // MARK: 计划

    func testPersonalDataIsNeverPreselected() throws {
        for path in ["~/Applications/A.app/x", "~/.a/x", "~/Library/Caches/a/x", "~/Library/Preferences/a.id.plist"] { try write(path) }
        let value = try plan(tool(installs: [app()], paths: [
            sized("~/Applications/A.app", "app"), sized("~/.a", "data"), sized("~/Library/Caches/a", "cache")]))
        XCTAssertEqual(selected(value), ["~/Applications/A.app", "~/Library/Caches/a"])
        XCTAssertNotNil(try item(value, "~/.a").warning)
        XCTAssertEqual(try item(value, "a.id.plist").group, .personal)
        XCTAssertEqual(value.bytes(of: value.defaultSelection), 200)
    }

    func testSharedAndForeignDataIsLocked() throws {
        for path in ["~/.shared/x", "~/.outer/b/x"] { try write(path) }
        let other = rule("b", bundle: "b", data: [data("~/.outer/b", .data)])
        let value = try plan(tool(paths: [sized("~/.shared", "data", shared: ["b"]), sized("~/.outer", "cache")]), .leftover, extra: [other])
        XCTAssertEqual(try item(value, ".shared").blockedReason, "b 还在使用")
        XCTAssertEqual(try item(value, ".outer").blockedReason, "里面有 b 的数据")
        XCTAssertEqual(value.defaultSelection, [])
    }

    func testProgramInsidePersonalDataStaysVisible() throws {
        try write("~/.a/bin/a")
        try link("\(home)/.local/bin/a", to: "\(home)/.a/bin/a")
        let cli = InstallRecord(kind: .cli, path: "~/.local/bin/a", resolvedPath: "~/.a/bin/a", version: nil, source: .direct, lastUsed: nil)
        let value = try plan(tool(installs: [cli], paths: [sized("~/.a", "data", 500)]))
        XCTAssertEqual(Set(selected(value)), ["~/.local/bin/a", "~/.a/bin/a"])
        XCTAssertEqual(value.bytes(of: Set(value.available.map(\.id))), 500, "外层已经包含里面的程序，不能重复计算")
    }

    func testManualProgramMeansNothingIsPreselected() throws {
        try write("~/Library/Caches/a/x")
        try write("~/.local/share/uv/tools/a/bin/a")
        try link("\(home)/.local/bin/a", to: "\(home)/.local/share/uv/tools/a/bin/a")
        let cli = InstallRecord(kind: .cli, path: "~/.local/bin/a", resolvedPath: "~/.local/share/uv/tools/a/bin/a", version: nil, source: .direct, lastUsed: nil)
        let value = try plan(tool(installs: [cli], paths: [sized("~/Library/Caches/a", "cache")]))
        XCTAssertTrue(value.needsManualRemoval)
        XCTAssertEqual(value.defaultSelection, [])
        XCTAssertFalse(value.items.contains { $0.title == "命令链接" })
    }

    func testPathGuard() throws {
        let check = PathGuard(home: home, rules: library())
        func blocked(_ path: String, link: Bool = false) -> Bool { check.reasonToBlock(path, owner: "a", allowsLink: link) != nil }
        for path in ["~/Documents/a/x", "~/Library/Caches/a/x", "~/.config/a/x"] { try write(path) }
        for path in PathGuard.tooBroad { XCTAssertTrue(blocked(check.expand(path)), path) }
        for path in ["", "/", "relative", home, "/Applications", "/System/Library", "/usr/bin/true", "/Library/LaunchDaemons",
                     "\(home)/Documents/a", "\(home)/Library/Caches/a/", "\(home)/Library/Caches/../Caches/a", "\(home)/.config/missing",
                     "\(root)/outside"] {
            XCTAssertTrue(blocked(path), path)
        }
        XCTAssertFalse(blocked("\(home)/Library/Caches/a"))
        XCTAssertFalse(blocked("\(home)/.config/a"))

        // 最后一级是链接，或上级目录经由链接指到个人目录之外。
        try write("\(root)/outside/real/x")
        try link("\(home)/.linked", to: "\(root)/outside/real")
        XCTAssertTrue(blocked("\(home)/.linked"))
        XCTAssertFalse(blocked("\(home)/.linked", link: true))
        XCTAssertTrue(blocked("\(home)/.linked/x"))
    }

    func testAppManagementProtectionIsNotMistakenForAdmin() throws {
        let path = try write("~/.a/x")
        XCTAssertTrue(PathGuard.isWritable(path))
        XCTAssertEqual(chmod(path, 0o444), 0)
        XCTAssertFalse(PathGuard.isWritable(path))
        XCTAssertFalse(PathGuard.isWritable("/usr/bin"))
        XCTAssertFalse(PathGuard.isWritable("/nonexistent"))
    }

    // MARK: 执行

    func testUninstallAndPutBackRoundTrip() throws {
        try write("~/Applications/A.app/x", "program")
        try write("~/Library/Caches/a/x")
        try write("~/.a/chat", "聊天")
        fake.loaded = ["a.b"]
        let value = try plan(tool(installs: [app()], paths: [
            sized("~/Applications/A.app", "app"), sized("~/Library/Caches/a", "cache"), sized("~/.a", "data")], autostart: [agent(), login()]))
        let results = try executor().run(value, selected: value.defaultSelection)
        XCTAssertEqual(results.compactMap(\.failure), [])
        XCTAssertEqual(results.count, 4)
        for path in ["Applications/A.app", "Library/Caches/a", "Library/LaunchAgents/a.b.plist"] { XCTAssertFalse(exists("\(home)/\(path)"), path) }
        XCTAssertTrue(exists("\(home)/.a/chat"), "没勾选的个人数据不能动")
        XCTAssertEqual(fake.loaded, [])
        XCTAssertEqual(fake.logins.map(\.name), ["B"])

        let record = try XCTUnwrap(executor().history().first)
        XCTAssertEqual(record.entries.count, 3)
        XCTAssertEqual(try executor().putBack(record.id), [])
        XCTAssertEqual(try String(contentsOfFile: "\(home)/Applications/A.app/x", encoding: .utf8), "program")
        XCTAssertTrue(exists("\(home)/Library/Caches/a/x"))
        XCTAssertEqual(fake.loaded, ["a.b"], "后台服务要重新加载")
        XCTAssertEqual(Set(fake.logins.map(\.path)), ["\(home)/Applications/A.app", "/B.app"])
        XCTAssertEqual(try executor().history().count, 0)
    }

    func testFailedProgramKeepsEverythingElse() throws {
        try write("~/Applications/A.app/x")
        try write("~/Library/Caches/a/x")
        fake.loaded = ["a.b"]
        fake.refuses = ["\(home)/Applications/A.app"]
        let value = try plan(tool(installs: [app()], paths: [sized("~/Library/Caches/a", "cache")], autostart: [agent(), login()]))
        let results = try executor().run(value, selected: value.defaultSelection)
        XCTAssertEqual(results.filter { $0.failure == nil }.count, 0)
        XCTAssertTrue(results.contains { $0.failure?.contains("App 管理") == true })
        XCTAssertTrue(exists("\(home)/Library/Caches/a/x"))
        XCTAssertTrue(exists("\(home)/Library/LaunchAgents/a.b.plist"))
        XCTAssertEqual(fake.loaded, ["a.b"], "停掉的自启要恢复原样")
        XCTAssertEqual(fake.logins.count, 2)
        XCTAssertEqual(try executor().history().count, 0)
    }

    func testRunningToolIsNotTouched() throws {
        try write("~/Applications/A.app/x")
        let value = try plan(tool(installs: [app()]))
        fake.running = [RunningProcess(pid: 1, path: "\(home)/Applications/A.app/Contents/MacOS/A", memoryBytes: 1)]
        XCTAssertThrowsError(try executor().run(value, selected: value.defaultSelection)) { XCTAssertEqual($0 as? CleanupError, .stillRunning) }
        XCTAssertEqual(fake.trashed, [])
    }

    func testChangedFileIsNotTouched() throws {
        let path = try write("~/Library/Caches/a/x")
        let value = try plan(tool(paths: [sized("~/Library/Caches/a", "cache")]), .leftover)
        let directory = (path as NSString).deletingLastPathComponent
        try FileManager.default.moveItem(atPath: directory, toPath: "\(root)/outside/a")
        try write("~/Library/Caches/a/new")
        XCTAssertEqual(try executor().run(value, selected: value.defaultSelection).first?.failure, "预览之后发生了变化，请重新扫描")
        XCTAssertEqual(fake.trashed, [])
    }

    func testBlockedItemsCannotBeForced() throws {
        try write("~/.shared/x")
        let value = try plan(tool(paths: [sized("~/.shared", "data", shared: ["b"])]), .leftover, extra: [rule("b", bundle: "b")])
        XCTAssertEqual(try executor().run(value, selected: Set(value.items.map(\.id))).count, 0)
        XCTAssertTrue(exists("\(home)/.shared/x"))
    }

    func testUnsafeLabelNeverReachesLaunchctl() throws {
        for label in ["", "a/b", "a\n"] {
            let value = try plan(tool(autostart: [agent(label)]))
            XCTAssertNotNil(value.items.first?.blockedReason, label.debugDescription)
        }
        XCTAssertFalse(AutostartManager.isSafeLabel(""))
        XCTAssertEqual(fake.launchctl, [])
    }

    func testBrokenLinkIsRemovedWithoutFollowing() throws {
        try link("\(home)/.local/bin/a", to: "/nonexistent/a")
        let value = try plan(tool(links: ["~/.local/bin/a"]), .leftover)
        XCTAssertEqual(try executor().run(value, selected: value.defaultSelection).compactMap(\.failure), [])
        XCTAssertFalse(exists("\(home)/.local/bin/a"))
    }

    func testHomebrew() throws {
        try write("~/Applications/A.app/x")
        try write("~/Library/Caches/a/x")
        let room = "\(root)/brew/Caskroom/a-cask"
        try write("\(room)/1.0/x")
        let value = try plan(tool(installs: [app(.homebrewCask, package: "a-cask")], paths: [sized("~/Library/Caches/a", "cache")]))
        XCTAssertFalse(try item(value, "A.app").isReversible)

        fake.commandStatus = 1
        let failed = try executor().run(value, selected: value.defaultSelection)
        XCTAssertEqual(failed.first?.failure, "Homebrew 没有卸载成功：Error: 还有别的软件依赖它")
        XCTAssertTrue(exists("\(home)/Library/Caches/a/x"))

        fake.commandStatus = 0
        XCTAssertNotNil(try executor().run(value, selected: value.defaultSelection).first?.failure, "返回成功但目录还在，也算失败")

        fake.onCommand = { try? FileManager.default.removeItem(atPath: room) }
        XCTAssertEqual(try executor().run(value, selected: value.defaultSelection).compactMap(\.failure), [])
        XCTAssertEqual(fake.commands.last, ["\(root)/brew/bin/brew", "uninstall", "--cask", "a-cask"])
        XCTAssertEqual(try executor().history().first?.permanent, ["应用（Homebrew：a-cask）"])
    }

    // MARK: 记录

    func testPutBackNeverOverwritesOrTakesWrongFile() throws {
        try write("~/Library/Caches/a/x", "旧")
        try write("~/Library/Caches/b/x", "旧")
        let value = try plan(tool(paths: [sized("~/Library/Caches/a", "cache"), sized("~/Library/Caches/b", "cache")]), .leftover)
        _ = try executor().run(value, selected: value.defaultSelection)
        let record = try XCTUnwrap(executor().history().first)
        try write("~/Library/Caches/a/x", "新")
        let other = try XCTUnwrap(record.entries.first { $0.original.hasSuffix("/b") })
        try FileManager.default.moveItem(atPath: other.trashed, toPath: "\(root)/outside/moved")
        try write("\(other.trashed)/x", "同名的别的文件")

        XCTAssertEqual(try executor().putBack(record.id).count, 2)
        XCTAssertEqual(try String(contentsOfFile: "\(home)/Library/Caches/a/x", encoding: .utf8), "新")
        XCTAssertFalse(exists("\(home)/Library/Caches/b"))
        XCTAssertEqual(try executor().history().first?.entries.count, 2, "没放回的要留在记录里")
    }

    func testCorruptHistoryBlocksCleanup() throws {
        try write("~/Library/Caches/a/x")
        try write(historyURL.path, "{broken")
        let value = try plan(tool(paths: [sized("~/Library/Caches/a", "cache")]), .leftover)
        XCTAssertThrowsError(try executor().run(value, selected: value.defaultSelection)) { XCTAssertEqual($0 as? CleanupError, .historyUnreadable) }
        XCTAssertEqual(fake.trashed, [])
    }

    /// 规则库里的每条数据路径都要能通过位置检查，否则清理时会永远被锁定。
    func testBundledDataPathsAreInAllowedPlaces() throws {
        let rules = try RuleLibrary.bundled()
        let check = PathGuard(home: home, rules: rules)
        for tool in rules.tools where tool.kind == .tool {
            for path in tool.dataPaths.map(\.path) {
                let full = check.expand(path)
                if !exists(full) { try FileManager.default.createDirectory(atPath: full, withIntermediateDirectories: true) }
                let reason = check.reasonToBlock(full, owner: tool.id, allowsLink: false)
                XCTAssertTrue(reason == nil || reason!.hasPrefix("里面有"), "\(tool.id) \(path)：\(reason ?? "")")
            }
        }
    }
}

/// 用真实的废纸篓和 Homebrew 调用方式验证，只处理测试自己创建的文件。
/// 默认跳过，需要时用 KEEPSOME_SYSTEM_TESTS=1 运行。
final class CleanupSystemTests: XCTestCase {
    func testRealTrashRoundTrip() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["KEEPSOME_SYSTEM_TESTS"] == "1", "默认不改动真实系统")
        let files = FileManager.default
        let name = ".keepsome-systemtest-\(UUID().uuidString)"
        let root = NSHomeDirectory() + "/" + name
        try files.createDirectory(atPath: "\(root)/folder", withIntermediateDirectories: true)
        defer { try? files.removeItem(atPath: root) }
        try Data("内容".utf8).write(to: URL(fileURLWithPath: "\(root)/folder/x"))
        // 指向目录的链接最容易误伤：移走的必须是链接本身。
        try files.createSymbolicLink(atPath: "\(root)/link", withDestinationPath: "\(root)/folder")

        let tool = ToolReport(
            id: "t", name: "系统测试", category: .coding, status: .leftover, installs: [], lastUsed: nil, lastDataChange: nil,
            paths: [], oldVersions: [SizedPath(path: "~/\(name)/folder", kind: "old-version", bytes: 1, sharedWith: [], complete: true)],
            brokenLinks: ["~/\(name)/link"], runningProcesses: 0, memoryBytes: 0, autostart: [], retirement: nil, notes: [])
        let rule = ToolRule(id: "t", name: "t", category: .coding, kind: .tool, source: "local-install", bundleIds: [], executables: [],
                            packages: .init(cask: [], brew: [], npm: []), dataPaths: [], launchLabels: [], versionStores: [], staleFiles: [], retirement: nil)
        let rules = RuleLibrary(schemaVersion: 1, updated: "test", tools: [rule])
        let executor = CleanupExecutor(system: .live, rules: rules, home: NSHomeDirectory(), historyURL: URL(fileURLWithPath: "\(root)/history.json"))
        let plan = try XCTUnwrap(CleanupPlanner(rules: rules, home: NSHomeDirectory()).plan(for: tool, mode: .leftover))

        let link = try XCTUnwrap(plan.items.first { $0.location.hasSuffix("/link") })
        XCTAssertEqual(try executor.run(plan, selected: [link.id]).map(\.failure), [nil])
        XCTAssertNil(FileIdentity("\(root)/link"))
        XCTAssertEqual(try String(contentsOfFile: "\(root)/folder/x", encoding: .utf8), "内容", "不能顺着链接移走实际内容")

        XCTAssertEqual(try executor.run(plan, selected: plan.defaultSelection.subtracting([link.id])).map(\.failure), [nil])
        XCTAssertNil(FileIdentity("\(root)/folder"))
        for record in try executor.history() { XCTAssertEqual(try executor.putBack(record.id), []) }
        XCTAssertEqual(try String(contentsOfFile: "\(root)/link/x", encoding: .utf8), "内容")
        XCTAssertEqual(try executor.history().count, 0)
    }
}
