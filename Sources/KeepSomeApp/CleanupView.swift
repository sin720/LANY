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
    let execute: () async -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            switch session.phase {
            case .review: review
            case .working:
                ProgressView("正在处理，请不要退出…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .finished(let results): CleanupResultView(results: results, plan: session.plan)
            }
            Divider()
            footer
        }
        .frame(width: 620, height: 580)
        .interactiveDismissDisabled()
    }

    private var header: some View {
        HStack(spacing: 12) {
            ToolIcon(tool: session.tool, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(session.plan.mode.title)：\(session.plan.toolName)").font(.title3.weight(.semibold))
                if case .review = session.phase {
                    Text("只处理勾选的内容。除了特别注明的，都会移到废纸篓。").foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(16)
    }

    private var review: some View {
        VStack(spacing: 0) {
            // 提示放在列表外面，否则会随列表滚走，看不出按钮为什么不能点。
            if session.isRunning || session.plan.needsManualRemoval || session.error != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if session.isRunning { runningNotice }
                    if session.plan.needsManualRemoval {
                        Label("程序需要你自己移除，所以其余内容没有默认勾选。移除程序后重新扫描，再来清理残留。", systemImage: "info.circle")
                    }
                    if let error = session.error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 10)
                Divider()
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
        Form {
            ForEach(CleanupItem.Group.allCases, id: \.self) { group in
                let items = session.plan.available.filter { $0.group == group }
                if !items.isEmpty {
                    Section {
                        ForEach(items) { row($0) }
                    } header: {
                        Text(group.title)
                    } footer: {
                        if group == .personal { Text("这些内容可能找不回来，所以默认保留。").frame(maxWidth: .infinity, alignment: .leading) }
                    }
                }
            }
            if !session.plan.blocked.isEmpty {
                Section("不会处理") { ForEach(session.plan.blocked) { blockedRow($0) } }
            }
        }
        .formStyle(.grouped)
    }

    private var runningApps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in app.bundleURL.map { session.plan.appPaths.contains($0.path) } ?? false }
    }

    private var runningNotice: some View {
        HStack {
            Label(runningApps.isEmpty ? "它还有后台程序在运行，请先退出。" : "它正在运行，请先退出。", systemImage: "bolt.fill").foregroundStyle(.orange)
            Spacer()
            // 正常退出，应用可以提示保存，不强制结束。
            if !runningApps.isEmpty { Button("退出 \(session.plan.toolName)") { runningApps.forEach { $0.terminate() } } }
        }
    }

    private func row(_ item: CleanupItem) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Toggle("\(item.title)，\(item.location)", isOn: Binding(
                get: { session.selected.contains(item.id) },
                set: { on in if on { session.selected.insert(item.id) } else { session.selected.remove(item.id) } }))
                .toggleStyle(.checkbox).labelsHidden()
            description(item, note: item.warning, noteColor: .orange)
        }
        .contextMenu { Button("在访达中显示") { revealInFinder(item.location) } }
    }

    private func blockedRow(_ item: CleanupItem) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "lock").foregroundStyle(.secondary).accessibilityLabel("已锁定")
            description(item, note: item.blockedReason, noteColor: .secondary)
        }
        .contextMenu { Button("在访达中显示") { revealInFinder(item.location) } }
    }

    private func description(_ item: CleanupItem, note: String?, noteColor: Color) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                Text(item.location).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(item.location)
                if let note { Text(note).font(.callout).foregroundStyle(noteColor) }
            }
            Spacer(minLength: 12)
            Text(Format.bytes(item.bytes)).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var footer: some View {
        HStack {
            switch session.phase {
            case .review:
                let permanent = session.chosen.filter { !$0.isReversible }.count
                VStack(alignment: .leading, spacing: 2) {
                    Text("已选 \(session.chosen.count) 项，\(Format.bytes(session.plan.bytes(of: session.selected)))").monospacedDigit()
                    if permanent > 0 { Text("其中 \(permanent) 项由包管理器卸载，不能放回").font(.callout).foregroundStyle(.orange) }
                }
                Spacer()
                Button("取消", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                Button(session.plan.mode == .uninstall ? "卸载" : "移到废纸篓") { Task { await execute() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(session.chosen.isEmpty || session.isRunning)
            case .working:
                Spacer()
                Button("完成") {}.disabled(true)
            case .finished(let results):
                if results.contains(where: { $0.failure?.contains("App 管理") == true }) {
                    Button("打开系统设置") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") { NSWorkspace.shared.open(url) }
                    }
                }
                Spacer()
                Button("完成", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
    }
}

struct CleanupResultView: View {
    let results: [CleanupResult]
    let plan: CleanupPlan

    var body: some View {
        let done = results.filter { $0.failure == nil }
        let failed = results.filter { $0.failure != nil }
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Label(failed.isEmpty ? "已完成" : done.isEmpty ? "没有处理任何内容" : "部分完成",
                          systemImage: failed.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.headline).foregroundStyle(failed.isEmpty ? .green : .orange)
                    if !done.isEmpty {
                        Text("处理了 \(done.count) 项，共 \(Format.bytes(plan.bytes(of: Set(done.map(\.id)))))。")
                        if plan.items.contains(where: { item in item.isReversible && done.contains { $0.id == item.id } }) {
                            Text("移到废纸篓的内容可以在“清理记录”里放回。清空废纸篓后，空间才会真正释放。").foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            if !failed.isEmpty { Section("没有处理") { ForEach(failed) { row($0) } } }
            if !done.isEmpty { Section("已处理") { ForEach(done) { row($0) } } }
        }
        .formStyle(.grouped)
    }

    private func row(_ result: CleanupResult) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(result.title)
            Text(result.location).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            if let failure = result.failure { Text(failure).font(.callout).foregroundStyle(.orange) }
        }
        .padding(.vertical, 2)
    }
}

struct HistoryView: View {
    let model: AppModel
    let rescan: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("清理记录").font(.title2.weight(.semibold))
                Text("清空废纸篓之前，移走的内容都可以放回原处。").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Divider()
            List(model.history) { record in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.toolName)
                            Text("\(Format.day(record.date))，\(record.entries.count + record.permanent.count + record.loginItems.count) 项，\(Format.bytes(record.bytes))")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.restoringRecord == record.id {
                            ProgressView().controlSize(.small)
                        } else if record.canPutBack {
                            Button("放回原处") { Task { await model.putBack(record); await rescan() } }
                                .disabled(model.restoringRecord != nil)
                        }
                    }
                    DisclosureGroup("查看内容") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(record.entries, id: \.trashed) { Text(($0.original as NSString).abbreviatingWithTildeInPath) }
                            ForEach(record.loginItems, id: \.self) { Text("登录项：\(($0 as NSString).abbreviatingWithTildeInPath)") }
                            ForEach(record.permanent, id: \.self) { Text("\($0)，不能放回") }
                        }
                        .font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
            .overlay {
                if let error = model.historyError {
                    ContentUnavailableView("没能读取清理记录", systemImage: "exclamationmark.triangle", description: Text(error))
                } else if model.history.isEmpty {
                    ContentUnavailableView("还没有清理记录", systemImage: "clock", description: Text("卸载或清理之后，会在这里留下记录"))
                }
            }
        }
    }
}
