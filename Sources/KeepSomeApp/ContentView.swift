// SPDX-License-Identifier: GPL-3.0-only
import KeepSomeCore
import SwiftUI

let idleDayOptions = [30, 60, 90, 180]

struct ContentView: View {
    @Bindable var model: AppModel
    @Binding var idleDays: Int
    @Binding var checkLoginItems: Bool
    let showSidebar: Bool
    @State private var showInspector = true

    private struct Settings: Equatable {
        var idleDays: Int
        var loginItems: Bool
    }

    var body: some View {
        Group {
            if let report = model.report {
                VStack(spacing: 0) {
                    Masthead(heading: PageHeading(model: model, report: report))
                    HStack(spacing: 0) {
                        if showSidebar {
                            IndexColumn(model: model, report: report).frame(width: 236)
                            Rule(vertical: true)
                        }
                        VStack(spacing: 0) {
                            controls
                            Rule()
                            page(report)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        if showInspector, let tool = model.selectedTool {
                            Rule(vertical: true)
                            Inspector(tool: tool, names: model.ruleNames, isPlanning: model.isPlanning) { tool, mode in
                                Task { await model.prepareCleanup(tool, mode: mode) }
                            }
                            .frame(width: 316)
                        }
                    }
                }
            } else if let message = model.errorMessage {
                Cover(title: "扫描失败", note: message) { Task { await rescan() } }
            } else {
                Cover(title: "正在扫描", note: "只读取应用和文件的信息，不联网，也不读取聊天内容")
            }
        }
        .background(Color.ground)
        .foregroundStyle(Color.ink)
        .tint(.ink)
        .ignoresSafeArea()
        .sheet(item: $model.cleanup) { session in
            CleanupSheet(session: session) {
                await model.executeCleanup(session)
            } close: {
                model.cleanup = nil
                // 没有执行时列表不会变，不用重新扫描。
                if case .finished = session.phase { Task { await rescan() } }
            }
        }
        .alert("有内容没能放回", isPresented: Binding(get: { !model.putBackProblems.isEmpty }, set: { if !$0 { model.putBackProblems = [] } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(model.putBackProblems.joined(separator: "\n"))
        }
        .task(id: Settings(idleDays: idleDays, loginItems: checkLoginItems)) { await rescan() }
    }

    private func rescan() async { await model.scan(idleDays: idleDays, loginItems: checkLoginItems) }

    /// 没选工具时详情栏不占位置，列表可以显示全部列。
    private var hasDetails: Bool { model.selectedTool != nil }

    @ViewBuilder private func page(_ report: ScanReport) -> some View {
        switch model.sidebar {
        case .unlisted: UnlistedView(apps: report.unlistedApps)
        case .advice: AdviceView(model: model, report: report)
        case .history: HistoryView(model: model) { await rescan() }
        case .autostart: AutostartView(model: model, report: report, idleDays: idleDays, checkLoginItems: $checkLoginItems)
        case .filter, nil: ToolTable(model: model)
        }
    }

    private var controls: some View {
        HStack(spacing: 20) {
            SearchField(text: $model.search, requests: model.searchRequests)
            Menu {
                Picker("闲置标准", selection: $idleDays) {
                    ForEach(idleDayOptions, id: \.self) { Text("\($0) 天没用算闲置").tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Text("\(idleDays) 天没用算闲置")
            }
            .menuStyle(.button).buttonStyle(.wordLink).menuIndicator(.hidden).fixedSize()
            .help("超过多少天没打开算闲置")
            Button(model.isScanning ? "正在扫描…" : "重新扫描") { Task { await rescan() } }
                .buttonStyle(.word).disabled(model.isScanning).help("重新扫描（⌘R）")
            if hasDetails {
                Button(showInspector ? "收起详情" : "展开详情") { showInspector.toggle() }.buttonStyle(.word)
            }
        }
        .padding(.horizontal, 20).frame(height: 42)
    }
}

// MARK: 页头

struct PageHeading {
    struct Figure: Identifiable {
        let title: String
        let bytes: Int64
        var id: String { title }
    }
    var title: String
    var note: String
    var figures: [Figure] = []

    @MainActor init(model: AppModel, report: ScanReport) {
        let review = Figure(title: "可以考虑清理", bytes: report.reviewBytes(keeping: model.keptAdvice))
        switch model.sidebar {
        case .advice:
            title = "去留建议"
            note = "只根据使用记录和官方公告给出，去还是留由你决定"
            figures = [review]
        case .autostart:
            title = "开机自启"
            note = "登录后自动打开，或在后台定期运行的项目。停用只关掉自启，不会卸载应用"
        case .history:
            title = "清理记录"
            note = "清空废纸篓之前，移走的内容都可以放回原处"
        case .unlisted:
            title = "规则库未收录"
            note = "名称或标识像 AI 工具，但规则库还不认识，所以没有统计"
        case .filter, nil:
            let filter = model.filter
            title = filter.title
            note = filter.explanation(idleDays: report.idleDays)
            switch filter {
            case .all: figures = [review, Figure(title: "现在占用内存", bytes: report.memory(for: .all))]
            case .running: figures = [Figure(title: "现在占用内存", bytes: report.memory(for: filter))]
            default: figures = [Figure(title: "占用空间", bytes: report.bytes(for: filter))]
            }
        }
    }
}

struct Masthead: View {
    let heading: PageHeading

    var body: some View {
        HStack(alignment: .bottom, spacing: 24) {
            Text(heading.title).display(92).lineLimit(1).minimumScaleFactor(0.5)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, -14)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 0) {
                // 按标点断行，不在词中间折断。
                Text(heading.note.components(separatedBy: ["，", "。"]).joined(separator: "\n")).label(12).multilineTextAlignment(.trailing).lineSpacing(1)
                    .fixedSize()
                    .accessibilityLabel(heading.note)
                Spacer(minLength: 12)
                HStack(alignment: .bottom, spacing: 24) {
                    ForEach(heading.figures) { figure in
                        VStack(alignment: .trailing, spacing: 2) {
                            Tag(figure.title)
                            Text(Format.bytes(figure.bytes)).display(32).monospacedDigit()
                        }
                        .fixedSize()
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(.top, 20)
        }
        .foregroundStyle(Color.chalk)
        .padding(.horizontal, 20).padding(.bottom, 14)
        .frame(height: 164)
        .background { Hide() }
        // 页头没有可点的内容，整块都用来拖动窗口。
        .overlay { WindowDragArea().accessibilityHidden(true) }
    }
}

/// 首次扫描和扫描失败时的整页封面。
struct Cover: View {
    let title: String
    let note: String
    var retry: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(note).label(13).frame(maxWidth: 320, alignment: .trailing).multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
            Spacer()
            if let retry { Button("重新扫描", action: retry).buttonStyle(.blockProminent).padding(.bottom, 12) }
            Text(title).display(190).lineLimit(1).minimumScaleFactor(0.4).padding(.bottom, -30)
        }
        .foregroundStyle(Color.chalk)
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Hide() }
        .accessibilityElement(children: .contain)
    }
}

/// 没有标题栏，拖页头也能移动窗口。
private struct WindowDragArea: NSViewRepresentable {
    final class Area: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: event) }
        }
    }
    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ view: Area, context: Context) {}
}

