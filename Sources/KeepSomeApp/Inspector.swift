// SPDX-License-Identifier: GPL-3.0-only
import KeepSomeCore
import SwiftUI

struct Inspector: View {
    let tool: ToolReport
    /// 工具 id 到名称，用来显示共用者和取代者。
    let names: [String: String]
    let isPlanning: Bool
    let clean: (ToolReport, CleanupMode) -> Void

    private let inset: CGFloat = 16

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(tool)
                if let retirement = tool.retirement, tool.isInstalled { retired(retirement) }
                usage(tool)
                installs(tool)
                storage(tool)
                oldVersions(tool)
                autostart(tool)
            }
            .padding(.bottom, 28)
        }
        // 换工具后回到顶部。
        .id(tool.id)
    }

    private func header(_ tool: ToolReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                // 应用图标四周有透明边，往左收一点才和文字对齐。
                ToolIcon(tool: tool, size: 40).padding(.leading, -3)
                Spacer()
                StatusLabel(status: tool.status)
            }
            Text(display: tool.name, 32).lineSpacing(-4).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(tool.statusReason).copy().quiet().lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            if !tool.cleanupModes.isEmpty {
                HStack(spacing: 8) {
                    ForEach(tool.cleanupModes, id: \.self) { mode in
                        Button(isPlanning ? L("正在统计…", "Measuring…") : "\(mode.title)…") { clean(tool, mode) }
                            .buttonStyle(BlockButtonStyle(prominent: mode == tool.cleanupModes.first))
                    }
                }
                .disabled(isPlanning).padding(.top, 4)
            }
        }
        .padding(.horizontal, inset).padding(.top, 16)
    }

    private func block(_ title: String, figure: String? = nil, note: String? = nil, @ViewBuilder content: () -> some View) -> some View {
        Block(title: title, figure: figure, note: note, inset: inset, size: 18, content: content)
    }

    private func retired(_ retirement: ToolRule.Retirement) -> some View {
        block(L("官方已停用", "Discontinued")) {
            Text(retirement.note).copy().fixedSize(horizontal: false, vertical: true).ruled(inset: inset, vertical: 9)
            if !retirement.replacedBy.isEmpty {
                field(L("后继产品", "Successor"), retirement.replacedBy.map { names[$0] ?? $0 }.listed())
            }
            field(L("停用时间", "Since"), retirement.since)
            if let url = URL(string: retirement.source) {
                Link(L("查看来源", "Source"), destination: url).buttonStyle(.wordLink).ruled(inset: inset, vertical: 7)
            }
        }
    }

    private func usage(_ tool: ToolReport) -> some View {
        block(L("使用情况", "Usage")) {
            field(L("上次打开", "Last opened"), Format.day(tool.lastUsed))
            if let change = tool.lastDataChange { field(L("数据最近变动", "Data last changed"), Format.day(change)) }
            if tool.runningProcesses > 0 { field(L("正在占用内存", "Memory in use"), Format.bytes(tool.memoryBytes)) }
        }
    }

    private func field(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).copy().quiet()
            Spacer(minLength: 8)
            Text(value).label(13).monospacedDigit().multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .ruled(inset: inset, vertical: 8)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func installs(_ tool: ToolReport) -> some View {
        if !tool.installs.isEmpty {
            block(L("安装", "Installed")) {
                ForEach(tool.installs, id: \.path) { item in
                    row(item.kind == .app ? L("应用", "App") : L("命令行工具", "Command-line tool"),
                        [item.version.map { L("版本 \($0)", "version \($0)") }, item.sourceTitle].compactMap { $0 }.joined(separator: L("，", ", ")), item.path)
                }
            }
        }
    }

    @ViewBuilder private func storage(_ tool: ToolReport) -> some View {
        let own = tool.paths.filter { $0.sharedWith.isEmpty }.sorted { $0.bytes > $1.bytes }
        let shared = tool.paths.filter { !$0.sharedWith.isEmpty }
        if !own.isEmpty {
            block(L("占用空间", "Disk Space"), figure: Format.bytes(tool.exclusiveBytes)) {
                ForEach(own, id: \.path) { row($0.kindTitle, size($0), $0.path) }
            }
        }
        if !shared.isEmpty {
            block(L("共用目录", "Shared Folders"), note: L("其他工具还在使用，不能随意删除，也没有计入占用。", "Other tools still use these. They should not be deleted and are not counted in the size.")) {
                ForEach(shared, id: \.path) { item in
                    row(L("与 \(item.sharedWith.map { names[$0] ?? $0 }.joined(separator: "、")) 共用", "Shared with \(item.sharedWith.map { names[$0] ?? $0 }.joined(separator: ", "))"), size(item), item.path)
                }
            }
        }
    }

    @ViewBuilder private func oldVersions(_ tool: ToolReport) -> some View {
        if !tool.oldVersions.isEmpty {
            block(L("旧版本", "Old Versions"), figure: Format.bytes(tool.oldVersionBytes)) {
                ForEach(tool.oldVersions, id: \.path) { row(($0.path as NSString).lastPathComponent, size($0), $0.path) }
            }
        }
    }

    @ViewBuilder private func autostart(_ tool: ToolReport) -> some View {
        if !tool.autostart.isEmpty {
            block(L("自启与后台", "Autostart & Background")) {
                ForEach(tool.autostart, id: \.self) { row($0.label, L("\($0.kindTitle)，\($0.stateTitle)", "\($0.kindTitle), \($0.stateTitle)"), $0.path) }
            }
        }
    }

    private func row(_ title: String, _ detail: String, _ path: String?) -> some View {
        PathRow(title: title, detail: detail, path: path).ruled(inset: inset, vertical: 8)
    }

    private func size(_ item: SizedPath) -> String { (item.complete ? "" : L("至少 ", "at least ")) + Format.bytes(item.bytes) }
}

struct PathRow: View {
    let title: String
    let detail: String
    let path: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).label(13).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(detail).copy(12).monospacedDigit().lineLimit(1)
            }
            if let path {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(path).copy(12).quiet().lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(path)
                    Spacer(minLength: 0)
                    Button(L("显示", "Show")) { revealInFinder(path) }.buttonStyle(.wordLink)
                        .help(L("在访达中显示", "Show in Finder")).accessibilityLabel(L("在访达中显示", "Show in Finder"))
                }
            }
        }
    }
}
