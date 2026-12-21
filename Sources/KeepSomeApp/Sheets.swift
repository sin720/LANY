// SPDX-License-Identifier: GPL-3.0-only
// 层叠的每一页的页头。每页一种纯色；展开时是整块，被下一页压住时只露出最上面一条，也是换页的按钮。
import KeepSomeCore
import SwiftUI

struct PageHeading {
    struct Figure: Identifiable {
        let title: String
        let bytes: Int64
        var id: String { title }
    }
    var title: String
    var note: String
    var figures: [Figure] = []
    /// 收起时写在右边的数量和单位。
    var count: Int
    var unit: String

    @MainActor init(sheet: Sheet, model: AppModel, report: ScanReport) {
        func review() -> Figure {
            Figure(title: L("可以考虑清理", "Could Be Freed"), bytes: report.reviewBytes(keeping: model.keptAdvice))
        }
        switch (sheet, model.sidebar) {
        case (.advice, _):
            title = L("去留建议", "Suggestions")
            note = L("只根据使用记录和官方公告给出，去还是留由你决定", "Based only on usage records and official notices\nWhat stays is up to you")
            figures = [review()]
            count = report.advice().filter { !model.keptAdvice.contains($0.id) }.count
            unit = L("条建议", count == 1 ? "suggestion" : "suggestions")
        case (.autostart, _):
            title = L("开机自启", "Autostart")
            note = L("登录后自动打开，或在后台定期运行的项目。停用只关掉自启，不会卸载应用", "Opens at login or runs in the background\nTurning it off does not uninstall the app")
            count = report.autostartEntries.filter(\.item.isEffective).count
            unit = L("项会启动", count == 1 ? "item starts" : "items start")
        case (.history, _):
            title = L("清理记录", "Cleanup Log")
            note = L("清空废纸篓之前，移走的内容都可以放回原处", "Anything removed can be put back\nuntil you empty the Trash")
            count = model.history.count
            unit = L("条记录", count == 1 ? "record" : "records")
        case (.tools, .unlisted):
            title = L("规则库未收录", "Not in Library")
            note = L("名称或标识像 AI 工具，但规则库还不认识，所以没有统计", "They look like AI tools\nbut the rule library doesn't know them yet\nso they are not counted")
            count = report.unlistedApps.count
            unit = L("个应用", count == 1 ? "app" : "apps")
        case (.tools, .filter(let filter)):
            title = filter.title
            note = filter.explanation(idleDays: report.idleDays)
            switch filter {
            case .all: figures = [review(), Figure(title: L("现在占用内存", "Memory in Use"), bytes: report.memory(for: .all))]
            case .running: figures = [Figure(title: L("现在占用内存", "Memory in Use"), bytes: report.memory(for: filter))]
            default: figures = [Figure(title: L("占用空间", "Disk Space"), bytes: report.bytes(for: filter))]
            }
            count = report.tools(matching: filter).count
            unit = L("个工具", count == 1 ? "tool" : "tools")
        }
    }
}

/// 字顶的位置。不借用系统的“上边”：那样设的值会一路传给外层，把外层留的边距顶掉。
private enum InkTop: AlignmentID {
    static let guide = VerticalAlignment(InkTop.self)
    static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.top] }
}

struct SheetHeader: View {
    let sheet: Sheet
    let heading: PageHeading
    let isOpen: Bool
    /// 展开时的高度。
    let height: Double
    /// 被下一页压住时露出来的高度。
    let strip: Double
    let width: Double
    let open: () -> Void
    @AppStorage(Theme.key) private var theme = Theme.standard
    @State private var hovering = false
    /// 这一页的底色和上面的字色。页头里只用这两种颜色。
    private var fill: Color { theme.fill(sheet) }
    private var text: Color { theme.text(sheet) }
    /// 右边说明和数字实际占的宽度，标题要给它让位。
    @State private var sideWidth = 0.0

    /// 标题的字顶离上边、字底离下边的距离。留得宽一些，几页叠在一起才不挤。
    private static let top = 16.0
    private static let bottom = 18.0
    /// 收起时露出字的上面多少，剩下的被下一页压住。
    private static let shown = 0.8
    private static let inset = 20.0
    /// 编号占的宽度，和目录里数量圆点那一列一样宽，标题才和目录的字对齐。
    private static let column = 38.0

