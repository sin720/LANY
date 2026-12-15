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
    @State private var window = CGSize(width: 1200, height: 820)
    @AppStorage(Pane.masthead.rawValue) private var mastheadHeight = Pane.masthead.standard
    @AppStorage(Pane.sidebar.rawValue) private var sidebarWidth = Pane.sidebar.standard
    @AppStorage(Pane.inspector.rawValue) private var inspectorWidth = Pane.inspector.standard

    private var layout: PaneLayout {
        PaneLayout(window: window, hasSidebar: showSidebar, hasInspector: showInspector && hasDetails)
    }

    private struct Settings: Equatable {
        var idleDays: Int
        var loginItems: Bool
    }

    var body: some View {
        Group {
            if let report = model.report {
                VStack(spacing: 0) {
                    Masthead(heading: PageHeading(model: model, report: report), height: layout.masthead(mastheadHeight))
                    PaneDivider(title: L("顶栏高度", "Header Height"), edge: .top, size: layout.masthead(mastheadHeight)) {
                        mastheadHeight = layout.masthead($0)
                    }
                    HStack(spacing: 0) {
                        if showSidebar {
                            VStack(spacing: 0) {
                                IndexColumn(model: model, report: report)
                                SettingsRow()
                            }
                            .frame(width: layout.sidebar(sidebarWidth, inspector: inspectorWidth))
                            PaneDivider(title: L("侧边栏宽度", "Sidebar Width"), edge: .leading, size: layout.sidebar(sidebarWidth, inspector: inspectorWidth)) {
                                sidebarWidth = layout.sidebar($0, inspector: inspectorWidth)
                            }
                        }
                        VStack(spacing: 0) {
                            controls
                            Rule()
                            page(report)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        if showInspector, let tool = model.selectedTool {
                            PaneDivider(title: L("详情栏宽度", "Details Width"), edge: .trailing, size: layout.inspector(inspectorWidth)) {
                                inspectorWidth = layout.inspector($0)
                            }
                            Inspector(tool: tool, names: model.ruleNames, isPlanning: model.isPlanning) { tool, mode in
                                Task { await model.prepareCleanup(tool, mode: mode) }
                            }
                            .frame(width: layout.inspector(inspectorWidth))
                        }
                    }
                }
            } else if let message = model.errorMessage {
                Cover(title: L("扫描失败", "Scan Failed"), note: message) { Task { await rescan() } }
            } else {
                Cover(title: L("正在扫描", "Scanning"), note: L("只读取应用和文件的信息，不联网，也不读取聊天内容", "Only reads information about apps and files\nNever goes online or reads your chats"))
            }
        }
        .background(Color.ground)
        .foregroundStyle(Color.ink)
        .tint(.ink)
        .ignoresSafeArea()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { window = $0 }
        .sheet(item: $model.cleanup) { session in
            // 窗口矮时弹窗跟着变矮，底部按钮才不会被切掉。
            CleanupSheet(session: session, height: min(620, window.height - 48)) {
                await model.executeCleanup(session)
            } close: {
                model.cleanup = nil
                // 没有执行时列表不会变，不用重新扫描。
                if case .finished = session.phase { Task { await rescan() } }
            }
        }
        .alert(L("有内容没能放回", "Some Items Were Not Put Back"), isPresented: Binding(get: { !model.putBackProblems.isEmpty }, set: { if !$0 { model.putBackProblems = [] } })) {
            Button(L("好", "OK"), role: .cancel) {}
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
        case .unlisted: UnlistedView(apps: report.unlistedApps, search: model.search)
        case .advice: AdviceView(model: model, report: report)
        case .history: HistoryView(model: model) { await rescan() }
        case .autostart: AutostartView(model: model, report: report, idleDays: idleDays, checkLoginItems: $checkLoginItems)
        case .filter, nil: ToolTable(model: model)
        }
    }

    private var controls: some View {
        HStack(alignment: .firstTextBaseline, spacing: 20) {
            SearchField(text: $model.search, requests: model.searchRequests)
            Menu {
                Picker(L("闲置标准", "Idle After"), selection: $idleDays) {
                    ForEach(idleDayOptions, id: \.self) { Text(L("\($0) 天没用算闲置", "Idle after \($0) days")).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Text(L("闲置：\(idleDays) 天", "Idle: \(idleDays) days"))
            }
            .menuStyle(.button).buttonStyle(.wordLink).menuIndicator(.hidden).fixedSize()
            .help(L("超过多少天没打开算闲置", "How many days without opening count as idle"))
            Button(model.isScanning ? L("正在扫描…", "Scanning…") : L("重新扫描", "Scan Again")) { Task { await rescan() } }
                .buttonStyle(.word).disabled(model.isScanning).help(L("重新扫描（⌘R）", "Scan Again (⌘R)"))
            if hasDetails {
                Button(showInspector ? L("收起详情", "Hide Details") : L("展开详情", "Show Details")) { showInspector.toggle() }.buttonStyle(.word)
            }
            // 平时入口在目录底部，目录隐藏时才放到这里。
            if !showSidebar { SettingsButton(title: L("设置", "Settings")).buttonStyle(.word).help(L("设置（⌘,）", "Settings (⌘,)")) }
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
        let review = Figure(title: L("可以考虑清理", "Could Be Freed"), bytes: report.reviewBytes(keeping: model.keptAdvice))
        switch model.sidebar {
        case .advice:
            title = L("去留建议", "Suggestions")
            note = L("只根据使用记录和官方公告给出，去还是留由你决定", "Based only on usage records and official notices\nWhat stays is up to you")
            figures = [review]
        case .autostart:
            title = L("开机自启", "Autostart")
            note = L("登录后自动打开，或在后台定期运行的项目。停用只关掉自启，不会卸载应用", "Opens at login or runs in the background\nTurning it off does not uninstall the app")
        case .history:
            title = L("清理记录", "Cleanup Log")
            note = L("清空废纸篓之前，移走的内容都可以放回原处", "Anything removed can be put back\nuntil you empty the Trash")
        case .unlisted:
            title = L("规则库未收录", "Not in Library")
            note = L("名称或标识像 AI 工具，但规则库还不认识，所以没有统计", "They look like AI tools\nbut the rule library doesn't know them yet\nso they are not counted")
        case .filter, nil:
            let filter = model.filter
            title = filter.title
            note = filter.explanation(idleDays: report.idleDays)
            switch filter {
            case .all: figures = [review, Figure(title: L("现在占用内存", "Memory in Use"), bytes: report.memory(for: .all))]
            case .running: figures = [Figure(title: L("现在占用内存", "Memory in Use"), bytes: report.memory(for: filter))]
            default: figures = [Figure(title: L("占用空间", "Disk Space"), bytes: report.bytes(for: filter))]
            }
        }
    }
}

struct Masthead: View {
    let heading: PageHeading
    let height: Double

    /// 标题和数字跟着页头的高度缩放。
    private var titleSize: Double { (height * 0.56).rounded() }
    private var figureSize: Double { min(max(height * 0.22, 24), 56).rounded() }

    var body: some View {
        HStack(alignment: .bottom, spacing: 24) {
            Text(display: heading.title, titleSize).lineLimit(1).minimumScaleFactor(0.5)
                .accessibilityAddTraits(.isHeader)
                // 汉字左右和下方自带空隙，往回收一点，字的边缘才和目录、右侧数字对齐。
                .padding(.leading, -titleSize * 0.02).padding(.bottom, -titleSize * (Typeface.current.descent - 0.08))
            Spacer(minLength: 0)
            // 页头压得太矮时放不下说明，先保住数字。
            ViewThatFits(in: .vertical) {
                VStack(alignment: .trailing, spacing: 0) {
                    note
                    Spacer(minLength: 10)
                    figures
                }
                if heading.figures.isEmpty { note } else { figures }
            }
            .frame(maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.top, 20)
        }
        .foregroundStyle(Color.chalk)
        .padding(.horizontal, 20).padding(.bottom, 14)
        .frame(height: height)
        .background { Hide() }
        // 页头没有可点的内容，整块都用来拖动窗口。
        .overlay { WindowDragArea().accessibilityHidden(true) }
    }

    private var note: some View {
        // 按标点断行，不在词中间折断。
        Text(heading.note.components(separatedBy: ["，", "。"]).joined(separator: "\n")).label(12).multilineTextAlignment(.trailing).lineSpacing(1)
            .fixedSize()
            .accessibilityLabel(heading.note)
    }

    private var figures: some View {
        HStack(alignment: .bottom, spacing: 24) {
            ForEach(heading.figures) { figure in
                VStack(alignment: .trailing, spacing: 1) {
                    Tag(figure.title)
                    Text(figure: Format.bytes(figure.bytes), figureSize)
                }
                .fixedSize()
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.bottom, -figureSize * Typeface.current.descent)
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
            if let retry { Button(L("重新扫描", "Scan Again"), action: retry).buttonStyle(.blockProminent).padding(.bottom, 12) }
            Text(display: title, 190).lineLimit(1).minimumScaleFactor(0.4).padding(.bottom, -190 * (Typeface.current.descent - 0.08))
        }
        .foregroundStyle(Color.chalk)
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Hide() }
        .accessibilityElement(children: .contain)
    }
}

/// 没有标题栏，拖页头也能移动窗口。
struct WindowDragArea: NSViewRepresentable {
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
            TextField(L("搜索", "Search"), text: $text, prompt: Text(L("搜索名称或用途", "Search")).foregroundStyle(Color.quiet))
                .textFieldStyle(.plain).copy(13).focused($focused)
                .onExitCommand { if text.isEmpty { focused = false } else { text = "" } }
            if !text.isEmpty { Button(L("清除", "Clear")) { text = "" }.buttonStyle(.word) }
        }
        .padding(.bottom, 5)
        .overlay(alignment: .bottom) { Rectangle().fill(focused ? Color.ink : .hairline).frame(height: focused ? 2 : 1) }
        .frame(maxWidth: .infinity)
        .onChange(of: requests) { focused = true }
    }
}

