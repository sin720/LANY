// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import KeepSomeCore
import SwiftUI

/// 一次清理，从预览到结果。
@MainActor @Observable
final class CleanupSession: Identifiable {
    enum Phase { case review, working, finished([CleanupResult]) }

    let tool: ToolReport
    let plan: CleanupPlan
    var selected: Set<CleanupItem.ID>
    var phase = Phase.review
    var isRunning: Bool
    var error: String?

    init(tool: ToolReport, plan: CleanupPlan, isRunning: Bool) {
        self.tool = tool
        self.plan = plan
        self.isRunning = isRunning
        selected = plan.defaultSelection
    }

    var chosen: [CleanupItem] { plan.available.filter { selected.contains($0.id) } }
}

extension CleanupMode {
    var title: String {
        switch self {
        case .uninstall: return "卸载"
        case .leftover: return "清理残留"
        case .oldVersions: return "清理旧版本"
        }
    }
}

extension ToolReport {
    var cleanupModes: [CleanupMode] {
        if status == .store { return [] }
        return [isInstalled ? .uninstall : .leftover] + (oldVersions.isEmpty ? [] : [.oldVersions])
    }
}

struct CleanupSheet: View {
    @Bindable var session: CleanupSession
    let height: CGFloat
    let execute: () async -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Rule()
            switch session.phase {
            case .review: review
            case .working:
                EmptyNote(title: "正在处理", note: "请不要退出，完成后会列出结果")
            case .finished(let results): CleanupResultView(results: results, plan: session.plan)
            }
            Rule()
            footer
        }
        .frame(width: 660, height: height)
        .background(Color.ground).foregroundStyle(Color.ink).tint(.ink)
        .interactiveDismissDisabled()
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 20) {
            VStack(alignment: .leading, spacing: 0) {
                Text(display: session.plan.mode.title, 40)
                Text(display: session.plan.toolName, 40).lineLimit(1).minimumScaleFactor(0.5)
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 8) {
                ToolIcon(tool: session.tool, size: 36)
                if case .review = session.phase {
                    Text("只处理勾选的内容\n除了特别注明的，都会移到废纸篓").label(12).multilineTextAlignment(.trailing).fixedSize()
                }
            }
        }
        .foregroundStyle(Color.chalk)
        .padding(.horizontal, 20).padding(.vertical, 16)
        .background { Hide() }
    }

    private var review: some View {
        VStack(spacing: 0) {
            // 提示放在列表外面，否则会随列表滚走，看不出按钮为什么不能点。
            if session.isRunning || session.plan.needsManualRemoval || session.error != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if session.isRunning { runningNotice }
                    if session.plan.needsManualRemoval {
                        NoticeRow(tag: "需要你来移除", text: "程序需要你自己移除，所以其余内容没有默认勾选。移除程序后重新扫描，再来清理残留。")
                    }
                    if let error = session.error { NoticeRow(tag: "没能完成", text: error) }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                Rule()
            }
            itemList
        }
        .task {
            // 用户退出应用后，提示要自己消失。
            let (plan, rules) = (session.plan, try? RuleLibrary.bundled())
            while !Task.isCancelled, let rules {
                session.isRunning = await Task.detached { CleanupExecutor.live(rules: rules).isRunning(plan) }.value
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var itemList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(CleanupItem.Group.allCases, id: \.self) { group in
                    let items = session.plan.available.filter { $0.group == group }
                    if !items.isEmpty {
                        Block(title: group.title, note: group == .personal ? "这些内容可能找不回来，所以默认保留。" : nil) { ForEach(items) { row($0) } }
                    }
                }
                if !session.plan.blocked.isEmpty {
                    Block(title: "不会处理") { ForEach(session.plan.blocked) { blockedRow($0) } }
                }
            }
            .padding(.bottom, 24)
        }
    }

    private var runningApps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in app.bundleURL.map { session.plan.appPaths.contains($0.path) } ?? false }
    }

    private var runningNotice: some View {
        NoticeRow(tag: "正在运行", text: runningApps.isEmpty ? "它还有后台程序在运行，请先退出。" : "请先退出，再继续。") {
            // 正常退出，应用可以提示保存，不强制结束。
            if !runningApps.isEmpty { Button("退出 \(session.plan.toolName)") { runningApps.forEach { $0.terminate() } }.buttonStyle(.block) }
        }
    }

    private func row(_ item: CleanupItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Toggle("\(item.title)，\(item.location)", isOn: Binding(
                get: { session.selected.contains(item.id) },
                set: { on in if on { session.selected.insert(item.id) } else { session.selected.remove(item.id) } }))
                .toggleStyle(SquareCheckStyle())
            description(item, note: item.warning, marked: true)
        }
        .ruled(vertical: 10)
        .contextMenu { Button("在访达中显示") { revealInFinder(item.location) } }
    }

    private func blockedRow(_ item: CleanupItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.fill").font(.system(size: 11)).frame(width: 17, height: 17).accessibilityLabel("已锁定")
            description(item, note: item.blockedReason, marked: false)
        }
        .ruled(vertical: 10)
        .contextMenu { Button("在访达中显示") { revealInFinder(item.location) } }
    }

    private func description(_ item: CleanupItem, note: String?, marked: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).label(14)
                Text(item.location).copy(12).quiet().lineLimit(1).truncationMode(.middle).help(item.location)
                if let note {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if marked { Tag("注意", size: 10) }
                        Text(note).copy(12).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 12)
            Text(Format.bytes(item.bytes)).label(13).monospacedDigit()
        }
    }

    @ViewBuilder private var footer: some View {
        HStack {
            switch session.phase {
            case .review:
                let permanent = session.chosen.filter { !$0.isReversible }.count
                VStack(alignment: .leading, spacing: 2) {
                    Text(display: "已选 \(session.chosen.count) 项，\(Format.bytes(session.plan.bytes(of: session.selected)))", 22)
                    if permanent > 0 { Tag("其中 \(permanent) 项由包管理器卸载，不能放回") }
                }
                Spacer()
                Button("取消", role: .cancel, action: close).buttonStyle(.block).keyboardShortcut(.cancelAction)
                Button(session.plan.mode == .uninstall ? "卸载" : "移到废纸篓") { Task { await execute() } }
                    .buttonStyle(.blockProminent)
                    .disabled(session.chosen.isEmpty || session.isRunning)
            case .working:
                Spacer()
                Button("完成") {}.buttonStyle(.blockProminent).disabled(true)
            case .finished(let results):
                if results.contains(where: { $0.failure?.contains("App 管理") == true }) {
                    Button("打开系统设置") {
                        openPrivacySettings("Privacy_AppBundles")
                    }
                    .buttonStyle(.block)
                }
                Spacer()
                Button("完成", action: close).buttonStyle(.blockProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 20).frame(height: 64)
    }
}

struct CleanupResultView: View {
    let results: [CleanupResult]
    let plan: CleanupPlan

    var body: some View {
        let done = results.filter { $0.failure == nil }
        let failed = results.filter { $0.failure != nil }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(display: failed.isEmpty ? "已完成" : done.isEmpty ? "没有处理任何内容" : "部分完成", 40)
                    if !done.isEmpty {
                        Text("处理了 \(done.count) 项，共 \(Format.bytes(plan.bytes(of: Set(done.map(\.id)))))。").label(14)
                        if plan.items.contains(where: { item in item.isReversible && done.contains { $0.id == item.id } }) {
                            Text("移到废纸篓的内容可以在“清理记录”里放回。清空废纸篓后，空间才会真正释放。").copy().quiet()
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20).padding(.top, 16)
                if !failed.isEmpty { Block(title: "没有处理", count: failed.count) { ForEach(failed) { row($0) } } }
                if !done.isEmpty { Block(title: "已处理", count: done.count) { ForEach(done) { row($0) } } }
            }
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ result: CleanupResult) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(result.title).label(14)
            Text(result.location).copy(12).quiet().lineLimit(1).truncationMode(.middle)
            if let failure = result.failure { Text(failure).copy(12).fixedSize(horizontal: false, vertical: true) }
        }
        .ruled(vertical: 10)
    }
}

