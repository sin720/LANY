// SPDX-License-Identifier: GPL-3.0-only
import KeepSomeCore
import SwiftUI

struct AdviceView: View {
    @Bindable var model: AppModel
    let report: ScanReport

    private enum Page: Hashable { case advice, comparison }
    @State private var page = Page.advice

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("去留建议").font(.title2.weight(.semibold))
                    Text(page == .advice ? "只根据使用记录和官方公告给出，去还是留由你决定" : "用途相近的工具放在一起，最近用过的排在前面")
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(Format.bytes(report.reviewBytes(keeping: model.keptAdvice))).font(.title2.weight(.semibold)).monospacedDigit()
                    Text("可以考虑清理").foregroundStyle(.secondary)
                }
                .fixedSize()
                .accessibilityElement(children: .combine)
            }
            .padding(.horizontal, 20).padding(.top, 14)
            Picker("显示", selection: $page) {
                Text("建议").tag(Page.advice)
                Text("同类比较").tag(Page.comparison)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            switch page {
            case .advice: advice
            case .comparison: comparison
            }
        }
    }

    private func matchesSearch(_ tool: ToolReport) -> Bool {
        let query = model.search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || tool.name.localizedCaseInsensitiveContains(query) || tool.category.title.localizedCaseInsensitiveContains(query)
    }

    @ViewBuilder private var advice: some View {
        let all = report.advice(names: model.ruleNames).filter { matchesSearch($0.tool) }
        let open = all.filter { !model.keptAdvice.contains($0.id) }
        let kept = all.filter { model.keptAdvice.contains($0.id) }
        Form {
            ForEach(Advice.Reason.allCases, id: \.self) { reason in
                let group = open.filter { $0.reason == reason }
                if !group.isEmpty {
                    Section("\(reason.title)：\(Format.bytes(group.reduce(0) { $0 + $1.bytes }))") {
                        ForEach(group) { AdviceRow(model: model, advice: $0) }
                    }
                }
            }
            if !kept.isEmpty {
                Section {
                    ForEach(kept) { item in
                        HStack(spacing: 10) {
                            ToolIcon(tool: item.tool)
                            Text(item.tool.name)
                            Text(item.reason.title).foregroundStyle(.secondary)
                            Spacer()
                            Text(Format.bytes(item.bytes)).foregroundStyle(.secondary).monospacedDigit()
                            Button("重新考虑") { model.setKept(item, false) }
                        }
                    }
                } header: {
                    Text("你决定留下的")
                } footer: {
                    Text("不计入可以考虑清理的空间。如果情况有变，比如官方宣布停用，会再次提醒。")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .formStyle(.grouped)
        .overlay {
            if all.isEmpty {
                if model.search.isEmpty {
                    ContentUnavailableView("没有需要处理的", systemImage: "checkmark.circle", description: Text("没有找到闲置、停用或残留的 AI 工具"))
                } else {
                    ContentUnavailableView.search(text: model.search)
                }
            }
        }
    }

    @ViewBuilder private var comparison: some View {
        let groups = report.comparisons.filter { $0.tools.contains(where: matchesSearch) }
        Form {
            ForEach(groups) { group in
                Section {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                        GridRow {
                            Text("名称")
                            Text("状态")
                            Text("上次使用")
                            Text("内存").gridColumnAlignment(.trailing)
                            Text("占用").gridColumnAlignment(.trailing)
                            Text("")
                        }
                        .font(.callout).foregroundStyle(.secondary)
                        ForEach(group.tools) { tool in
                            Divider()
                            GridRow {
                                HStack(spacing: 8) {
                                    ToolIcon(tool: tool)
                                    Text(tool.name).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                StatusLabel(status: tool.status)
                                Text(tool.lastUsed.map(Format.relative) ?? "无记录")
                                    .foregroundStyle(tool.lastUsed == nil ? .secondary : .primary).help(Format.day(tool.lastUsed))
                                Text(Format.bytes(tool.memoryBytes)).monospacedDigit()
                                Text(Format.bytes(tool.exclusiveBytes)).monospacedDigit()
                                Button("卸载…") { Task { await model.prepareCleanup(tool, mode: .uninstall) } }
                                    .disabled(model.isPlanning).accessibilityLabel("卸载 \(tool.name)")
                            }
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Label(group.title, systemImage: group.category.symbol)
                }
            }
        }
        .formStyle(.grouped)
        .overlay {
            if groups.isEmpty {
                if model.search.isEmpty {
                    ContentUnavailableView("没有可以比较的", systemImage: "square.on.square", description: Text("每种用途最多只装了一个工具"))
                } else {
                    ContentUnavailableView.search(text: model.search)
                }
            }
        }
    }
}

private struct AdviceRow: View {
    let model: AppModel
    let advice: Advice

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ToolIcon(tool: advice.tool, size: 32)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(advice.tool.name).fontWeight(.medium)
                    Spacer(minLength: 8)
                    Text(Format.bytes(advice.bytes)).monospacedDigit()
                }
                ForEach(advice.evidence, id: \.self) { Text($0).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Button("\(advice.reason.cleanupMode.title)…") {
                        Task { await model.prepareCleanup(advice.tool, mode: advice.reason.cleanupMode) }
                    }
                    .disabled(model.isPlanning)
                    .accessibilityLabel("\(advice.reason.cleanupMode.title) \(advice.tool.name)")
                    Button("留下") { model.setKept(advice, true) }
                        .help("不再提醒，情况有变时会重新出现").accessibilityLabel("留下 \(advice.tool.name)")
                    if advice.reason == .retired, let source = advice.tool.retirement?.source, let url = URL(string: source) {
                        Link("查看来源", destination: url)
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 4)
    }
}