// MARK: 目录
// 一级菜单，字号 21，比右边列表的 18 高一级。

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
            Group(title: L("总览", "Overview"), entries: [
                entry(.all),
                Entry(item: .advice, title: L("去留建议", "Suggestions"), count: report.advice().filter { !model.keptAdvice.contains($0.id) }.count),
            ]),
            Group(title: L("值得看看", "Worth a Look"), entries: [ToolFilter.idle, .leftover, .retired, .oldVersions].map(entry)),
            Group(title: L("后台", "Background"), entries: [
                entry(.running),
                Entry(item: .autostart, title: L("开机自启", "Autostart"), count: report.autostartEntries.filter(\.item.isEffective).count),
            ]),
            Group(title: L("用途", "By Use"), entries: ToolCategory.allCases.map { entry(.category($0)) }.filter { $0.count > 0 }),
            Group(title: L("其他", "Other"), entries: [
                entry(.unknown),
                Entry(item: .unlisted, title: L("规则库未收录", "Not in Library"), count: report.unlistedApps.count),
                Entry(item: .history, title: L("清理记录", "Cleanup Log"), count: model.history.count),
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
                                     last: entry.id == group.entries.last?.id, selected: model.sidebar == entry.item) {
                                model.sidebar = entry.item
                                focused = true
                            }
                            .id(entry.item)
                        }
                        if group.id != groups.last?.id { Color.clear.frame(height: 24) }
                    }
                }
                .padding(.bottom, 20)
            }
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
        .accessibilityLabel(L("目录", "Sidebar"))
    }
}