struct SearchField: View {
    @Binding var text: String
    let requests: Int
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField("搜索", text: $text, prompt: Text("搜索名称或用途").foregroundStyle(Color.quiet))
                .textFieldStyle(.plain).copy(13).focused($focused)
                .onExitCommand { if text.isEmpty { focused = false } else { text = "" } }
            if !text.isEmpty { Button("清除") { text = "" }.buttonStyle(.word) }
        }
        .padding(.bottom, 5)
        .overlay(alignment: .bottom) { Rectangle().fill(focused ? Color.ink : .hairline).frame(height: focused ? 2 : 1) }
        .frame(maxWidth: .infinity)
        .onChange(of: requests) { focused = true }
    }
}

// MARK: 目录

struct IndexColumn: View {
    @Bindable var model: AppModel
    let report: ScanReport
    @FocusState private var focused: Bool

    private struct Entry: Identifiable {
        let item: SidebarItem
        let title: String
        let count: Int
        var id: SidebarItem { item }
    }
    private struct Group: Identifiable {
        let title: String
        let entries: [Entry]
        var id: String { title }
    }

    private func entry(_ filter: ToolFilter) -> Entry {
        Entry(item: .filter(filter), title: filter.title, count: report.tools(matching: filter).count)
    }

    private var groups: [Group] {
        [
            Group(title: "总览", entries: [
                entry(.all),
                Entry(item: .advice, title: "去留建议", count: report.advice().filter { !model.keptAdvice.contains($0.id) }.count),
            ]),
            Group(title: "值得看看", entries: [ToolFilter.idle, .leftover, .retired, .oldVersions].map(entry)),
            Group(title: "后台", entries: [
                entry(.running),
                Entry(item: .autostart, title: "开机自启", count: report.autostartEntries.filter(\.item.isEffective).count),
            ]),
            Group(title: "用途", entries: ToolCategory.allCases.map { entry(.category($0)) }.filter { $0.count > 0 }),
            Group(title: "其他", entries: [
                entry(.unknown),
                Entry(item: .unlisted, title: "规则库未收录", count: report.unlistedApps.count),
                Entry(item: .history, title: "清理记录", count: model.history.count),
            ]),
        ]
    }

