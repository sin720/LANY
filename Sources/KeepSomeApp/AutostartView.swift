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
                    EmptyNote(title: L("没有找到自启项", "No Autostart Items"), note: L("已收录的 AI 工具都没有设置自启", "None of the AI tools KeepSome knows start on their own"))
                } else {
                    EmptyNote.search(model.search)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        section(L("会自动启动", "Starts on Its Own"), active)
                        section(L("已停用", "Turned Off"), disabled)
                        section(L("启动程序已不在", "Program Missing"), broken)
                    }
                    .padding(.bottom, 32)
                }
            }
        }
        .alert(
            L("停用“\(model.pendingDisable?.tool.name ?? "")”的自启？", "Turn off autostart for “\(model.pendingDisable?.tool.name ?? "")”?"),
            isPresented: Binding(get: { model.pendingDisable != nil }, set: { if !$0 { model.pendingDisable = nil } }),
            presenting: model.pendingDisable
        ) { entry in
            Button(L("停用", "Turn Off")) { change(entry, enable: false) }
            Button(L("取消", "Cancel"), role: .cancel) {}
        } message: { entry in
            Text(consequence(entry.item))
        }
        .alert(
            L("没能完成", "Could Not Finish"),
            isPresented: Binding(get: { model.autostartError != nil }, set: { if !$0 { model.autostartError = nil } }),
            presenting: model.autostartError
        ) { error in
            if error.needsSystemSettings { Button(L("打开系统设置", "Open System Settings"), action: openLoginItemsSettings) }
            Button(L("好", "OK"), role: .cancel) {}
        } message: { error in
            Text(error.localizedDescription)
        }
    }

    @ViewBuilder private var notice: some View {
        if model.loginItemsFailed {
            noticeRow(L("没有读到", "Not Read"), AutostartError.loginItemsUnreadable.localizedDescription) { EmptyView() }
        } else if !checkLoginItems {
            noticeRow(L("还没检查登录项", "Login items not checked"), L("目前只包含后台服务。检查时 macOS 会请你授权。", "Only background services are listed. macOS will ask for your permission to check.")) {
                Button(L("检查登录项", "Check Login Items")) { checkLoginItems = true }.buttonStyle(.block)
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
            Block(title: title, count: entries.count, size: 28) { ForEach(entries) { row($0) } }
        }
    }

    private func row(_ entry: AutostartEntry) -> some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text(display: entry.tool.name, 24)
                Text([entry.item.kindTitle, entry.item.schedule].compactMap { $0 }.joined(separator: L("，", ", "))).copy()
                if entry.item.label != entry.tool.name {
                    Text(entry.item.label).copy(12).quiet().lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
            }
            Spacer(minLength: 12)
            control(entry)
        }
        .ruled(vertical: 13)
        .contextMenu {
            if let path = entry.item.path { Button(L("在访达中显示", "Show in Finder")) { revealInFinder(path) } }
        }
    }

    @ViewBuilder private func control(_ entry: AutostartEntry) -> some View {
        if model.changingEntry == entry.id {
            Text(L("正在处理…", "Working…")).copy().quiet()
        } else if entry.item.programExists == false {
            Text(L("不会启动", "Won't start")).copy().quiet()
        } else if manager.canManage(entry.item) {
            Toggle(L("自启", "Autostart"), isOn: Binding(
                get: { entry.item.disabled != true },
                set: { on in if on { change(entry, enable: true) } else { model.pendingDisable = entry } }))
                .toggleStyle(OnOffStyle())
                .disabled(model.changingEntry != nil || model.isScanning)
                .accessibilityLabel(L("\(entry.tool.name) 自启：\(entry.item.label)", "\(entry.tool.name) autostart: \(entry.item.label)"))
        } else {
            Button(L("在系统设置中管理", "Manage in System Settings"), action: openLoginItemsSettings).buttonStyle(.wordLink).help(L("这一项需要管理员权限", "This item needs administrator rights"))
        }
    }

    private func change(_ entry: AutostartEntry, enable: Bool) {
        Task { await model.changeAutostart(entry, enable: enable, idleDays: idleDays, loginItems: checkLoginItems) }
    }

    private func consequence(_ item: AutostartItem) -> String {
        guard item.kind == .launchAgent else {
            return L("以后登录时不再自动打开。正在运行的应用不会退出，随时可以在这里恢复。", "It will no longer open when you log in. The app keeps running if it is open, and you can turn this back on here at any time.")
        }
        let base = L("后台服务“\(item.label)”会停止运行，以后登录也不再启动。应用本身不受影响，随时可以在这里恢复。", "The background service “\(item.label)” will stop and won't start again when you log in. The app itself is not affected, and you can turn this back on here at any time.")
        let updates = [item.label, item.program ?? ""].contains { $0.localizedCaseInsensitiveContains("updat") }
        return updates ? base + L("\n\n它看起来负责自动更新，停用后这个应用可能收不到新版本。", "\n\nIt seems to handle automatic updates. With it off, the app may stop getting new versions.") : base
    }
}

@MainActor
func openLoginItemsSettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") { NSWorkspace.shared.open(url) }
}
