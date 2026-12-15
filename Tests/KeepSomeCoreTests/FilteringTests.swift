// SPDX-License-Identifier: GPL-3.0-only
import XCTest

@testable import KeepSomeCore

final class FilteringTests: XCTestCase {
    private func tool(
        _ id: String, _ status: UsageStatus, size: Int64, old: Int64 = 0, memory: Int64 = 0, installed: Bool = true,
        retired: Bool = false, autostart: [AutostartItem] = []
    ) -> ToolReport {
        ToolReport(
            id: id, name: "Tool \(id)", category: id == "chat" ? .chat : .coding, status: status,
            installs: installed ? [.init(kind: .app, path: "/Applications/\(id).app", version: nil, source: .direct)] : [],
            paths: [.init(path: "~/.\(id)", kind: "data", bytes: size, sharedWith: [], complete: true),
                    .init(path: "~/.shared", kind: "data", bytes: 9_999, sharedWith: ["x"], complete: true)],
            oldVersions: old > 0 ? [.init(path: "~/.\(id)/versions/1", kind: "old-version", bytes: old, sharedWith: [], complete: true)] : [],
            brokenLinks: [], runningProcesses: memory > 0 ? 1 : 0, memoryBytes: memory, autostart: autostart,
            retirement: retired ? .init(since: "2026", replacedBy: [], note: "", source: "https://x") : nil, notes: [])
    }
    private func report(_ tools: ToolReport...) -> ScanReport {
        ScanReport(generatedAt: .now, idleDays: 60, loginItemsChecked: false, rulesUpdated: "", tools: tools, unlistedApps: [])
    }

    func testReviewBytesCountsEachToolOnce() {
        let value = report(
            tool("a", .idle, size: 100, old: 30, retired: true),   // 同时闲置、停用、有旧版本，只算一次
            tool("b", .leftover, size: 50, installed: false),
            tool("c", .active, size: 1_000, old: 7),                // 在用的工具只算旧版本
            tool("d", .active, size: 20, retired: true),
            tool("e", .unknown, size: 5_000)                        // 拿不准的不计入
        ).reviewBytes()
        XCTAssertEqual(value, 100 + 50 + 7 + 20)
    }

    func testFilters() {
        let dead = AutostartItem(kind: .launchAgent, label: "x", path: nil, program: "/gone", programExists: false, disabled: nil, schedule: nil)
        let live = AutostartItem(kind: .loginItem, label: "y", path: nil, program: nil, programExists: true, disabled: nil, schedule: nil)
        let value = report(
            tool("a", .active, size: 10, old: 3, memory: 40, autostart: [live]),
            tool("b", .idle, size: 20, autostart: [dead]),
            tool("chat", .leftover, size: 30, installed: false, retired: true))
        func ids(_ filter: ToolFilter) -> [String] { value.tools(matching: filter).map(\.id) }
        XCTAssertEqual(ids(.all).count, 3)
        XCTAssertEqual(ids(.idle), ["b"])
        XCTAssertEqual(value.autostartEntries.map(\.item.isEffective), [true, false], "程序已不在的启动项不算自启")
        XCTAssertEqual(ids(.running), ["a"])
        XCTAssertEqual(ids(.retired), [], "已经卸载的不用再提醒停用")
        XCTAssertEqual(ids(.category(.chat)), ["chat"])
        XCTAssertEqual(value.bytes(for: .oldVersions), 3)
        XCTAssertEqual(value.bytes(for: .all), 60, "共用目录不计入")
        XCTAssertEqual(value.memory(for: .running), 40)
    }

    func testSearch() {
        let value = report(tool("a", .active, size: 1), tool("chat", .active, size: 1))
        XCTAssertEqual(value.tools(matching: .all, search: " TOOL A ").map(\.id), ["a"])
        XCTAssertEqual(value.tools(matching: .all, search: "聊天").map(\.id), ["chat"])
        XCTAssertEqual(value.tools(matching: .category(.chat), search: "tool a").count, 0)
    }
}
