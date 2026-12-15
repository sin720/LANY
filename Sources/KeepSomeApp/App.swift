// SPDX-License-Identifier: GPL-3.0-only
import KeepSomeCore
import SwiftUI

@main
struct KeepSomeApp: App {
    @State private var model = AppModel()
    @AppStorage("idleDays") private var idleDays = 60
    @AppStorage("checkLoginItems") private var checkLoginItems = false

    var body: some Scene {
        Window("去留", id: "main") {
            ContentView(model: model, idleDays: $idleDays, checkLoginItems: $checkLoginItems)
                .frame(minWidth: 900, minHeight: 520)
        }
        .defaultSize(width: 1180, height: 720)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("重新扫描") {
                    Task { await model.scan(idleDays: idleDays, loginItems: checkLoginItems) }
                }
                .keyboardShortcut("r")
                Picker("闲置标准", selection: $idleDays) {
                    ForEach(idleDayOptions, id: \.self) { Text("\($0) 天没用").tag($0) }
                }
                Toggle("检查登录项", isOn: $checkLoginItems)
            }
        }
    }
}
