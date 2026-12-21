// SPDX-License-Identifier: GPL-3.0-only
import KeepSomeCore
import SwiftUI

private final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct SettingsButton: View {
    static let window = "settings"
    let title: String
    @Environment(\.openWindow) private var openWindow

    var body: some View { Button(title) { openWindow(id: Self.window) } }
}

@main
enum Launcher {
    /// 系统菜单的语言在应用启动时就定下来了，所以要赶在它之前设好。
    @MainActor static func main() {
        Language.current = UserDefaults.standard.string(forKey: KeepSomeApp.languageKey).flatMap(Language.init) ?? .system
        useSystemMenus(in: .current)
        KeepSomeApp.main()
    }

    static func useSystemMenus(in language: Language) {
        UserDefaults.standard.set([language.systemCode], forKey: "AppleLanguages")
    }
}

struct KeepSomeApp: App {
    static let languageKey = "language"
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()
    @AppStorage("idleDays") private var idleDays = 60
    @AppStorage("checkLoginItems") private var checkLoginItems = false
    @AppStorage("showSidebar") private var showSidebar = true
    @AppStorage("appearance") private var appearance = Appearance.system
    @AppStorage(Theme.key) private var theme = Theme.standard
    // 没有手动选过时，用启动时按系统语言定下的那一种。
    @AppStorage(KeepSomeApp.languageKey) private var language = Language.current

    private var languageChoice: Binding<Language> {
        Binding(get: { language }, set: { new in
            guard new != language else { return }
            Language.current = new
            Launcher.useSystemMenus(in: new)
            model.languageChanged()
            language = new
        })
    }

    var body: some Scene {
        Window("LANY", id: "main") {
            ContentView(model: model, idleDays: $idleDays, checkLoginItems: $checkLoginItems, showSidebar: showSidebar)
                .frame(minWidth: 980, minHeight: 600)
                .onChange(of: appearance, initial: true) { appearance.apply() }
                .navigationTitle("LANY")
                // 换语言后整个重建，并重新扫描：扫描结果里也有文字。
                .id(language)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 820)
        .commands {
            CommandGroup(replacing: .appSettings) { SettingsButton(title: L("设置…", "Settings…")).keyboardShortcut(",") }
            CommandGroup(after: .textEditing) {
                Button(L("查找", "Find")) { model.searchRequests += 1 }.keyboardShortcut("f")
            }
            CommandGroup(after: .toolbar) {
                Button(L("重新扫描", "Scan Again")) {
                    Task { await model.scan(idleDays: idleDays, loginItems: checkLoginItems) }
                }
                .keyboardShortcut("r")
                Picker(L("闲置标准", "Idle After"), selection: $idleDays) {
                    ForEach(idleDayOptions, id: \.self) { Text(L("\($0) 天没用", "\($0) Days Unused")).tag($0) }
                }
                Toggle(L("检查登录项", "Check Login Items"), isOn: $checkLoginItems)
                Divider()
                // 层叠的几页，⌘1 到 ⌘4 直接翻到那一页。
                ForEach(Sheet.allCases) { sheet in
                    Button(sheet.name) { model.sheet = sheet }.keyboardShortcut(KeyEquivalent(Character("\(sheet.rawValue + 1)")))
                }
                Divider()
                Button(showSidebar ? L("隐藏目录", "Hide Sidebar") : L("显示目录", "Show Sidebar")) { showSidebar.toggle() }
                    .keyboardShortcut("s", modifiers: [.command, .control])
                Picker(L("外观", "Appearance"), selection: $appearance) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker(L("主题", "Theme"), selection: $theme) {
                    ForEach(Theme.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
        }

        // 系统的 Settings 窗口去不掉标题栏，所以用普通窗口，菜单和快捷键自己接。
        Window(L("设置", "Settings"), id: SettingsButton.window) {
            SettingsView(model: model, idleDays: $idleDays, checkLoginItems: $checkLoginItems, showSidebar: $showSidebar, appearance: $appearance, theme: $theme, language: languageChoice)
                .navigationTitle(L("设置", "Settings"))
                .id(language)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultSize(width: 600, height: 700)
        .commandsRemoved()
    }
}