/// 固定在目录底部，不跟着滚动。
private struct SettingsRow: View {
    @Environment(\.openWindow) private var openWindow
    @State private var hovering = false

    var body: some View {
        Button { openWindow(id: SettingsButton.window) } label: {
            VStack(spacing: 0) {
                Rule()
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(display: L("设置", "Settings"), 21)
                    Spacer(minLength: 6)
                    Text("⌘,").copy(12).quiet()
                }
                .padding(.horizontal, 20).frame(height: 50)
                .background(hovering ? Color.hover : .clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(L("设置", "Settings"))
    }
}

private struct IndexRow: View {
    let title: String
    let count: Int
    let note: String?
    /// 一组的最后一行用通栏线收尾，组内只用浅线。
    let last: Bool
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                // 侧边栏拖窄后放不下组名，就只留名称。
                ViewThatFits(in: .horizontal) {
                    line(note)
                    line(nil)
                }
                .foregroundStyle(selected ? Color.onMarker : .ink)
                .padding(.horizontal, 20).frame(height: 40)
                .background(selected ? Color.marker : hovering ? Color.hover : .clear)
                Rule(light: !last)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(L("\(title)，\(count)", "\(title), \(count)"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func line(_ note: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            CountBadge(count: count, beside: 21, onMarker: selected).frame(minWidth: 38, alignment: .leading)
            Text(display: title, 21).lineLimit(1)
            Spacer(minLength: 6)
            if let note { Text(note).copy(12).foregroundStyle(selected ? Color.onMarker : .quiet) }
        }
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
            case .name: return L("名称", "Name")
            case .status: return L("状态", "Status")
            case .lastUsed: return L("上次使用", "Last Used")
            case .bytes: return L("占用", "Size")
            case .memory: return L("内存", "Memory")
            case .autostart: return L("自启", "Autostart")
            }
        }
        var width: CGFloat? {
            switch self {
            case .name: return nil
            case .status: return 72
            case .lastUsed: return Language.current == .english ? 90 : 76
            case .bytes, .memory: return 78
            case .autostart: return Language.current == .english ? 60 : 44
            }
        }
        /// 列表比这窄就不显示这一列，先保证名称看得清。收起的内容在详情栏里都有。
        var minimumListWidth: CGFloat {
            switch self {
            case .memory, .autostart: return Language.current == .english ? 680 : 640
            case .lastUsed: return Language.current == .english ? 480 : 460
            case .name, .status, .bytes: return 0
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
            let columns = Column.allCases.filter { space.size.width >= $0.minimumListWidth }
            VStack(spacing: 0) {
                header(columns)
                if rows.isEmpty {
                    if model.search.isEmpty {
                        EmptyNote(title: L("这里没有内容", "Nothing Here"), note: L("没有符合条件的 AI 工具", "No AI tools match"))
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
                    // 箭头放在靠里的一侧，列名始终和下面的内容对齐。
                    HStack(spacing: 4) {
                        if sort == column, column.alignment == .trailing { arrow(column) }
                        Text(column.title).label(12)
                        if sort == column, column.alignment != .trailing { arrow(column) }
                    }
                    .frame(maxWidth: column.width ?? .infinity, alignment: column.alignment)
                    .frame(height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("按\(column.title)排序", "Sort by \(column.title)"))
                .accessibilityAddTraits(sort == column ? .isSelected : [])
            }
        }
        .foregroundStyle(Color.chalk)
        .padding(.horizontal, 20).background(Color.coal)
    }

    private func arrow(_ column: Column) -> some View {
        Image(systemName: column.startsDescending != reversed ? "arrow.down" : "arrow.up")
            .font(.system(size: 9, weight: .black)).foregroundStyle(Color.marker)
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
            // 按 Esc 取消选中，收起详情。
            .onExitCommand { model.selection = nil }
            // 换分组后回到顶部。
            .id(model.filter)
        }
    }

    @ViewBuilder private func menu(_ tool: ToolReport) -> some View {
        if let path = tool.installs.first?.path ?? tool.paths.first?.path {
            Button(L("在访达中显示", "Show in Finder")) { revealInFinder(path) }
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
            let name = Text(display: tool.name, 18).truncationMode(.tail)
            // 放不下标签时先保住名称。
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    name
                    if tool.matches(.retired) { Tag(L("官方已停用", "Discontinued"), size: 10) }
                }
                name
            }
            .help(tool.name)
        case .status: StatusLabel(status: tool.status)
        case .lastUsed:
            if let used = tool.lastUsed { Text(Format.relative(used)).help(Format.day(used)) } else { Text(L("无记录", "No record")).quiet() }
        case .bytes: Text(Format.bytes(row.bytes)).label(13)
        case .memory: if tool.memoryBytes == 0 { Text("—").quiet() } else { Text(Format.bytes(tool.memoryBytes)) }
        case .autostart: if row.autostartCount == 0 { Text("—").quiet() } else { Text(L("\(row.autostartCount) 项", "\(row.autostartCount)")) }
        }
    }
}

struct UnlistedView: View {
    let apps: [UnlistedApp]
    let search: String

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespaces)
        let shown = apps.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.bundleId.localizedCaseInsensitiveContains(query) }
        if apps.isEmpty {
            EmptyNote(title: L("都认识", "All Known"), note: L("没有发现规则库之外的 AI 工具", "No AI tools were found outside the rule library"))
        } else if shown.isEmpty {
            EmptyNote.search(search)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown, id: \.path) { app in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(display: app.name, 18)
                                Text(app.bundleId).copy(12).quiet().textSelection(.enabled)
                            }
                            Spacer()
                            Button(L("在访达中显示", "Show in Finder")) { revealInFinder(app.path) }.buttonStyle(.wordLink)
                        }
                        .ruled()
                    }
                }
            }
        }
    }
}
