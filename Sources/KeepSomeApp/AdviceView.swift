// SPDX-License-Identifier: GPL-3.0-only
import KeepSomeCore
import SwiftUI

struct AdviceView: View {
    @Bindable var model: AppModel
    let report: ScanReport

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 22) {
                tab("建议", .advice)
                tab("同类比较", .comparison)
                Spacer(minLength: 12)
                if model.advicePage == .comparison { Text("用途相近的放在一起，最近用过的排在前面").copy(12).quiet().lineLimit(1) }
            }
            .padding(.horizontal, 20).frame(height: 46)
            Rule()
            switch model.advicePage {
            case .advice: advice
            case .comparison: comparison
            }
        }
    }

    private func tab(_ title: String, _ page: AdvicePage) -> some View {
        let selected = model.advicePage == page
        return Button { model.advicePage = page } label: {
            Text(title).display(22).foregroundStyle(selected ? Color.onMarker : .ink)
                .padding(.horizontal, 6).padding(.vertical, 1).background(selected ? Color.marker : .clear)
                .padding(.horizontal, -6).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func matchesSearch(_ tool: ToolReport) -> Bool {
        let query = model.search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || tool.name.localizedCaseInsensitiveContains(query) || tool.category.title.localizedCaseInsensitiveContains(query)
    }

    @ViewBuilder private var advice: some View {
        let all = report.advice(names: model.ruleNames).filter { matchesSearch($0.tool) }
        let open = all.filter { !model.keptAdvice.contains($0.id) }
        let kept = all.filter { model.keptAdvice.contains($0.id) }
        if all.isEmpty {
            if model.search.isEmpty {
                EmptyNote(title: "没有需要处理的", note: "没有找到闲置、停用或残留的 AI 工具")
            } else {
                EmptyNote.search(model.search)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Advice.Reason.allCases, id: \.self) { reason in
                        let group = open.filter { $0.reason == reason }
                        if !group.isEmpty {
                            Block(title: "(\(group.count)) \(reason.title)", figure: Format.bytes(group.reduce(0) { $0 + $1.bytes }), size: 28) {
                                ForEach(group) { AdviceRow(model: model, advice: $0).ruled(vertical: 13) }
                            }
                        }
                    }
                    if !kept.isEmpty {
                        Block(title: "(\(kept.count)) 你决定留下的", note: "不计入可以考虑清理的空间。如果情况有变，比如官方宣布停用，会再次提醒。", size: 28) {
                            ForEach(kept) { item in
                                HStack(alignment: .firstTextBaseline, spacing: 14) {
                                    Text(item.tool.name).display(18)
                                    Text(item.reason.title).copy(12).quiet()
                                    Spacer()
                                    Button("重新考虑") { model.setKept(item, false) }.buttonStyle(.wordLink)
                                    Text(Format.bytes(item.bytes)).copy().monospacedDigit()
                                }
                                .ruled()
                            }
                        }
                    }
                }
                .padding(.bottom, 32)
            }
        }
    }

    @ViewBuilder private var comparison: some View {
        let groups = report.comparisons.filter { $0.tools.contains(where: matchesSearch) }
        if groups.isEmpty {
            if model.search.isEmpty {
                EmptyNote(title: "没有可以比较的", note: "每种用途最多只装了一个工具")
            } else {
                EmptyNote.search(model.search)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(groups) { group in
                        Block(title: "(\(group.tools.count)) \(group.title)", size: 28) {
                            line(bar: true) {
                                Text("名称")
                            } status: { Text("状态") } used: { Text("上次使用") } memory: { Text("内存") } size: { Text("占用") } action: { Text("") }
                            ForEach(group.tools) { tool in
                                line {
                                    Text(tool.name).display(18)
                                } status: {
                                    StatusLabel(status: tool.status)
                                } used: {
                                    if let used = tool.lastUsed { Text(Format.relative(used)).help(Format.day(used)) } else { Text("无记录").quiet() }
                                } memory: {
                                    Text(Format.bytes(tool.memoryBytes))
                                } size: {
                                    Text(Format.bytes(tool.exclusiveBytes)).label(13)
                                } action: {
                                    Button("卸载…") { Task { await model.prepareCleanup(tool, mode: .uninstall) } }
                                        .buttonStyle(.wordLink).disabled(model.isPlanning).accessibilityLabel("卸载 \(tool.name)")
                                }
                                Rule(light: true)
                            }
                        }
                    }
                }
                .padding(.bottom, 32)
            }
        }
    }

    /// 比较表的一行，表头和内容共用同一组列宽。
    private func line(bar: Bool = false, @ViewBuilder name: () -> some View, @ViewBuilder status: () -> some View,
                      @ViewBuilder used: () -> some View, @ViewBuilder memory: () -> some View,
                      @ViewBuilder size: () -> some View, @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 14) {
            name().frame(maxWidth: .infinity, alignment: .leading)
            status().frame(width: 72, alignment: .leading)
            used().frame(width: 78, alignment: .leading)
            memory().frame(width: 78, alignment: .trailing)
            size().frame(width: 78, alignment: .trailing)
            action().frame(width: 52, alignment: .trailing)
        }
        .font(.custom(bar ? "HelveticaNeue-Bold" : "HelveticaNeue", fixedSize: bar ? 12 : 13))
        .monospacedDigit().lineLimit(1)
        .foregroundStyle(bar ? Color.chalk : .ink)
        .padding(.horizontal, 20).frame(height: bar ? 28 : 36)
        .background(bar ? Color.coal : .clear)
    }
}

private struct AdviceRow: View {
    let model: AppModel
    let advice: Advice

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 5) {
                Text(advice.tool.name).display(24)
                ForEach(advice.evidence, id: \.self) {
                    Text($0).copy().quiet().lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 10) {
                Text(Format.bytes(advice.bytes)).display(24).monospacedDigit()
                HStack(spacing: 14) {
                    if advice.reason == .retired, let source = advice.tool.retirement?.source, let url = URL(string: source) {
                        Link("查看来源", destination: url).buttonStyle(.wordLink)
                    }
                    Button("留下") { model.setKept(advice, true) }.buttonStyle(.block)
                        .help("不再提醒，情况有变时会重新出现").accessibilityLabel("留下 \(advice.tool.name)")
                    Button("\(advice.reason.cleanupMode.title)…") {
                        Task { await model.prepareCleanup(advice.tool, mode: advice.reason.cleanupMode) }
                    }
                    .buttonStyle(.blockProminent).disabled(model.isPlanning)
                    .accessibilityLabel("\(advice.reason.cleanupMode.title) \(advice.tool.name)")
                }
            }
            .fixedSize()
        }
    }
}
