// SPDX-License-Identifier: GPL-3.0-only
import KeepSomeCore
import SwiftUI

let idleDayOptions = [30, 60, 90, 180]

struct ContentView: View {
    @Bindable var model: AppModel
    @Binding var idleDays: Int
    @Binding var checkLoginItems: Bool
    @State private var showInspector = true

    private struct Settings: Equatable {
        var idleDays: Int
        var loginItems: Bool
    }

    var body: some View {
        NavigationSplitView {
            Sidebar(model: model)
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            main
                .inspector(isPresented: Binding(get: { showInspector && hasDetails }, set: { if hasDetails { showInspector = $0 } })) {
                    Inspector(tool: model.selectedTool, names: model.ruleNames, isPlanning: model.isPlanning) { tool, mode in
                        Task { await model.prepareCleanup(tool, mode: mode) }
                    }
                        .inspectorColumnWidth(min: 280, ideal: 320, max: 420)
                }
        }
        .sheet(item: $model.cleanup) { session in
            CleanupSheet(session: session) {
                await model.executeCleanup(session)
            } close: {
                model.cleanup = nil
                // 没有执行时列表不会变，不用重新扫描。
                if case .finished = session.phase { Task { await model.scan(idleDays: idleDays, loginItems: checkLoginItems) } }
            }
        }
        .alert("有内容没能放回", isPresented: Binding(get: { !model.putBackProblems.isEmpty }, set: { if !$0 { model.putBackProblems = [] } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(model.putBackProblems.joined(separator: "\n"))
        }
        .searchable(text: $model.search, placement: .toolbar, prompt: "搜索名称或用途")
        .toolbar { toolbar }
        .task(id: Settings(idleDays: idleDays, loginItems: checkLoginItems)) {
            await model.scan(idleDays: idleDays, loginItems: checkLoginItems)
        }
    }

    /// 建议、自启、清理记录和未收录页面没有可看的详情，不占位置。
    private var hasDetails: Bool {
        if case .filter = model.sidebar { return true }
        return false
    }

    @ViewBuilder private var main: some View {
        if let report = model.report {
            if model.sidebar == .unlisted {
                UnlistedView(apps: report.unlistedApps)
            } else if model.sidebar == .advice {
                AdviceView(model: model, report: report)
            } else if model.sidebar == .history {
                HistoryView(model: model) { await model.scan(idleDays: idleDays, loginItems: checkLoginItems) }
            } else if model.sidebar == .autostart {
                AutostartView(model: model, report: report, idleDays: idleDays, checkLoginItems: $checkLoginItems)
            } else {
                VStack(spacing: 0) {
                    SummaryHeader(report: report, kept: model.keptAdvice, filter: model.filter, idleDays: report.idleDays)
                    Divider()
                    ToolTable(model: model)
                }
            }
        } else if let message = model.errorMessage {
            ContentUnavailableView("扫描失败", systemImage: "exclamationmark.triangle", description: Text(message))
        } else {
            ProgressView("正在扫描…").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem {
            Picker("闲置标准", selection: $idleDays) {
                ForEach(idleDayOptions, id: \.self) { Text("\($0) 天没用算闲置").tag($0) }
            }
            .help("超过多少天没打开算闲置")
        }
        ToolbarItem {
            Button {
                Task { await model.scan(idleDays: idleDays, loginItems: checkLoginItems) }
            } label: {
                if model.isScanning {
                    ProgressView().controlSize(.small)
                } else {
                    Label("重新扫描", systemImage: "arrow.clockwise")
                }
            }
            .disabled(model.isScanning)
            .help("重新扫描（⌘R）")
        }
        ToolbarItem {
            Button { showInspector.toggle() } label: { Label("详情", systemImage: "sidebar.right") }
                .disabled(!hasDetails)
                .help("显示或隐藏详情")
        }
    }
}

struct Sidebar: View {
    @Bindable var model: AppModel

    var body: some View {
        List(selection: $model.sidebar) {
            row(.all)
            Label("去留建议", systemImage: "checklist")
                .badge(model.report?.advice().filter { !model.keptAdvice.contains($0.id) }.count ?? 0)
                .tag(SidebarItem.advice)
            Section("值得看看") { ForEach([ToolFilter.idle, .leftover, .retired, .oldVersions], id: \.self, content: row) }
            Section("后台") {
                row(.running)
                Label("开机自启", systemImage: "power")
                    .badge(model.report?.autostartEntries.filter(\.item.isEffective).count ?? 0)
                    .tag(SidebarItem.autostart)
            }
            Section("用途") {
                ForEach(ToolCategory.allCases.filter { count(.category($0)) > 0 }, id: \.self) { row(.category($0)) }
            }
            Section("其他") {
                row(.unknown)
                Label("规则库未收录", systemImage: "tray").badge(model.report?.unlistedApps.count ?? 0)
                    .tag(SidebarItem.unlisted)
                Label("清理记录", systemImage: "arrow.uturn.backward.circle").badge(model.history.count).tag(SidebarItem.history)
            }
        }
    }

    private func row(_ filter: ToolFilter) -> some View {
        Label(filter.title, systemImage: filter.symbol).badge(count(filter)).tag(SidebarItem.filter(filter))
    }
    private func count(_ filter: ToolFilter) -> Int { model.report?.tools(matching: filter).count ?? 0 }
}

struct SummaryHeader: View {
    let report: ScanReport
    let kept: Set<Advice.ID>
    let filter: ToolFilter
    let idleDays: Int

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 3) {
                Text(filter.title).font(.title2.weight(.semibold))
                Text(filter.explanation(idleDays: idleDays)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            if filter == .all {
                figure("可以考虑清理", report.reviewBytes(keeping: kept))
                figure("现在占用内存", report.memory(for: .all))
            } else if filter == .running {
                figure("现在占用内存", report.memory(for: filter))
            } else {
                figure("占用空间", report.bytes(for: filter))
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    private func figure(_ title: String, _ bytes: Int64) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(Format.bytes(bytes)).font(.title2.weight(.semibold)).monospacedDigit()
            Text(title).foregroundStyle(.secondary)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// 数字列第一次点击时从大到小排，空值自然排到最后。
struct LargestFirst: SortComparator {
    var order: SortOrder = .forward

    func compare(_ lhs: Int64, _ rhs: Int64) -> ComparisonResult {
        if lhs == rhs { return .orderedSame }
        return (lhs > rhs) == (order == .forward) ? .orderedAscending : .orderedDescending
    }
}

struct ToolRow: Identifiable {
    let tool: ToolReport
    /// 当前分组下显示的占用，排序也用它。
    let bytes: Int64

    var id: ToolReport.ID { tool.id }
    var autostartCount: Int64 { Int64(tool.effectiveAutostart.count) }
    var lastUsedKey: Int64 { tool.lastUsed.map { Int64($0.timeIntervalSince1970) } ?? .min }
}

struct ToolTable: View {
    @Bindable var model: AppModel
    @State private var order = [KeyPathComparator(\ToolRow.bytes, comparator: LargestFirst())]

    var body: some View {
        let rows = model.visibleTools.map { ToolRow(tool: $0, bytes: $0.bytes(for: model.filter)) }.sorted(using: order)
        Table(rows, selection: $model.selection, sortOrder: $order) {
            TableColumn("名称", value: \.tool.name, comparator: .localizedStandard) { row in
                let tool = row.tool
                HStack(spacing: 8) {
                    ToolIcon(tool: tool)
                    Text(tool.name).lineLimit(1)
                    if tool.matches(.retired) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("官方已停用")
                    }
                }
            }
            .width(min: 140, ideal: 170)
            TableColumn("状态", value: \.tool.status.rank) { StatusLabel(status: $0.tool.status) }.width(min: 72, ideal: 76)
            TableColumn("上次使用", value: \.lastUsedKey, comparator: LargestFirst()) { row in
                let tool = row.tool
                Text(tool.lastUsed.map(Format.relative) ?? "无记录")
                    .foregroundStyle(tool.lastUsed == nil ? .secondary : .primary)
                    .help(Format.day(tool.lastUsed))
            }
            .width(min: 70, ideal: 78)
            TableColumn("占用", value: \.bytes, comparator: LargestFirst()) { row in
                Text(Format.bytes(row.bytes)).monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 68, ideal: 74)
            TableColumn("内存", value: \.tool.memoryBytes, comparator: LargestFirst()) { row in
                Text(Format.bytes(row.tool.memoryBytes)).monospacedDigit()
                    .foregroundStyle(row.tool.memoryBytes == 0 ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 68, ideal: 74)
            TableColumn("自启", value: \.autostartCount, comparator: LargestFirst()) { row in
                Text(row.autostartCount > 0 ? "\(row.autostartCount) 项" : "—")
                    .foregroundStyle(row.autostartCount == 0 ? .secondary : .primary)
            }
            .width(min: 36, ideal: 42)
        }
        .contextMenu(forSelectionType: ToolReport.ID.self) { ids in
            if let tool = rows.first(where: { ids.contains($0.id) })?.tool,
                let path = tool.installs.first?.path ?? tool.paths.first?.path {
                Button("在访达中显示") { revealInFinder(path) }
                Divider()
                ForEach(tool.cleanupModes, id: \.self) { mode in
                    Button("\(mode.title)…") { Task { await model.prepareCleanup(tool, mode: mode) } }
                }
            }
        }
        .overlay {
            if rows.isEmpty {
                if model.search.isEmpty {
                    ContentUnavailableView("这里没有内容", systemImage: "checkmark.circle", description: Text("没有符合条件的 AI 工具"))
                } else {
                    ContentUnavailableView.search(text: model.search)
                }
            }
        }
    }
}

struct UnlistedView: View {
    let apps: [UnlistedApp]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("规则库未收录").font(.title2.weight(.semibold))
                Text("名称或标识像 AI 工具，但规则库还不认识，所以没有统计").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Divider()
            List(apps, id: \.path) { app in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name)
                        Text(app.bundleId).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Spacer()
                    Button("在访达中显示") { revealInFinder(app.path) }
                }
                .padding(.vertical, 4)
            }
        }
    }
}
