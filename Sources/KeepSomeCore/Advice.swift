// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// 一条去留建议。每个工具最多一条，取理由最充分的那个。
public struct Advice: Identifiable, Sendable {
    public enum Reason: String, CaseIterable, Sendable {
        case retired      // 官方已停用或被取代
        case leftover     // 工具不在了，数据还在
        case idle         // 很久没用
        case oldVersions  // 工具还留着，只清理旧版本

        public var title: String {
            switch self {
            case .retired: return "官方已停用"
            case .leftover: return "疑似残留"
            case .idle: return "很久没用"
            case .oldVersions: return "旧版本"
            }
        }
        public var cleanupMode: CleanupMode {
            switch self {
            case .retired, .idle: return .uninstall
            case .leftover: return .leftover
            case .oldVersions: return .oldVersions
            }
        }
    }

    public let tool: ToolReport
    public let reason: Reason
    public let bytes: Int64
    /// 判断依据。只写查得到的事实，不评价工具好坏。
    public let evidence: [String]

    /// 记住“留下”时用它。理由变了就是新的建议，会再次出现。
    public var id: String { "\(tool.id)|\(reason.rawValue)" }
}

/// 用途相同的已安装工具，放在一起由用户自己比较。
public struct Comparison: Identifiable, Sendable {
    public let title: String
    public let category: ToolCategory
    public let tools: [ToolReport]
    public var id: String { title }
}

extension ToolReport {
    var adviceReason: Advice.Reason? {
        if status == .store { return nil }
        if matches(.retired) { return .retired }
        if status == .leftover { return .leftover }
        if status == .idle { return .idle }
        return oldVersions.isEmpty ? nil : .oldVersions
    }

    /// 编程类太宽，有窗口的和纯命令行的分开比较。
    var comparisonTitle: String {
        guard category == .coding else { return category.title }
        return installs.contains { $0.kind == .app } ? "编程应用" : "编程命令行工具"
    }
}

extension ScanReport {
    /// 按理由分组、组内从大到小。使用情况未知的工具不给建议。
    public func advice(names: [String: String] = [:]) -> [Advice] {
        let names = names.merging(tools.map { ($0.id, $0.name) }) { $1 }
        let all = tools.compactMap { tool -> Advice? in
            guard let reason = tool.adviceReason else { return nil }
            return Advice(tool: tool, reason: reason, bytes: tool.bytes(for: reason == .oldVersions ? .oldVersions : .all),
                          evidence: evidence(for: tool, reason: reason, names: names))
        }
        return Advice.Reason.allCases.flatMap { reason in
            all.filter { $0.reason == reason }.sorted { ($0.bytes, $1.tool.name) > ($1.bytes, $0.tool.name) }
        }
    }

    public var comparisons: [Comparison] {
        let installed = tools.filter { $0.isInstalled && $0.status != .store }
        return Dictionary(grouping: installed, by: \.comparisonTitle).filter { $0.value.count > 1 }.map { title, tools in
            Comparison(title: title, category: tools[0].category, tools: tools.sorted {
                // 有使用记录的在前，越近越靠前；没有记录的按占用排。
                ($0.lastUsed ?? .distantPast, $0.exclusiveBytes) > ($1.lastUsed ?? .distantPast, $1.exclusiveBytes)
            })
        }
        .sorted { ($0.tools.count, $1.title) > ($1.tools.count, $0.title) }
    }

    private func evidence(for tool: ToolReport, reason: Advice.Reason, names: [String: String]) -> [String] {
        var lines: [String] = []
        switch reason {
        case .retired:
            guard let retirement = tool.retirement else { break }
            lines.append("\(retirement.since)：\(retirement.note)")
            for id in retirement.replacedBy {
                let installed = tools.contains { $0.id == id && $0.isInstalled }
                lines.append("后继产品 \(names[id] ?? id) \(installed ? "已经装在这台 Mac 上" : "还没有安装")。")
            }
            if tool.status == .active { lines.append("你近期还在用，卸载前请先迁移需要的数据。") }
        case .leftover:
            lines.append("没有找到应用或命令，但数据还在。如果应用在外置硬盘上，请先连接再扫描。")
            if !tool.brokenLinks.isEmpty { lines.append("还留着失效的命令：\(tool.brokenLinks.joined(separator: "、"))。") }
        case .idle:
            if let used = tool.lastUsed {
                let days = Calendar.current.dateComponents([.day], from: used, to: generatedAt).day ?? 0
                lines.append("已经 \(days) 天没有打开，没有在运行。")
            }
            let used = tools.filter { $0.id != tool.id && $0.status == .active && $0.isInstalled && $0.comparisonTitle == tool.comparisonTitle }
                .sorted { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }.map(\.name)
            if !used.isEmpty {
                lines.append("同类里近期在用：\(used.prefix(3).joined(separator: "、"))\(used.count > 3 ? " 等 \(used.count) 个" : "")。")
            }
        case .oldVersions:
            lines.append("更新后留下 \(tool.oldVersions.count) 个旧版本，清理后不影响正在用的版本。")
        }
        if reason != .oldVersions, tool.runningProcesses > 0 { lines.append("现在正在运行，卸载前需要先退出。") }
        return lines
    }
}