    var body: some View {
        let groups = groups
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(groups) { group in
                        ForEach(group.entries) { entry in
                            IndexRow(title: entry.title, count: entry.count, note: entry.id == group.entries.first?.id ? group.title : nil,
                                     selected: model.sidebar == entry.item) {
                                model.sidebar = entry.item
                                focused = true
                            }
                            .id(entry.item)
                        }
                        if group.id != groups.last?.id { Color.clear.frame(height: 12) }
                    }
                }
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
            .focusable().focusEffectDisabled().focused($focused)
            .onMoveCommand { direction in
                let items = groups.flatMap(\.entries).map(\.item)
                guard let step = direction == .down ? 1 : direction == .up ? -1 : nil else { return }
                let now = items.firstIndex { $0 == model.sidebar } ?? 0
                let next = items[min(max(now + step, 0), items.count - 1)]
                model.sidebar = next
                scroll.scrollTo(next)
            }
        }
        .accessibilityLabel("目录")
    }
}

private struct IndexRow: View {
    let title: String
    let count: Int
    let note: String?
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("(\(count))").frame(width: 42, alignment: .leading)
                    Text(title).lineLimit(1)
                    Spacer(minLength: 6)
                    if let note { Text(note).label(10).tracking(0).foregroundStyle(selected ? Color.onMarker : .quiet) }
                }
                .display(18)
                .foregroundStyle(selected ? Color.onMarker : .ink)
                .padding(.leading, 20).padding(.trailing, 14).frame(height: 29)
                .background(selected ? Color.marker : hovering ? Color.hover : .clear)
                Rule()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(title)，\(count)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: 工具列表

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
    enum Column: CaseIterable {
        case name, status, lastUsed, bytes, memory, autostart

        var title: String {
            switch self {
            case .name: return "名称"
            case .status: return "状态"
            case .lastUsed: return "上次使用"
            case .bytes: return "占用"
            case .memory: return "内存"
            case .autostart: return "自启"
            }
        }
        var width: CGFloat? {
            switch self {
            case .name: return nil
            case .status: return 72
            case .lastUsed: return 76
            case .bytes, .memory: return 78
            case .autostart: return 44
            }
        }
        var alignment: Alignment { self == .name || self == .status || self == .lastUsed ? .leading : .trailing }
        var comparator: KeyPathComparator<ToolRow> {
            switch self {
            case .name: return KeyPathComparator(\.tool.name, comparator: .localizedStandard)
            case .status: return KeyPathComparator(\.tool.status.rank)
            case .lastUsed: return KeyPathComparator(\.lastUsedKey, comparator: LargestFirst())
            case .bytes: return KeyPathComparator(\.bytes, comparator: LargestFirst())
            case .memory: return KeyPathComparator(\.tool.memoryBytes, comparator: LargestFirst())
            case .autostart: return KeyPathComparator(\.autostartCount, comparator: LargestFirst())
            }
        }
        /// 第一次点击时，数字和日期从大到小。
        var startsDescending: Bool { self != .name && self != .status }
    }

    @Bindable var model: AppModel
    @State private var sort = Column.bytes
    @State private var reversed = false
    @FocusState private var focused: Bool

    private var rows: [ToolRow] {
        var first = sort.comparator
        if reversed { first.order = .reverse }
        return model.visibleTools.map { ToolRow(tool: $0, bytes: $0.bytes(for: model.filter)) }
            .sorted(using: [first, Column.name.comparator])
    }

    var body: some View {
        let rows = rows
        GeometryReader { space in
            // 窄的时候先收起内存和自启，详情里还能看到。
            let columns = Column.allCases.filter { space.size.width >= 560 || ($0 != .memory && $0 != .autostart) }
            VStack(spacing: 0) {
                header(columns)
                if rows.isEmpty {
                    if model.search.isEmpty {
                        EmptyNote(title: "这里没有内容", note: "没有符合条件的 AI 工具")
                    } else {
                        EmptyNote.search(model.search)
                    }
                } else {
                    list(rows, columns)
                }
            }
        }
    }

    private func header(_ columns: [Column]) -> some View {
        HStack(spacing: 12) {
            ForEach(columns, id: \.self) { column in
                Button {
                    if sort == column { reversed.toggle() } else { (sort, reversed) = (column, false) }
                } label: {
                    HStack(spacing: 3) {
                        Text(column.title).label(12)
                        if sort == column {
                            Image(systemName: column.startsDescending != reversed ? "arrow.down" : "arrow.up")
                                .font(.system(size: 9, weight: .black)).foregroundStyle(Color.marker)
                        }
                    }
                    .frame(maxWidth: column.width ?? .infinity, alignment: column.alignment)
                    .frame(height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("按\(column.title)排序")
                .accessibilityAddTraits(sort == column ? .isSelected : [])
            }
        }
        .foregroundStyle(Color.chalk)
        .padding(.horizontal, 20).background(Color.coal)
    }

    private func list(_ rows: [ToolRow], _ columns: [Column]) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        ToolLine(row: row, columns: columns, selected: model.selection == row.id) {
                            model.selection = row.id
                            focused = true
                        }
                        .contextMenu { menu(row.tool) }
                        .id(row.id)
                    }
                }
            }
            .focusable().focusEffectDisabled().focused($focused)
            .onMoveCommand { direction in
                guard let step = direction == .down ? 1 : direction == .up ? -1 : nil else { return }
                let now = rows.firstIndex { $0.id == model.selection } ?? (step > 0 ? -1 : rows.count)
                let next = rows[min(max(now + step, 0), rows.count - 1)].id
                model.selection = next
                scroll.scrollTo(next)
            }
            // 换分组后回到顶部。
            .id(model.filter)
        }
    }

    @ViewBuilder private func menu(_ tool: ToolReport) -> some View {
        if let path = tool.installs.first?.path ?? tool.paths.first?.path {
            Button("在访达中显示") { revealInFinder(path) }
            Divider()
            ForEach(tool.cleanupModes, id: \.self) { mode in
                Button("\(mode.title)…") { Task { await model.prepareCleanup(tool, mode: mode) } }
            }
        }
    }
}

