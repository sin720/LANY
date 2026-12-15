// SPDX-License-Identifier: GPL-3.0-only
import XCTest

@testable import KeepSomeCore

/// 假系统：记录 launchctl 调用，并模拟登录项列表。
private final class FakeSystem: @unchecked Sendable {
    var calls: [[String]] = []
    var loaded: Set<String> = []
    var disabled: [String: Bool] = [:]
    var logins: [LoginItem]? = []
    var acceptsDisable = true
    var appRegistered: Set<String> = []   // 系统会假装删除成功的登录项
    var missing: Set<String> = []

    var system: AutostartSystem {
        AutostartSystem(
            launchctl: { [self] arguments in
                if arguments[0] != "print" { calls.append(arguments) }
                let label = arguments.last!.split(separator: "/").last.map(String.init)!.replacingOccurrences(of: ".plist", with: "")
                switch arguments[0] {
                case "print": return loaded.contains(label) ? 0 : 113
                case "disable": if acceptsDisable { disabled[label] = true }
                case "enable": disabled[label] = false
                case "bootout": loaded.remove(label)
                case "bootstrap": if disabled[label] == true { return 5 }; loaded.insert(label)
                default: XCTFail("没料到的命令：\(arguments)")
                }
                return 0
            },
            disabledLabels: { [self] in disabled },
            loginItems: { [self] in logins },
            removeLoginItem: { [self] path in if !appRegistered.contains(path) { logins?.removeAll { $0.path == path } } },
            addLoginItem: { [self] path in logins?.append(LoginItem(name: "A", path: path)) },
            fileExists: { [self] in !missing.contains($0) },
            pause: {})
    }
}

final class AutostartTests: XCTestCase {
    private var directory: URL!
    private var records: URL { directory.appendingPathComponent("sub/autostart.json") }
    private let fake = FakeSystem()
    private var manager: AutostartManager {
        AutostartManager(system: fake.system, recordsURL: records, home: "/Users/x",
                         agentDirectories: ["/Users/x/Library/LaunchAgents", "/Library/LaunchAgents"])
    }
    private let login = AutostartItem(kind: .loginItem, label: "A", path: "/Applications/A.app", program: nil, programExists: true, disabled: nil, schedule: nil)
    private func agent(_ label: String = "a.b", path: String = "~/Library/LaunchAgents/a.b.plist") -> AutostartItem {
        AutostartItem(kind: .launchAgent, label: label, path: path, program: "/x", programExists: true, disabled: nil, schedule: nil)
    }