    var body: some View {
        let face = Typeface.current
        let ink = face.titleRise + face.titleDrop
        // 展开时标题从上顶到下，字号由页头的高度决定；一行放不下就缩小。
        let full = min((height - Self.top - Self.bottom) / ink, 220)
        let room = max(width - Self.inset * 2 - Self.column - sideWidth - 28, 160)
        let natural = Typesetting.width(heading.title, size: full)
        let size = max((natural > room ? full * room / natural * 0.98 : full).rounded(.down), 20)
        // 收起时缩小一号，只露出字的上面一截。
        let scale = isOpen ? 1 : min((strip - Self.top) / (ink * Self.shown) / size, 1)

        // 底板的高度是定死的，上面的内容都盖在它上面，谁也撑不动它。
        fill
            .overlay { text.opacity(hovering && !isOpen ? 0.1 : 0) }
            .overlay(alignment: .topLeading) { number }
            .overlay(alignment: .topLeading) {
                title(size)
                    .scaleEffect(scale, anchor: .topLeading)
                    // 汉字左边自带空隙，往回收一点，字的边缘才和目录对齐。
                    .padding(.leading, Self.inset + Self.column - size * scale * 0.02).padding(.top, Self.top)
            }
            .overlay(alignment: .bottomTrailing) {
                side
                    .onGeometryChange(for: Double.self) { $0.size.width } action: { sideWidth = $0 }
                    .padding(.top, Self.top + 2).padding(.bottom, Self.bottom).padding(.trailing, Self.inset)
                    .opacity(isOpen ? 1 : 0)
                    .accessibilityHidden(!isOpen)
            }
            .overlay(alignment: .topTrailing) {
                summary
                    .frame(height: strip).padding(.trailing, Self.inset)
                    .opacity(isOpen ? 0 : 1)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(text)
            .frame(height: height)
            .clipped()
        .overlay(alignment: .top) {
            if isOpen {
                // 展开的页头没有可点的内容，整块都用来拖动窗口。
                WindowDragArea().accessibilityHidden(true)
            } else {
                Button(action: open) { Color.clear.frame(height: strip).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .onHover { hovering = $0 }
                    .accessibilityLabel(L("\(heading.title)，\(heading.count) \(heading.unit)", "\(heading.title), \(heading.count) \(heading.unit)"))
                    .accessibilityHint(L("展开这一页", "Opens this page"))
            }
        }
        // 点开以后按钮就没了，收不到鼠标移开的通知。
        .onChange(of: isOpen) { hovering = false }
    }

    /// 编号。展开的那一页和鼠标指着的那一页反白。
    private var number: some View {
        let lit = isOpen || hovering
        return Text(sheet.number).label(12).monospacedDigit()
            .foregroundStyle(lit ? fill : text)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(lit ? text : .clear)
            .padding(.leading, Self.inset - 5).padding(.top, Self.top - 3)
            .accessibilityHidden(true)
    }

    private func title(_ size: Double) -> some View {
        let face = Typeface.current
        return Text(display: heading.title, size).lineLimit(1).fixedSize()
            .accessibilityAddTraits(.isHeader)
            .accessibilityHidden(!isOpen)
            // 文字框的上下都有空隙。把框换成字本身的高度，对齐和缩放才都以字顶为准。
            .alignmentGuide(InkTop.guide) { $0[.firstTextBaseline] - face.titleRise * size }
            .frame(height: (face.titleRise + face.titleDrop) * size, alignment: Alignment(horizontal: .center, vertical: InkTop.guide))
    }

    private var figureSize: Double { min(max(height * 0.3, 24), 56).rounded() }

    private var side: some View {
        // 页头压矮以后放不下，就先把说明挪到数字左边，再不行只留数字。
        ViewThatFits(in: .vertical) {
            VStack(alignment: .trailing, spacing: 0) {
                note
                Spacer(minLength: 10)
                figures
            }
            if !heading.figures.isEmpty {
                HStack(alignment: .lastTextBaseline, spacing: 24) {
                    note
                    figures
                }
            }
            if heading.figures.isEmpty { note } else { figures }
        }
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
                VStack(alignment: .trailing, spacing: 3) {
                    Text(figure.title).label(11).lineLimit(1)
                    Text(figure: Format.bytes(figure.bytes), figureSize)
                }
                .fixedSize()
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.bottom, -figureSize * Typeface.current.descent)
    }

    private var summary: some View {
        HStack(spacing: 7) {
            // 和目录里的数量圆点一个形状，只是不用荧光绿：页头里只有这一页自己的两种颜色。
            Text("\(heading.count)").font(.display(9)).monospacedDigit().lineLimit(1).fixedSize()
                .foregroundStyle(heading.count == 0 ? text : fill)
                .padding(.horizontal, 3).frame(minWidth: 19).frame(height: 19)
                .background {
                    if heading.count == 0 {
                        Capsule().strokeBorder(text.opacity(0.45), lineWidth: 1.5)
                    } else {
                        Capsule().fill(text)
                    }
                }
            Text(heading.unit).label(12)
        }
    }
}
