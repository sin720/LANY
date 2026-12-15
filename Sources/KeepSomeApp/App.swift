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
struct KeepSomeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()
    @AppStorage("idleDays") private var idleDays = 60
    @AppStorage("checkLoginItems") private var checkLoginItems = false
    @AppStorage("showSidebar") private var showSidebar = true
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some Scene {
        Window("去留", id: "main") {
            ContentView(model: model, idleDays: $idleDays, checkLoginItems: $checkLoginItems, showSidebar: showSidebar)
                .frame(minWidth: 980, minHeight: 560)
                .onChange(of: appearance, initial: true) { appearance.apply() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 820)
        .commands {
            CommandGroup(replacing: .appSettings) { SettingsButton(title: "设置…").keyboardShortcut(",") }
            CommandGroup(after: .textEditing) {
                Button("查找") { model.searchRequests += 1 }.keyboardShortcut("f")
            }
            CommandGroup(after: .toolbar) {
                Button("重新扫描") {
                    Task { await model.scan(idleDays: idleDays, loginItems: checkLoginItems) }
                }
                .keyboardShortcut("r")
                Picker("闲置标准", selection: $idleDays) {
                    ForEach(idleDayOptions, id: \.self) { Text("\($0) 天没用").tag($0) }
                }
                Toggle("检查登录项", isOn: $checkLoginItems)
                Divider()
                Button(showSidebar ? "隐藏目录" : "显示目录") { showSidebar.toggle() }
                    .keyboardShortcut("s", modifiers: [.command, .control])
                Picker("外观", selection: $appearance) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
        }

        // 系统的 Settings 窗口去不掉标题栏，所以用普通窗口，菜单和快捷键自己接。
        Window("设置", id: SettingsButton.window) {
            SettingsView(model: model, idleDays: $idleDays, checkLoginItems: $checkLoginItems, showSidebar: $showSidebar, appearance: $appearance)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultSize(width: 600, height: 700)
        .commandsRemoved()
    }
}