    override func setUp() { directory = FileManager.default.temporaryDirectory.appendingPathComponent("keepsome-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func assertThrows(_ expected: AutostartError, _ body: () throws -> Void, line: UInt = #line) {
        XCTAssertThrowsError(try body(), line: line) { XCTAssertEqual($0 as? AutostartError, expected, line: line) }
    }

    func testAgentRoundTrip() throws {
        fake.loaded = ["a.b"]
        try manager.disable(agent(), toolId: "t")
        XCTAssertEqual(fake.disabled["a.b"], true)
        XCTAssertFalse(fake.loaded.contains("a.b"))
        XCTAssertEqual(try manager.records().map(\.toolId), ["t"])
        try manager.restore(agent())
        XCTAssertEqual(fake.disabled["a.b"], false)
        XCTAssertTrue(fake.loaded.contains("a.b"))
        XCTAssertEqual(try manager.records().count, 0)
        XCTAssertEqual(fake.calls.map { $0[0] }, ["disable", "bootout", "enable", "bootstrap"])
        XCTAssertEqual(fake.calls.last?.last, "/Users/x/Library/LaunchAgents/a.b.plist")
    }

    func testAgentThatWasNotLoadedIsNotStartedOnRestore() throws {
        try manager.disable(agent(), toolId: "t")
        try manager.restore(agent())
        XCTAssertEqual(fake.calls.map { $0[0] }, ["disable", "enable"])
    }

    func testRefusedDisableLeavesNoRecord() throws {
        fake.acceptsDisable = false
        fake.loaded = ["a.b"]
        assertThrows(.notApplied) { try manager.disable(agent(), toolId: "t") }
        XCTAssertTrue(fake.loaded.contains("a.b"), "没停用成功时不能去停止服务")
        XCTAssertEqual(try manager.records().count, 0)
    }

    func testLoginItemRoundTrip() throws {
        fake.logins = [LoginItem(name: "A", path: "/Applications/A.app"), LoginItem(name: "B", path: "/Applications/B.app")]
        try manager.disable(login, toolId: "t")
        XCTAssertEqual(fake.logins?.map(\.name), ["B"])
        try manager.restore(login)
        XCTAssertEqual(fake.logins?.count, 2)
        XCTAssertEqual(try manager.records().count, 0)
    }

    func testAppRegisteredLoginItemIsReportedNotFaked() throws {
        fake.logins = [LoginItem(name: "A", path: "/Applications/A.app")]
        fake.appRegistered = ["/Applications/A.app"]
        assertThrows(.registeredByApp) { try manager.disable(login, toolId: "t") }
        XCTAssertEqual(try manager.records().count, 0)
    }

    func testUnsafeTargetsAreRefused() {
        var daemon = agent()
        daemon.kind = .launchDaemon
        for item in [daemon, agent(path: "/tmp/a.b.plist"), agent(path: "~/Library/LaunchAgents/../x.plist"), agent("a/b"), agent("-k")] {
            XCTAssertFalse(manager.canManage(item))
            assertThrows(.notManageable) { try manager.disable(item, toolId: "t") }
            assertThrows(.notManageable) { try manager.restore(item) }
        }
        XCTAssertEqual(fake.calls.count, 0)
    }

    func testNoPermissionAndMissingProgram() {
        fake.logins = nil
        assertThrows(.loginItemsUnreadable) { try manager.disable(login, toolId: "t") }
        fake.logins = []
        fake.missing = ["/Applications/A.app"]
        assertThrows(.programMissing) { try manager.restore(login) }
    }

    func testCorruptRecordsBlockChanges() throws {
        try FileManager.default.createDirectory(at: records.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{broken".utf8).write(to: records)
        assertThrows(.recordsUnreadable) { try manager.disable(agent(), toolId: "t") }
        XCTAssertEqual(fake.calls.count, 0)
        XCTAssertEqual(try String(contentsOf: records, encoding: .utf8), "{broken", "损坏的记录不能被覆盖")
    }
}

/// 在真实系统上验证，会临时添加测试用的启动项并在结束时删除。
/// 默认跳过，需要时用 KEEPSOME_SYSTEM_TESTS=1 运行。
final class AutostartSystemTests: XCTestCase {
    private let label = "local.keepsome.systemtest"
    private var directory: URL!
    private var plist: String { "\(NSHomeDirectory())/Library/LaunchAgents/\(label).plist" }
    private var app: String { directory.appendingPathComponent("KeepSome Test's \"App\".app").path }
    private var manager: AutostartManager {
        AutostartManager(system: .live, recordsURL: directory.appendingPathComponent("records.json"), home: NSHomeDirectory(),
                         agentDirectories: ["\(NSHomeDirectory())/Library/LaunchAgents"])
    }

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["KEEPSOME_SYSTEM_TESTS"] == "1", "默认不改动真实系统")
        let base = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(base) }
        directory = URL(fileURLWithPath: String(cString: base)).appendingPathComponent("keepsome-system-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: "\(app)/Contents/MacOS", withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        guard directory != nil else { return }
        _ = AutostartSystem.live.launchctl(["bootout", "gui/\(getuid())/\(label)"])
        _ = AutostartSystem.live.launchctl(["enable", "gui/\(getuid())/\(label)"])
        AutostartSystem.live.removeLoginItem(app)
        try? FileManager.default.removeItem(atPath: plist)
        try FileManager.default.removeItem(at: directory)
    }

    private func isLoaded() -> Bool { AutostartSystem.live.launchctl(["print", "gui/\(getuid())/\(label)"]) == 0 }

    func testRealBackgroundService() throws {
        let content: [String: Any] = ["Label": label, "ProgramArguments": ["/bin/sleep", "600"], "RunAtLoad": true, "KeepAlive": true]
        try PropertyListSerialization.data(fromPropertyList: content, format: .xml, options: 0).write(to: URL(fileURLWithPath: plist))
        XCTAssertEqual(AutostartSystem.live.launchctl(["bootstrap", "gui/\(getuid())", plist]), 0)
        let original = try Data(contentsOf: URL(fileURLWithPath: plist))
        let item = AutostartItem(kind: .launchAgent, label: label, path: plist, program: "/bin/sleep", programExists: true, disabled: nil, schedule: nil)

        try manager.disable(item, toolId: "test")
        XCTAssertFalse(isLoaded())
        XCTAssertNotEqual(AutostartSystem.live.launchctl(["bootstrap", "gui/\(getuid())", plist]), 0, "停用后重新登录也不能加载")
        try manager.restore(item)
        XCTAssertTrue(isLoaded())
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: plist)), original, "配置文件不应被改动")
    }

    func testRealLoginItem() throws {
        let info: [String: Any] = ["CFBundleIdentifier": label, "CFBundleExecutable": "x", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: URL(fileURLWithPath: "\(app)/Contents/Info.plist"))
        let before = try XCTUnwrap(AutostartSystem.live.loginItems(), "没有访问 System Events 的权限")
        AutostartSystem.live.addLoginItem(app)
        XCTAssertEqual(AutostartSystem.live.loginItems()?.count, before.count + 1)
        let item = AutostartItem(kind: .loginItem, label: "test", path: app, program: nil, programExists: true, disabled: nil, schedule: nil)

        try manager.disable(item, toolId: "test")
        XCTAssertEqual(AutostartSystem.live.loginItems(), before, "其他登录项不应受影响")
        try manager.restore(item)
        XCTAssertEqual(AutostartSystem.live.loginItems()?.contains { $0.path == app }, true)
        try manager.disable(item, toolId: "test")
        XCTAssertEqual(AutostartSystem.live.loginItems(), before)
    }
}