struct HistoryView: View {
    let model: AppModel
    let rescan: () async -> Void

    var body: some View {
        let query = model.search.trimmingCharacters(in: .whitespaces)
        let shown = model.history.filter { record in
            query.isEmpty || record.toolName.localizedCaseInsensitiveContains(query)
                || record.entries.contains { $0.original.localizedCaseInsensitiveContains(query) }
        }
        if let error = model.historyError {
            EmptyNote(title: "没能读取清理记录", note: error)
        } else if model.history.isEmpty {
            EmptyNote(title: "还没有清理记录", note: "卸载或清理之后，会在这里留下记录")
        } else if shown.isEmpty {
            EmptyNote.search(model.search)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown) { HistoryRow(model: model, record: $0, rescan: rescan).ruled(vertical: 13) }
                }
            }
        }
    }
}

private struct HistoryRow: View {
    let model: AppModel
    let record: CleanupRecord
    let rescan: () async -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(display: record.toolName, 24)
                    Text("\(Format.day(record.date))，\(record.entries.count + record.permanent.count + record.loginItems.count) 项，\(Format.bytes(record.bytes))")
                        .copy().quiet().monospacedDigit()
                }
                Spacer()
                Button(expanded ? "收起" : "查看内容") { expanded.toggle() }.buttonStyle(.wordLink)
                if model.restoringRecord == record.id {
                    Text("正在放回…").copy().quiet()
                } else if record.canPutBack {
                    Button("放回原处") { Task { await model.putBack(record); await rescan() } }
                        .buttonStyle(.block).disabled(model.restoringRecord != nil)
                }
            }
            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(record.entries, id: \.trashed) { Text(($0.original as NSString).abbreviatingWithTildeInPath) }
                    ForEach(record.loginItems, id: \.self) { Text("登录项：\(($0 as NSString).abbreviatingWithTildeInPath)") }
                    ForEach(record.permanent, id: \.self) { Text("\($0)，不能放回") }
                }
                .copy(12).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
