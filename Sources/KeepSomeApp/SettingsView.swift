// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import KeepSomeCore
import SwiftUI

/// “去留 › 设置…”（⌘,）。改动立刻生效，没有“保存”按钮。
struct SettingsView: View {
    let model: AppModel
    @Binding var idleDays: Int
    @Binding var checkLoginItems: Bool
    @Binding var showSidebar: Bool
    @Binding var appearance: Appearance

    @AppStorage(Pane.masthead.rawValue) private var mastheadHeight = Pane.masthead.standard
    @AppStorage(Pane.sidebar.rawValue) private var sidebarWidth = Pane.sidebar.standard
    @AppStorage(Pane.inspector.rawValue) private var inspectorWidth = Pane.inspector.standard

    private static let rules = try? RuleLibrary.bundled()
    private static let records = "~/Library/Application Support/KeepSome"

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Block(title: "外观") {
                        SettingRow("配色") {
                            Choices(title: "配色", options: Appearance.allCases.map { ($0, $0.title) }, selection: $appearance)
                        }
                        SettingRow("显示目录", "主窗口左侧的分类目录") {
                            Toggle("显示目录", isOn: $showSidebar).toggleStyle(OnOffStyle())
                        }
                        SettingRow("各栏大小", "拖动主窗口里的分隔线调整，双击分隔线恢复单独一栏") {
                            Button("恢复默认") {
                                mastheadHeight = Pane.masthead.standard
                                sidebarWidth = Pane.sidebar.standard
                                inspectorWidth = Pane.inspector.standard
                            }
                            .buttonStyle(.block)
                            .disabled(mastheadHeight == Pane.masthead.standard && sidebarWidth == Pane.sidebar.standard
                                && inspectorWidth == Pane.inspector.standard)
                        }
                    }
                    Block(title: "扫描") {
                        SettingRow("多久没用算闲置", "改动后会重新扫描") {
                            Choices(title: "多久没用算闲置", options: idleDayOptions.map { ($0, "\($0) 天") }, selection: $idleDays)
                        }
                        SettingRow("检查登录项", "找出登录后自动打开的应用。第一次检查时，macOS 会请你授权") {
                            Toggle("检查登录项", isOn: $checkLoginItems).toggleStyle(OnOffStyle())
                        }
                        if checkLoginItems, model.loginItemsFailed {
                            NoticeRow(tag: "没有读到", text: "请在“自动化”里允许“去留”控制“System Events”，再重新扫描") {
                                Button("打开系统设置") { openPrivacySettings("Privacy_Automation") }.buttonStyle(.wordLink)
                            }
                            .ruled()
                        }
                    }
                    Block(title: "系统权限") {
                        SettingRow("App 管理", "卸载其他开发者的应用时，macOS 可能要求先允许“去留”") {
                            Button("打开系统设置") { openPrivacySettings("Privacy_AppBundles") }.buttonStyle(.block)
                        }
                    }
                    kept
                    Block(title: "本机记录") {
                        let exists = FileManager.default.fileExists(atPath: (Self.records as NSString).expandingTildeInPath)
                        SettingRow("清理和自启的恢复信息", exists ? "只存在这台 Mac 上。删掉后，就不能在这里放回或恢复了" : "还没有记录。清理或停用自启之后才会有") {
                            Button("在访达中显示") { revealInFinder(Self.records) }.buttonStyle(.block)
                                .disabled(!exists)
                        }
                    }
                    Block(title: "关于") {
                        fact("版本", version)
                        if let rules = Self.rules { fact("规则库", "\(rules.tools.count) 个工具，更新于 \(rules.updated)") }
                        fact("字体", Typeface.current.title)
                        fact("许可证", "GPL-3.0")
                    }
                }
                .padding(.bottom, 28)
            }
        }
        .frame(width: 600).frame(minHeight: 420, maxHeight: .infinity)
        .background(Color.ground)
        .foregroundStyle(Color.ink)
        .tint(.ink)
        .ignoresSafeArea()
        .onChange(of: appearance) { appearance.apply() }
    }

    private var header: some View {
        Text(display: "设置", 56).accessibilityAddTraits(.isHeader)
            .padding(.leading, -1).padding(.bottom, -5)
            .foregroundStyle(Color.chalk)
            .padding(.horizontal, 20).padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 112, alignment: .bottom)
            .background { Hide() }
            .overlay { WindowDragArea().accessibilityHidden(true) }
    }

    // MARK: 已留下的

    private struct Kept: Identifiable {
        let id: String
        let name: String
        let reason: String
    }
    /// 工具已经卸载、或情况变了的也列出来，这些在“去留建议”里看不到。
    private var keptItems: [Kept] {
        model.keptAdvice.map { id in
            let parts = id.components(separatedBy: "|")
            return Kept(id: id, name: model.ruleNames[parts[0]] ?? parts[0],
                        reason: Advice.Reason(rawValue: parts.last ?? "")?.title ?? "")
        }
        .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    private var kept: some View {
        let items = keptItems
        return Block(title: "已留下", count: items.isEmpty ? nil : items.count) {
            if items.isEmpty {
                Text("在“去留建议”里选了“留下”的工具，会列在这里").copy().quiet().ruled()
            }
            ForEach(items) { item in
                SettingRow(item.name, item.reason) {
                    Button("重新提醒") { model.remindAgain(item.id) }.buttonStyle(.block)
                        .accessibilityLabel("重新提醒 \(item.name)")
                }
            }
        }
    }

    // MARK: 关于

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "—") (构建 \(info?["CFBundleVersion"] as? String ?? "—"))"
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title).label(13)
            Spacer(minLength: 0)
            Text(value).copy().textSelection(.enabled)
        }
        .ruled()
        .accessibilityElement(children: .combine)
    }
}

/// 左边是名称和说明，右边是控件。
private struct SettingRow<Control: View>: View {
    let title: String
    let note: String?
    let control: Control

    init(_ title: String, _ note: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.note = note
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).label(13)
                if let note { Text(note).copy(12).quiet().lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            control.fixedSize()
        }
        .frame(minHeight: 26)
        .ruled()
    }
}

/// 几选一，和“开 / 关”同一种样子。
private struct Choices<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title).label(12).foregroundStyle(selected ? Color.onMarker : .quiet)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(selected ? Color.marker : .clear).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .overlay(Rectangle().strokeBorder(Color.ink, lineWidth: 1))
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

/// 打开“隐私与安全性”里的某一页。
@MainActor
func openPrivacySettings(_ page: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") { NSWorkspace.shared.open(url) }
}
