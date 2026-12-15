// SPDX-License-Identifier: GPL-3.0-only
import XCTest

@testable import KeepSomeCore

final class AdviceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func tool(
        _ id: String, _ status: UsageStatus, size: Int64 = 10, old: Int64 = 0, usedDaysAgo: Int? = nil, kind: InstallRecord.Kind? = .app,
        category: ToolCategory = .chat, running: Int = 0, replacedBy: [String]? = nil
    ) -> ToolReport {
        ToolReport(
            id: id, name: id.uppercased(), category: category, status: status,
            installs: kind.map { [.init(kind: $0, path: "/x/\(id)", version: nil, source: .direct)] } ?? [],
            lastUsed: usedDaysAgo.map { now.addingTimeInterval(-86_400 * Double($0) - 60) },
            paths: [.init(path: "~/.\(id)", kind: "data", bytes: size, sharedWith: [], complete: true)],
            oldVersions: old > 0 ? [.init(path: "~/.\(id)/versions/1", kind: "old-version", bytes: old, sharedWith: [], complete: true)] : [],
            brokenLinks: [], runningProcesses: running, memoryBytes: 0, autostart: [],
            retirement: replacedBy.map { .init(since: "2026-01-01", replacedBy: $0, note: "已停止服务。", source: "https://x") }, notes: [])
    }
    private func report(_ tools: ToolReport...) -> ScanReport {
        ScanReport(generatedAt: now, idleDays: 60, loginItemsChecked: false, rulesUpdated: "", tools: tools, unlistedApps: [])
    }

    func testEachToolGetsOneReasonInOrder() {
        let advice = report(
            tool("old", .active, size: 100, old: 5), tool("small", .idle, size: 1), tool("big", .idle, size: 9),
            tool("gone", .leftover, kind: nil), tool("dead", .idle, old: 3, replacedBy: []),
            tool("busy", .active), tool("odd", .unknown), tool("models", .store)
        ).advice()
        XCTAssertEqual(advice.map(\.tool.id), ["dead", "gone", "big", "small", "old"], "在用、未知和共用仓库不给建议")
        XCTAssertEqual(advice.map(\.reason), [.retired, .leftover, .idle, .idle, .oldVersions])
        XCTAssertEqual(advice.last?.bytes, 5, "还在用的工具只算旧版本")
        XCTAssertEqual(advice.map(\.reason.cleanupMode), [.uninstall, .leftover, .uninstall, .uninstall, .oldVersions])
    }

    func testRetiredEvidenceNamesSuccessor() {
        let value = report(tool("dead", .active, running: 1, replacedBy: ["next", "other"]), tool("next", .active))
        XCTAssertEqual(value.advice(names: ["other": "Other App"])[0].evidence, [
            "2026-01-01：已停止服务。", "后继产品 NEXT 已经装在这台 Mac 上。", "后继产品 Other App 还没有安装。",
            "你近期还在用，卸载前请先迁移需要的数据。", "现在正在运行，卸载前需要先退出。",
        ])
    }

    func testIdleEvidenceMentionsOnlySimilarToolsInUse() {
        let value = report(
            tool("idle", .idle, usedDaysAgo: 100), tool("used", .active, usedDaysAgo: 1), tool("odd", .unknown),
            tool("dev", .active, usedDaysAgo: 0, category: .coding))
        XCTAssertEqual(value.advice()[0].evidence, ["已经 100 天没有打开，没有在运行。", "同类里近期在用：USED。"])
    }

    func testKeptAdviceIsExcludedUntilReasonChanges() {
        let idle = report(tool("a", .idle, size: 7), tool("b", .idle, size: 2))
        let kept: Set<Advice.ID> = [idle.advice()[0].id]
        XCTAssertEqual(idle.reviewBytes(), 9)
        XCTAssertEqual(idle.reviewBytes(keeping: kept), 2)
        XCTAssertEqual(report(tool("a", .idle, size: 7, replacedBy: [])).reviewBytes(keeping: kept), 7, "后来官方停用，要再提醒一次")
    }

    func testComparisonsSplitCodingAndSkipSingles() {
        let groups = report(
            tool("ide1", .active, usedDaysAgo: 9, category: .coding), tool("ide2", .active, usedDaysAgo: 2, category: .coding),
            tool("ide3", .unknown, category: .coding), tool("cli1", .unknown, size: 1, kind: .cli, category: .coding),
            tool("cli2", .unknown, size: 2, kind: .cli, category: .coding), tool("chat", .active),
            tool("gone", .leftover, kind: nil)
        ).comparisons
        XCTAssertEqual(groups.map(\.title), ["编程应用", "编程命令行工具"], "已经卸载的和没有同类的不比较")
        XCTAssertEqual(groups[0].tools.map(\.id), ["ide2", "ide1", "ide3"])
        XCTAssertEqual(groups[1].tools.map(\.id), ["cli2", "cli1"])
    }
}
