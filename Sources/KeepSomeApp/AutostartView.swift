// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import KeepSomeCore
import SwiftUI

struct AutostartView: View {
    @Bindable var model: AppModel
    let report: ScanReport
    let idleDays: Int
    @Binding var checkLoginItems: Bool

    private let manager = AutostartManager.live()

    private func entries(_ include: (AutostartItem) -> Bool) -> [AutostartEntry] {
        report.autostartEntries.filter { include($0.item) && matchesSearch($0) }
            .sorted { $0.tool.name.localizedStandardCompare($1.tool.name) == .orderedAscending }
    }
    private func matchesSearch(_ entry: AutostartEntry) -> Bool {
        model.search.isEmpty || entry.tool.name.localizedCaseInsensitiveContains(model.search)
            || entry.item.label.localizedCaseInsensitiveContains(model.search)
    }

    var body: some View {
        let active = entries(\.isEffective)
        let disabled = entries { $0.disabled == true }
        let broken = entries { $0.disabled != true && !$0.isEffective }
        VStack(alignment: .leading, spacing: 0) {
            notice
            if active.isEmpty, disabled.isEmpty, broken.isEmpty {
                if model.search.isEmpty {
                    EmptyNote(title: "没有找到自启项", note: "已收录的 AI 工具都没有设置自启")
                } else {
                    EmptyNote.search(model.search)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        section("会自动启动", active)
                        section("已停用", disabled)
                        section("启动程序已不在", broken)
                    }
                    .padding(.bottom, 32)
                }
            }
        }
        .alert(
            "停用“\(model.pendingDisable?.tool.name ?? "")”的自启？",
            isPresented: Binding(get: { model.pendingDisable != nil }, set: { if !$0 { model.pendingDisable = nil } }),
            presenting: model.pendingDisable
        ) { entry in
            Button("停用") { change(entry, enable: false) }
            Button("取消", role: .cancel) {}
        } message: { entry in
            Text(consequence(entry.item))
        }
        .alert(
            "没能完成",
            isPresented: Binding(get: { model.autostartError != nil }, set: { if !$0 { model.autostartError = nil } }),
            presenting: model.autostartError
        ) { error in
            if error.needsSystemSettings { Button("打开系统设置", action: openLoginItemsSettings) }
            Button("好", role: .cancel) {}
        } message: { error in
            Text(error.localizedDescription)
        }
    }

    @ViewBuilder private var notice: some View {
        if model.loginItemsFailed {
            noticeRow("没有读到", AutostartError.loginItemsUnreadable.localizedDescription) { EmptyView() }
        } else if !checkLoginItems {
            noticeRow("还没检查登录项", "目前只包含后台服务。检查时 macOS 会请你授权。") {
                Button("检查登录项") { checkLoginItems = true }.buttonStyle(.block)
            }
        }
    }

    private func noticeRow(_ tag: String, _ text: String, @ViewBuilder action: () -> some View) -> some View {
        VStack(spacing: 0) {
            NoticeRow(tag: tag, text: text, action: action).padding(.horizontal, 20).padding(.vertical, 10)
            Rule()
        }
    }

    @ViewBuilder private func section(_ title: String, _ entries: [AutostartEntry]) -> some View {
        if !entries.isEmpty {
            Block(title: "(\(entries.count)) \(title)", size: 28) { ForEach(entries) { row($0) } }
        }
    }

    private func row(_ entry: AutostartEntry) -> some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.tool.name).display(24)
                Text([entry.item.kindTitle, entry.item.schedule].compactMap { $0 }.joined(separator: "，")).copy()
                if entry.item.label != entry.tool.name {
                    Text(entry.item.label).copy(12).quiet().lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
            }
            Spacer(minLength: 12)
            control(entry)
        }
        .ruled(vertical: 13)
        .contextMenu {
            if let path = entry.item.path { Button("在访达中显示") { revealInFinder(path) } }
        }
    }

    @ViewBuilder private func control(_ entry: AutostartEntry) -> some View {
        if model.changingEntry == entry.id {
            Text("正在处理…").copy().quiet()
        } else if entry.item.programExists == false {
            Text("不会启动").copy().quiet()
        } else if manager.canManage(entry.item) {
            Toggle("自启", isOn: Binding(
                get: { entry.item.disabled != true },
                set: { on in if on { change(entry, enable: true) } else { model.pendingDisable = entry } }))
                .toggleStyle(OnOffStyle())
                .disabled(model.changingEntry != nil || model.isScanning)
                .accessibilityLabel("\(entry.tool.name) 自启：\(entry.item.label)")
        } else {
            Button("在系统设置中管理", action: openLoginItemsSettings).buttonStyle(.wordLink).help("这一项需要管理员权限")
        }
    }

    private func change(_ entry: AutostartEntry, enable: Bool) {
        Task { await model.changeAutostart(entry, enable: enable, idleDays: idleDays, loginItems: checkLoginItems) }
    }

    private func consequence(_ item: AutostartItem) -> String {
        guard item.kind == .launchAgent else {
            return "以后登录时不再自动打开。正在运行的应用不会退出，随时可以在这里恢复。"
        }
        let base = "后台服务“\(item.label)”会停止运行，以后登录也不再启动。应用本身不受影响，随时可以在这里恢复。"
        let updates = [item.label, item.program ?? ""].contains { $0.localizedCaseInsensitiveContains("updat") }
        return updates ? base + "\n\n它看起来负责自动更新，停用后这个应用可能收不到新版本。" : base
    }
}

@MainActor
func openLoginItemsSettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") { NSWorkspace.shared.open(url) }
}
