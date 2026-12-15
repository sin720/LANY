// SPDX-License-Identifier: GPL-3.0-only
import KeepSomeCore
import SwiftUI

struct Inspector: View {
    let tool: ToolReport?
    /// 工具 id 到名称，用来显示共用者和取代者。
    let names: [String: String]
    let isPlanning: Bool
    let clean: (ToolReport, CleanupMode) -> Void

    var body: some View {
        if let tool {
            Form {
                header(tool)
                if let retirement = tool.retirement, tool.isInstalled { retired(retirement) }
                usage(tool)
                installs(tool)
                storage(tool)
                oldVersions(tool)
                autostart(tool)
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView("选择一个工具", systemImage: "cursorarrow.click", description: Text("在列表里点选，查看它的详细情况"))
        }
    }

    private func header(_ tool: ToolReport) -> some View {
        Section {
            HStack(spacing: 12) {
                ToolIcon(tool: tool, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tool.name).font(.title3.weight(.semibold))
                    StatusLabel(status: tool.status)
                }
            }
            Text(tool.statusReason).foregroundStyle(.secondary)
            if !tool.cleanupModes.isEmpty {
                HStack {
                    ForEach(tool.cleanupModes, id: \.self) { mode in Button("\(mode.title)…") { clean(tool, mode) } }
                    if isPlanning { ProgressView().controlSize(.small) }
                }
                .disabled(isPlanning)
            }
        }
    }

    private func retired(_ retirement: ToolRule.Retirement) -> some View {
        Section("官方已停用") {
            Text(retirement.note)
            if !retirement.replacedBy.isEmpty {
                LabeledContent("后继产品", value: retirement.replacedBy.map { names[$0] ?? $0 }.joined(separator: "、"))
            }
            LabeledContent("停用时间", value: retirement.since)
            if let url = URL(string: retirement.source) { Link("查看来源", destination: url) }
        }
    }

    private func usage(_ tool: ToolReport) -> some View {
        Section("使用情况") {
            LabeledContent("上次打开", value: Format.day(tool.lastUsed))
            if let change = tool.lastDataChange { LabeledContent("数据最近变动", value: Format.day(change)) }
            if tool.runningProcesses > 0 {
                LabeledContent("正在占用内存", value: Format.bytes(tool.memoryBytes))
            }
        }
    }

    @ViewBuilder private func installs(_ tool: ToolReport) -> some View {
        if !tool.installs.isEmpty {
            Section("安装") {
                ForEach(tool.installs, id: \.path) { item in
                    PathRow(title: item.kind == .app ? "应用" : "命令行工具",
                            detail: [item.version.map { "版本 \($0)" }, item.sourceTitle].compactMap { $0 }.joined(separator: "，"),
                            path: item.path)
                }
            }
        }
    }

    @ViewBuilder private func storage(_ tool: ToolReport) -> some View {
        let own = tool.paths.filter { $0.sharedWith.isEmpty }.sorted { $0.bytes > $1.bytes }
        let shared = tool.paths.filter { !$0.sharedWith.isEmpty }
        if !own.isEmpty {
            Section("占用空间：\(Format.bytes(tool.exclusiveBytes))") {
                ForEach(own, id: \.path) { PathRow(title: $0.kindTitle, detail: size($0), path: $0.path) }
            }
        }
        if !shared.isEmpty {
            Section {
                ForEach(shared, id: \.path) { item in
                    PathRow(title: "与 \(item.sharedWith.map { names[$0] ?? $0 }.joined(separator: "、")) 共用",
                            detail: size(item), path: item.path)
                }
            } header: {
                Text("共用目录")
            } footer: {
                Text("其他工具还在使用，不能随意删除，也没有计入占用。")
            }
        }
    }

    @ViewBuilder private func oldVersions(_ tool: ToolReport) -> some View {
        if !tool.oldVersions.isEmpty {
            Section("旧版本：\(Format.bytes(tool.oldVersionBytes))") {
                ForEach(tool.oldVersions, id: \.path) { item in
                    PathRow(title: (item.path as NSString).lastPathComponent, detail: size(item), path: item.path)
                }
            }
        }
    }

    @ViewBuilder private func autostart(_ tool: ToolReport) -> some View {
        if !tool.autostart.isEmpty {
            Section("开机自启与后台服务") {
                ForEach(tool.autostart, id: \.self) { item in
                    PathRow(title: item.label, detail: "\(item.kindTitle)，\(item.stateTitle)", path: item.path)
                }
            }
        }
    }

    private func size(_ item: SizedPath) -> String { (item.complete ? "" : "至少 ") + Format.bytes(item.bytes) }
}

struct PathRow: View {
    let title: String
    let detail: String
    let path: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(detail).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
                if let path {
                    Text(path).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(path)
                }
            }
            if let path {
                Button { revealInFinder(path) } label: { Image(systemName: "folder") }
                    .buttonStyle(.borderless).help("在访达中显示").accessibilityLabel("在访达中显示")
            }
        }
    }
}
