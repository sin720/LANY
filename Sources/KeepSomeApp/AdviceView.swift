// SPDX-License-Identifier: GPL-3.0-only
import KeepSomeCore
import SwiftUI

struct AdviceView: View {
    @Bindable var model: AppModel
    let report: ScanReport

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 22) {
                tab(L("建议", "Suggestions"), .advice)
                tab(L("同类比较", "Compare"), .comparison)
                Spacer(minLength: 12)
                if model.advicePage == .comparison { Text(L("用途相近的放在一起，最近用过的排在前面", "Grouped by use, most recently used first")).copy(12).quiet().lineLimit(1) }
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
            Text(display: title, 22).foregroundStyle(selected ? Color.onMarker : .ink)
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
                EmptyNote(title: L("没有需要处理的", "Nothing to Do"), note: L("没有找到闲置、停用或残留的 AI 工具", "No idle, discontinued or leftover AI tools were found"))
            } else {
                EmptyNote.search(model.search)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Advice.Reason.allCases, id: \.self) { reason in
                        let group = open.filter { $0.reason == reason }
                        if !group.isEmpty {
                            Block(title: reason.title, count: group.count, figure: Format.bytes(group.reduce(0) { $0 + $1.bytes }), size: 28) {
                                ForEach(group) { AdviceRow(model: model, advice: $0).ruled(vertical: 13) }
                            }
                        }
                    }
                    if !kept.isEmpty {
                        Block(title: L("你决定留下的", "You Chose to Keep"), count: kept.count, note: L("不计入可以考虑清理的空间。如果情况有变，比如官方宣布停用，会再次提醒。", "Not counted as space you could free. If something changes, such as the maker discontinuing it, it will be suggested again."), size: 28) {
                            ForEach(kept) { item in
                                HStack(alignment: .firstTextBaseline, spacing: 14) {
                                    Text(display: item.tool.name, 18)
                                    Text(item.reason.title).copy(12).quiet()
                                    Spacer()
                                    Button(L("重新考虑", "Reconsider")) { model.setKept(item, false) }.buttonStyle(.wordLink)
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
                EmptyNote(title: L("没有可以比较的", "Nothing to Compare"), note: L("每种用途最多只装了一个工具", "You have no more than one tool for each use"))
            } else {
                EmptyNote.search(model.search)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(groups) { group in
                        Block(title: group.title, count: group.tools.count, size: 28) {
                            line(bar: true) {
                                Text(L("名称", "Name"))
                            } status: { Text(L("状态", "Status")) } used: { Text(L("上次使用", "Last Used")) } memory: { Text(L("内存", "Memory")) } size: { Text(L("占用", "Size")) } action: { Text("") }
                            ForEach(group.tools) { tool in
                                line {
                                    Text(display: tool.name, 18)
                                } status: {
                                    StatusLabel(status: tool.status)
                                } used: {
                                    if let used = tool.lastUsed { Text(Format.relative(used)).help(Format.day(used)) } else { Text(L("无记录", "No record")).quiet() }
                                } memory: {
                                    Text(Format.bytes(tool.memoryBytes))
                                } size: {
                                    Text(Format.bytes(tool.exclusiveBytes)).label(13)
                                } action: {
                                    Button(L("卸载…", "Uninstall…")) { Task { await model.prepareCleanup(tool, mode: .uninstall) } }
                                        .buttonStyle(.wordLink).disabled(model.isPlanning).accessibilityLabel(L("卸载 \(tool.name)", "Uninstall \(tool.name)"))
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
            used().frame(width: Language.current == .english ? 90 : 78, alignment: .leading)
            memory().frame(width: 78, alignment: .trailing)
            size().frame(width: 78, alignment: .trailing)
            action().frame(width: Language.current == .english ? 76 : 52, alignment: .trailing)
        }
        .font(bar ? .display(12) : .text(13))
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
                Text(display: advice.tool.name, 24)
                ForEach(advice.evidence, id: \.self) {
                    Text($0).copy().quiet().lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 10) {
                Text(figure: Format.bytes(advice.bytes), 24)
                HStack(spacing: 14) {
                    if advice.reason == .retired, let source = advice.tool.retirement?.source, let url = URL(string: source) {
                        Link(L("查看来源", "Source"), destination: url).buttonStyle(.wordLink)
                    }
                    Button(L("留下", "Keep")) { model.setKept(advice, true) }.buttonStyle(.block)
                        .help(L("不再提醒，情况有变时会重新出现", "Stop suggesting it unless something changes")).accessibilityLabel(L("留下 \(advice.tool.name)", "Keep \(advice.tool.name)"))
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
