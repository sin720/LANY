// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import KeepSomeCore
import SwiftUI

/// “LANY › 设置…”（⌘,）。改动立刻生效，没有“保存”按钮。
struct SettingsView: View {
    let model: AppModel
    @Binding var idleDays: Int
    @Binding var checkLoginItems: Bool
    @Binding var showSidebar: Bool
    @Binding var appearance: Appearance
    @Binding var theme: Theme
    @Binding var language: Language

    private static let rules = try? RuleLibrary.bundled()
    private static let records = "~/Library/Application Support/KeepSome"

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Block(title: L("外观", "Appearance")) {
                        SettingRow(L("语言 / Language", "Language / 语言"),
                                   L("立即生效。菜单栏里由系统提供的项目，下次打开时更换", "Applies right away. Menu items provided by macOS change the next time you open LANY")) {
                            Choices(title: L("语言", "Language"), options: Language.allCases.map { ($0, $0.title) }, selection: $language)
                                // 清理进行到一半时不换，免得同一个窗口里两种文字。
                                .disabled(model.cleanup != nil)
                        }
                        SettingRow(L("配色", "Colors")) {
                            Choices(title: L("配色", "Colors"), options: Appearance.allCases.map { ($0, $0.title) }, selection: $appearance)
                        }
                        SettingRow(L("主题", "Theme"), L("四页页头的颜色", "The colors of the four page headers")) {
                            ThemeChoices(selection: $theme)
                        }
                        SettingRow(L("显示目录", "Show sidebar"), L("“工具”页左侧的分类目录", "The list of categories on the left of the Tools page")) {
                            Toggle(L("显示目录", "Show sidebar"), isOn: $showSidebar).toggleStyle(OnOffStyle())
                        }
                    }
                    Block(title: L("扫描", "Scanning")) {
                        SettingRow(L("多久没用算闲置", "Idle after"), L("改动后会重新扫描", "Changing this scans again")) {
                            Choices(title: L("多久没用算闲置", "Idle after"), options: idleDayOptions.map { ($0, L("\($0) 天", "\($0) days")) }, selection: $idleDays)
                        }
                        SettingRow(L("检查登录项", "Check login items"), L("找出登录后自动打开的应用。第一次检查时，macOS 会请你授权", "Finds apps that open when you log in. macOS will ask for your permission the first time")) {
                            Toggle(L("检查登录项", "Check login items"), isOn: $checkLoginItems).toggleStyle(OnOffStyle())
                        }
                        if checkLoginItems, model.loginItemsFailed {
                            NoticeRow(tag: L("没有读到", "Not read"), text: L("请在“自动化”里允许“LANY”控制“System Events”，再重新扫描", "Allow LANY to control System Events under Automation, then scan again")) {
                                Button(L("打开系统设置", "Open System Settings")) { openPrivacySettings("Privacy_Automation") }.buttonStyle(.wordLink)
                            }
                            .ruled()
                        }
                    }
                    Block(title: L("系统权限", "Permissions")) {
                        SettingRow(L("App 管理", "App Management"), L("卸载其他开发者的应用时，macOS 可能要求先允许“LANY”", "macOS may ask you to allow LANY before it can uninstall other developers' apps")) {
                            Button(L("打开系统设置", "Open System Settings")) { openPrivacySettings("Privacy_AppBundles") }.buttonStyle(.block)
                        }
                    }
                    kept
                    Block(title: L("本机记录", "Local Records")) {
                        let exists = FileManager.default.fileExists(atPath: (Self.records as NSString).expandingTildeInPath)
                        SettingRow(L("清理和自启的恢复信息", "Restore information"), exists ? L("只存在这台 Mac 上。删掉后，就不能在这里放回或恢复了", "Stored only on this Mac. Without it, nothing can be put back or turned back on from here") : L("还没有记录。清理或停用自启之后才会有", "Nothing yet. It appears after you clean something up or turn off an autostart item")) {
                            Button(L("在访达中显示", "Show in Finder")) { revealInFinder(Self.records) }.buttonStyle(.block)
                                .disabled(!exists)
                        }
                    }
                    Block(title: L("关于", "About")) {
                        fact(L("版本", "Version"), version)
                        if let rules = Self.rules { fact(L("规则库", "Rule library"), L("\(rules.tools.count) 个工具，更新于 \(rules.updated)", "\(rules.tools.count) tools, updated \(rules.updated)")) }
                        fact(L("字体", "Font"), Typeface.current.title)
                        fact(L("许可证", "License"), "GPL-3.0")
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
        Text(display: L("设置", "Settings"), 56).accessibilityAddTraits(.isHeader)
            .padding(.leading, -1).padding(.bottom, -5)
            .foregroundStyle(Color.chalk)
            .padding(.horizontal, 20).padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 112, alignment: .bottom)
            .background(Color.coal)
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
        return Block(title: L("已留下", "Kept"), count: items.isEmpty ? nil : items.count) {
            if items.isEmpty {
                Text(L("在“去留建议”里选了“留下”的工具，会列在这里", "Tools you chose to keep in Suggestions are listed here")).copy().quiet().ruled()
            }
            ForEach(items) { item in
                SettingRow(item.name, item.reason) {
                    Button(L("重新提醒", "Suggest Again")) { model.remindAgain(item.id) }.buttonStyle(.block)
                        .accessibilityLabel(L("重新提醒 \(item.name)", "Suggest \(item.name) again"))
                }
            }
        }
    }

    // MARK: 关于

    private var version: String {
        let info = Bundle.main.infoDictionary
        return L("\(info?["CFBundleShortVersionString"] as? String ?? "—") (构建 \(info?["CFBundleVersion"] as? String ?? "—"))", "\(info?["CFBundleShortVersionString"] as? String ?? "—") (build \(info?["CFBundleVersion"] as? String ?? "—"))")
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

/// 选主题。每个选项前面排着这个主题四页的颜色。
private struct ThemeChoices: View {
    @Binding var selection: Theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Theme.allCases, id: \.self) { theme in
                let selected = theme == selection
                Button { selection = theme } label: {
                    HStack(spacing: 7) {
                        HStack(spacing: 0) {
                            ForEach(Sheet.allCases) { theme.fill($0).frame(width: 6, height: 12) }
                        }
                        .overlay(Rectangle().strokeBorder(Color.onMarker.opacity(0.35), lineWidth: 0.5))
                        Text(theme.title).label(12).foregroundStyle(selected ? Color.onMarker : .quiet)
                    }
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(selected ? Color.marker : .clear).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(theme.title).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .overlay(Rectangle().strokeBorder(Color.ink, lineWidth: 1))
        .accessibilityElement(children: .contain).accessibilityLabel(L("主题", "Theme"))
    }
}

/// 打开“隐私与安全性”里的某一页。
@MainActor
func openPrivacySettings(_ page: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") { NSWorkspace.shared.open(url) }
}