private struct ToolLine: View {
    let row: ToolRow
    let columns: [ToolTable.Column]
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    ForEach(columns, id: \.self) { column in
                        cell(column).lineLimit(1).frame(maxWidth: column.width ?? .infinity, alignment: column.alignment)
                    }
                }
                .copy(13).monospacedDigit()
                .padding(.horizontal, 20).frame(height: 36)
                .foregroundStyle(selected ? Color.ground : .ink)
                .background(selected ? Color.ink : hovering ? Color.hover : .clear)
                Rule(light: true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .environment(\.inverted, selected)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func cell(_ column: ToolTable.Column) -> some View {
        let tool = row.tool
        switch column {
        case .name:
            HStack(spacing: 8) {
                Text(tool.name).display(18).truncationMode(.tail).help(tool.name)
                if tool.matches(.retired) { Tag("官方已停用", size: 10) }
            }
        case .status: StatusLabel(status: tool.status)
        case .lastUsed:
            if let used = tool.lastUsed { Text(Format.relative(used)).help(Format.day(used)) } else { Text("无记录").quiet() }
        case .bytes: Text(Format.bytes(row.bytes)).label(13)
        case .memory: if tool.memoryBytes == 0 { Text("—").quiet() } else { Text(Format.bytes(tool.memoryBytes)) }
        case .autostart: if row.autostartCount == 0 { Text("—").quiet() } else { Text("\(row.autostartCount) 项") }
        }
    }
}

struct UnlistedView: View {
    let apps: [UnlistedApp]

    var body: some View {
        if apps.isEmpty {
            EmptyNote(title: "都认识", note: "没有发现规则库之外的 AI 工具")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(apps, id: \.path) { app in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(app.name).display(18)
                                Text(app.bundleId).copy(12).quiet().textSelection(.enabled)
                            }
                            Spacer()
                            Button("在访达中显示") { revealInFinder(app.path) }.buttonStyle(.wordLink)
                        }
                        .ruled()
                    }
                }
            }
        }
    }
}
