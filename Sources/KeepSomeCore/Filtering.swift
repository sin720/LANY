// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum ToolFilter: Hashable, Sendable {
    case all
    case idle, leftover, retired, oldVersions
    case running, unknown
    case category(ToolCategory)
}

extension ToolReport {
    public var isInstalled: Bool { !installs.isEmpty }
    public var effectiveAutostart: [AutostartItem] { autostart.filter(\.isEffective) }

    public func matches(_ filter: ToolFilter) -> Bool {
        switch filter {
        case .all: return true
        case .idle: return status == .idle
        case .leftover: return status == .leftover
        case .retired: return retirement != nil && isInstalled
        case .oldVersions: return !oldVersions.isEmpty
        case .running: return runningProcesses > 0
        case .unknown: return status == .unknown
        case .category(let value): return category == value
        }
    }

    /// 在某个筛选下值得关注的占用。旧版本只算旧版本本身，不算整个工具。
    public func bytes(for filter: ToolFilter) -> Int64 {
        filter == .oldVersions ? oldVersionBytes : exclusiveBytes
    }
}

extension ScanReport {
    public func tools(matching filter: ToolFilter, search: String = "") -> [ToolReport] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return tools.filter { tool in
            tool.matches(filter)
                && (query.isEmpty || tool.name.localizedCaseInsensitiveContains(query)
                    || tool.category.title.localizedCaseInsensitiveContains(query)
                    || tool.installs.contains { $0.path.localizedCaseInsensitiveContains(query) })
        }
    }

    public func bytes(for filter: ToolFilter) -> Int64 {
        tools.filter { $0.matches(filter) }.reduce(0) { $0 + $1.bytes(for: filter) }
    }

    /// 可以考虑清理的总量：闲置、残留和已停用的工具算全部专属占用，其余只算旧版本。
    /// 用户决定留下的建议不计入。
    public func reviewBytes(keeping kept: Set<Advice.ID> = []) -> Int64 {
        advice().filter { !kept.contains($0.id) }.reduce(0) { $0 + $1.bytes }
    }

    public func memory(for filter: ToolFilter) -> Int64 {
        tools.filter { $0.matches(filter) }.reduce(0) { $0 + $1.memoryBytes }
    }
}

/// 自启管理页的一行。
public struct AutostartEntry: Identifiable, Sendable {
    public let tool: ToolReport
    public let item: AutostartItem
    public var id: String { "\(item.kind.rawValue)|\(item.path ?? "")|\(item.label)" }
}

extension ScanReport {
    /// 没有启动程序的空配置不会运行，不列出来。
    public var autostartEntries: [AutostartEntry] {
        tools.flatMap { tool in
            tool.autostart.filter { $0.kind == .loginItem || $0.program != nil }.map { AutostartEntry(tool: tool, item: $0) }
        }
    }
}
