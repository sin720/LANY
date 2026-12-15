// SPDX-License-Identifier: GPL-3.0-only
import XCTest

@testable import KeepSomeCore

final class ScannerTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var root = ""
    private var home: String { "\(root)/home" }
    private var used: [String: Date] = [:]
    private var running: [RunningProcess] = []
    private var elsewhere: [String: String] = [:]
    private var disabled: [String: Bool] = [:]
    private var logins: [LoginItem]?
    private var records: [AutostartRecord] = []

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        let real = base.hasPrefix("/private") ? base : (realpath(base, nil).map { p in defer { free(p) }; return String(cString: p) } ?? base)
        root = "\(real)/keepsome-\(UUID().uuidString)"
        for dir in ["home/.local/bin", "Applications", "bin", "agents"] { try makeDirectory("\(root)/\(dir)") }
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(atPath: root) }

    // MARK: 搭建环境

    private func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }
    private func makeDirectory(_ path: String) throws {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }
    private func write(_ path: String, size: Int = 10, modified: Date? = nil) throws {
        let parent = (path as NSString).deletingLastPathComponent
        try makeDirectory(parent)
        try Data(repeating: 1, count: size).write(to: URL(fileURLWithPath: path))
        let date = modified ?? daysAgo(300)
        for item in [path, parent] { try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: item) }
    }
    private func link(_ path: String, to target: String) throws {
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
    }
    @discardableResult
    private func installApp(_ name: String, _ id: String, in directory: String = "Applications", used date: Date? = nil) throws -> String {
        let path = "\(root)/\(directory)/\(name).app"
        try makeDirectory("\(path)/Contents/MacOS")
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleShortVersionString": "1.2"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: "\(path)/Contents/Info.plist"))
        used[path] = date
        return path
    }
    private func rule(
        _ id: String, bundle: String? = nil, executables: [ToolRule.Executable] = [],
        data: [ToolRule.DataPath] = [], labels: [String] = [], versions: [ToolRule.VersionStore] = [],
        stale: [ToolRule.StaleFile] = [], retirement: ToolRule.Retirement? = nil
    ) -> ToolRule {
        ToolRule(id: id, name: id, category: .coding, kind: .tool, source: "local-install",
                 bundleIds: bundle.map { [$0] } ?? [], executables: executables,
                 packages: .init(cask: [], brew: [], npm: []), dataPaths: data, launchLabels: labels,
                 versionStores: versions, staleFiles: stale, retirement: retirement)
    }
    private func data(_ path: String, shared: [String] = []) -> ToolRule.DataPath {
        .init(path: path, kind: .data, sharedWith: shared)
    }
    private func library(_ rules: [ToolRule]) -> RuleLibrary { .init(schemaVersion: 1, updated: "test", tools: rules) }
    private func scan(_ rules: ToolRule...) -> ScanReport {
        let (used, running, elsewhere, disabled, logins) = (used, running, elsewhere, disabled, logins)
        let probe = SystemProbe(
            home: home, appDirectories: ["\(root)/Applications"], binDirectories: ["\(home)/.local/bin", "\(root)/bin"],
            launchAgentDirectories: ["\(root)/agents"], launchDaemonDirectories: [], caskrooms: [], now: now,
            lastUsed: { used[$0] }, locateApp: { elsewhere[$0] }, processes: { running },
            disabledLaunchLabels: { disabled }, loginItems: { logins })
        return Scanner(rules: library(rules), probe: probe, idleDays: 60, records: records).scan()
    }

    // MARK: 规则库

    func testBundledRulesAreValid() throws {
        let rules = try RuleLibrary.bundled()
        XCTAssertEqual(rules.validate(), [])
        XCTAssertGreaterThanOrEqual(rules.tools.count, 30)
    }

    func testValidatorRejectsDangerousRules() {
        func problems(_ rules: ToolRule...) -> String { library(rules).validate().joined(separator: "\n") }
        XCTAssertTrue(problems(rule("a", bundle: "a", data: [data("~/Library/Caches")])).contains("范围过大"))
        XCTAssertTrue(problems(rule("a", bundle: "a", data: [data("~/Library/Caches/")])).contains("范围过大"))
        XCTAssertTrue(problems(rule("a", bundle: "a", data: [data("~/x/../y")])).contains("具体路径"))
        XCTAssertTrue(problems(rule("a", bundle: "a", data: [data("/etc")])).contains("具体路径"))
        XCTAssertTrue(problems(rule("a", bundle: "a", data: [data("~/Library/Containers/x")])).contains("沙盒"))
        XCTAssertTrue(problems(rule("a", bundle: "a", data: [data("~/.s")]), rule("b", bundle: "b", data: [data("~/.s")])).contains("sharedWith"))
        XCTAssertTrue(problems(rule("a", bundle: "x"), rule("b", bundle: "X")).contains("已被 a 使用"))
        XCTAssertTrue(problems(rule("a", bundle: "a", retirement: .init(since: "2026", replacedBy: [], note: "", source: "听说"))).contains("来源"))
    }

    // MARK: 闲置判断

    func testIdleOnlyWhenOldAndQuiet() throws {
        try installApp("A", "a", used: daysAgo(61))
        try installApp("B", "b", used: daysAgo(59))
        let report = scan(rule("a", bundle: "a"), rule("b", bundle: "B"))
        XCTAssertEqual(report.tools.map(\.status), [.idle, .active])
    }

    func testMissingUsageDateIsUnknownNotIdle() throws {
        try installApp("A", "a")
        try write("\(home)/.a/file", modified: daysAgo(300))
        let tool = try XCTUnwrap(scan(rule("a", bundle: "a", data: [data("~/.a")])).tools.first)
        XCTAssertEqual(tool.status, .unknown)
        XCTAssertNotNil(tool.lastDataChange)
    }

    func testRunningToolIsNeverIdle() throws {
        let app = try installApp("A", "a", used: daysAgo(200))
        running = [RunningProcess(pid: 9, path: "\(app)/Contents/MacOS/A", memoryBytes: 500)]
        let tool = try XCTUnwrap(scan(rule("a", bundle: "a")).tools.first)
        XCTAssertEqual(tool.status, .unknown)
        XCTAssertEqual(tool.memoryBytes, 500)
    }

    func testRecentDataChangeContradictsIdle() throws {
        try installApp("A", "a", used: daysAgo(200))
        try write("\(home)/.a/file", modified: daysAgo(2))
        XCTAssertEqual(scan(rule("a", bundle: "a", data: [data("~/.a")])).tools.first?.status, .unknown)
    }

    func testReadingDatabaseIsNotUsage() throws {
        try installApp("A", "a", used: daysAgo(200))
        try write("\(home)/.a/app.db-shm", modified: daysAgo(1))
        try FileManager.default.setAttributes([.modificationDate: daysAgo(200)], ofItemAtPath: "\(home)/.a")
        XCTAssertEqual(scan(rule("a", bundle: "a", data: [data("~/.a")])).tools.first?.status, .idle)
    }

    // MARK: 残留与共用目录

    func testLeftoverDataWithBrokenLink() throws {
        try write("\(home)/.a/models/blob", size: 50_000)
        try link("\(root)/bin/a", to: "\(root)/Applications/A.app/Contents/a")
        let tool = try XCTUnwrap(scan(rule("a", bundle: "a", executables: [.init(name: "a", mustResolveTo: [])], data: [data("~/.a")])).tools.first)
        XCTAssertEqual(tool.status, .leftover)
        XCTAssertEqual(tool.brokenLinks.count, 1)
        XCTAssertGreaterThanOrEqual(tool.exclusiveBytes, 50_000)
    }

    func testAppInUnusualPlaceIsNotLeftover() throws {
        try makeDirectory("\(root)/External")
        let path = try installApp("A", "a", in: "External", used: daysAgo(1))
        elsewhere = ["a": path]
        try write("\(home)/.a/file")
        XCTAssertEqual(scan(rule("a", bundle: "a", data: [data("~/.a")])).tools.first?.status, .active)
    }

    func testSharedDirectoryIsProtectedWhileSharerInstalled() throws {
        try write("\(home)/.s/file", size: 50_000)
        try installApp("B", "b", used: daysAgo(1))
        let a = rule("a", bundle: "a", data: [data("~/.s", shared: ["b"])])
        let b = rule("b", bundle: "b", data: [data("~/.s", shared: ["a"])])
        var report = scan(a, b)
        XCTAssertEqual(report.tools.map(\.id), ["b"], "a 没装，共用目录不能算它的残留")

        try installApp("A", "a", used: daysAgo(100))
        report = scan(a, b)
        let tool = try XCTUnwrap(report.tools.first { $0.id == "a" })
        XCTAssertEqual(tool.paths.first { $0.path == "~/.s" }?.sharedWith, ["b"])
        XCTAssertLessThan(tool.exclusiveBytes, 50_000)
    }

    func testSubdirectoryOwnedByAnotherToolIsNotCounted() throws {
        try write("\(home)/.g/own", size: 20_000)
        try write("\(home)/.g/other/big", size: 900_000)
        let report = scan(rule("g", bundle: "g", data: [data("~/.g")]), rule("o", bundle: "o", data: [data("~/.g/other")]))
        XCTAssertLessThan(try XCTUnwrap(report.tools.first { $0.id == "g" }).exclusiveBytes, 100_000)
        XCTAssertGreaterThan(try XCTUnwrap(report.tools.first { $0.id == "o" }).exclusiveBytes, 800_000)
    }

    // MARK: 命令行工具

    func testOldVersionsSkipCurrentNewerAndRunning() throws {
        let versions = "\(home)/.local/share/c/versions"
        for version in ["2.1.9", "2.1.10", "2.1.11", "2.1.12"] { try write("\(versions)/\(version)", size: 8_000) }
        try link("\(home)/.local/bin/c", to: "\(versions)/2.1.11")
        running = [RunningProcess(pid: 1, path: "\(versions)/2.1.10", memoryBytes: 1)]
        let c = rule("c", executables: [.init(name: "c", mustResolveTo: [])], data: [data("~/.local/share/c")],
                     versions: [.init(path: "~/.local/share/c/versions", currentLink: "~/.local/bin/c")])
        let tool = try XCTUnwrap(scan(c).tools.first)
        XCTAssertEqual(tool.oldVersions.map(\.path), ["~/.local/share/c/versions/2.1.9"])
        XCTAssertEqual(tool.installs.first?.version, "2.1.11")

        try FileManager.default.removeItem(atPath: "\(home)/.local/bin/c")
        XCTAssertEqual(scan(c).tools.first?.oldVersions.count, 0, "不知道当前版本时不能判断旧版本")
    }

    func testAmbiguousCommandNeedsMatchingTarget() throws {
        try write("\(root)/Cellar/goose/3.0/bin/goose")
        try link("\(root)/bin/goose", to: "\(root)/Cellar/goose/3.0/bin/goose")
        XCTAssertTrue(scan(rule("g", executables: [.init(name: "goose", mustResolveTo: ["block-goose"])])).tools.isEmpty)
    }

    func testInstallSourceAndVersionWithoutRunningTools() throws {
        let package = "\(root)/lib/node_modules/@x/cli"
        try write("\(package)/bin/x.js")
        try Data(#"{"version":"4.5.6"}"#.utf8).write(to: URL(fileURLWithPath: "\(package)/package.json"))
        try link("\(root)/bin/x", to: "\(package)/bin/x.js")
        try write("\(root)/Caskroom/y/7.8/y")
        try link("\(root)/bin/y", to: "\(root)/Caskroom/y/7.8/y")
        let report = scan(rule("x", executables: [.init(name: "x", mustResolveTo: [])]), rule("y", executables: [.init(name: "y", mustResolveTo: [])]))
        XCTAssertEqual(report.tools.map { $0.installs[0].source }, [.npm, .homebrewCask])
        XCTAssertEqual(report.tools.map { $0.installs[0].version }, ["4.5.6", "7.8"])
    }

    func testStaleBinaryCountsTowardTotal() throws {
        try write("\(home)/.local/bin/a", size: 8_000)
        try write("\(home)/.local/bin/a.123.old", size: 600_000)
        let a = rule("a", executables: [.init(name: "a", mustResolveTo: [])],
                     stale: [.init(directory: "~/.local/bin", prefix: "a.", suffix: ".old")])
        let tool = try XCTUnwrap(scan(a).tools.first)
        XCTAssertEqual(tool.oldVersions.map(\.path), ["~/.local/bin/a.123.old"])
        XCTAssertGreaterThan(tool.exclusiveBytes, 600_000)
    }

    // MARK: 自启

    func testAutostartMatching() throws {
        let app = try installApp("A", "a", used: daysAgo(1))
        func agent(_ label: String, _ program: String) throws {
            try PropertyListSerialization.data(fromPropertyList: ["Label": label, "ProgramArguments": [program]], format: .xml, options: 0)
                .write(to: URL(fileURLWithPath: "\(root)/agents/\(label).plist"))
        }
        try write("\(app)/Contents/MacOS/helper")
        try agent("x.by-path", "\(app)/Contents/MacOS/helper")
        try agent("vendor.a.update", "\(root)/gone")
        try agent("unrelated", "/bin/ls")
        disabled = ["x.by-path": true]
        logins = [LoginItem(name: "A", path: app), LoginItem(name: "Other", path: "/Applications/Other.app")]
        let report = scan(rule("a", bundle: "a", labels: ["vendor.a."]))
        XCTAssertTrue(report.loginItemsChecked)
        let items = try XCTUnwrap(report.tools.first).autostart
        XCTAssertEqual(items.map(\.label), ["vendor.a.update", "x.by-path", "A"])
        XCTAssertEqual(items.map(\.programExists), [false, true, true])
        XCTAssertEqual(items.map(\.disabled), [nil, true, nil])
        XCTAssertEqual(items.map(\.isEffective), [false, false, true])
    }

    func testDisabledLoginItemStaysVisible() throws {
        let app = try installApp("A", "a", used: daysAgo(1))
        let item = AutostartItem(kind: .loginItem, label: "A", path: app, program: nil, programExists: true, disabled: nil, schedule: nil)
        records = [AutostartRecord(toolId: "a", item: item, wasLoaded: false, disabledAt: now)]
        logins = []
        XCTAssertEqual(scan(rule("a", bundle: "a")).autostartEntries.map(\.item.disabled), [true])
        logins = [LoginItem(name: "A", path: app)]
        XCTAssertEqual(scan(rule("a", bundle: "a")).autostartEntries.map(\.item.disabled), [nil], "用户自己加回来后以系统为准")
    }

    func testAppInTrashIsNotInstalled() throws {
        elsewhere["a"] = try installApp("A", "a", in: "home/.Trash", used: daysAgo(1))
        try write("\(home)/.a/file")
        XCTAssertEqual(scan(rule("a", bundle: "a", data: [data("~/.a")])).tools.map(\.status), [.leftover])
    }

    func testSchedule() {
        XCTAssertEqual(Scanner.schedule(["StartInterval": 3600, "RunAtLoad": true]), "每 1 小时运行一次")
        XCTAssertEqual(Scanner.schedule(["StartInterval": 30]), "每 1 分钟运行一次")
        XCTAssertEqual(Scanner.schedule(["KeepAlive": true]), "一直运行")
        XCTAssertNil(Scanner.schedule([:]))
    }

    func testParseDisabledLabels() {
        let parsed = SystemProbe.parseDisabledLabels("\tdisabled services = {\n\t\t\"a.b\" => disabled\n\t\t\"c\" => enabled\n\t}")
        XCTAssertEqual(parsed, ["a.b": true, "c": false])
    }

    // MARK: 占用与只读

    func testDiskUsageIgnoresLinksAndDuplicates() throws {
        try write("\(root)/outside", size: 5_000_000)
        try write("\(root)/d/a", size: 1_000_000)
        try FileManager.default.linkItem(atPath: "\(root)/d/a", toPath: "\(root)/d/hard")
        try link("\(root)/d/soft", to: "\(root)/outside")
        let size = DiskUsage.measure("\(root)/d")
        XCTAssertTrue(size.complete)
        XCTAssertTrue((1_000_000..<1_100_000).contains(size.bytes), "\(size.bytes)")
    }

    func testScanChangesNothing() throws {
        try installApp("A", "a", used: daysAgo(100))
        try write("\(home)/.a/file")
        try link("\(root)/bin/a", to: "\(root)/nowhere")
        func snapshot() throws -> [String] {
            try FileManager.default.subpathsOfDirectory(atPath: root).sorted().map { path in
                let info = try FileManager.default.attributesOfItem(atPath: "\(root)/\(path)")
                return "\(path) \(info[.modificationDate]!) \(info[.size]!) \(info[.posixPermissions]!)"
            }
        }
        let before = try snapshot()
        _ = scan(rule("a", bundle: "a", executables: [.init(name: "a", mustResolveTo: [])], data: [data("~/.a")]))
        XCTAssertEqual(try snapshot(), before)
    }
}
