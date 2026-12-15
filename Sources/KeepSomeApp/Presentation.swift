// SPDX-License-Identifier: GPL-3.0-only
import KeepSomeCore
import AppKit
import SwiftUI

extension ToolFilter {
    var title: String {
        switch self {
        case .all: return L("全部工具", "All Tools")
        case .idle: return L("闲置", "Idle")
        case .leftover: return L("疑似残留", "Leftovers")
        case .retired: return L("官方已停用", "Discontinued")
        case .oldVersions: return L("旧版本", "Old Versions")
        case .running: return L("正在运行", "Running")
        case .unknown: return L("使用情况未知", "Usage Unknown")
        case .category(let value): return value.title
        }
    }

    /// 标题下的一句说明，让人不看文档也知道这一组是什么。
    func explanation(idleDays: Int) -> String {
        switch self {
        case .all: return L("这台 Mac 上找到的 AI 工具", "AI tools found on this Mac")
        case .idle: return L("超过 \(idleDays) 天没打开，没有在运行，数据也没有变动", "Not opened for over \(idleDays) days\nNot running, and its data hasn't changed")
        case .leftover: return L("没有找到应用或命令，但数据还留在电脑上", "The app or command is gone\nbut its data is still on this Mac")
        case .retired: return L("官方已停止服务，或已由新产品取代", "Shut down by the maker\nor replaced by a newer product")
        case .oldVersions: return L("工具更新后留下的旧版本文件", "Old files left behind by updates")
        case .running: return L("现在正在占用内存", "Using memory right now")
        case .unknown: return L("系统没有使用记录，或几项证据互相矛盾，需要你自己判断", "No usage record, or the evidence conflicts\nYou need to judge for yourself")
        case .category: return L("同类工具放在一起比较", "Similar tools side by side")
        }
    }
}

extension ToolCategory {
    var symbol: String {
        switch self {
        case .coding: return "chevron.left.forwardslash.chevron.right"
        case .chat: return "bubble.left.and.bubble.right"
        case .browser: return "globe"
        case .voice: return "mic"
        case .media: return "photo.on.rectangle"
        case .translation: return "character.bubble"
        case .localModel: return "cpu"
        case .automation: return "gearshape.2"
        }
    }
}

extension UsageStatus {
    /// 需要你看一眼的状态，用记号笔标出来。
    var needsAttention: Bool { self == .idle || self == .leftover }
    /// 排序时把需要处理的放在前面。
    var rank: Int {
        switch self {
        case .leftover: return 0
        case .idle: return 1
        case .unknown: return 2
        case .store: return 3
        case .active: return 4
        }
    }
}

extension ToolReport {
    var appPath: String? { installs.first { $0.kind == .app }?.path }

    var statusReason: String {
        if !notes.isEmpty { return notes.joined(separator: "\n") }
        switch status {
        case .active: return L("近期打开过。", "Opened recently.")
        case .idle: return L("很久没有打开，没有在运行，数据也没有近期变动。", "Not opened for a long time, not running, and its data has not changed recently.")
        case .leftover: return L("没有找到应用或命令，但数据还在。如果应用在外置硬盘上，请先连接再扫描。", "The app or command is gone, but its data is still here. If the app is on an external drive, connect it and scan again.")
        case .unknown: return L("证据不足，无法判断。", "There is not enough evidence to tell.")
        case .store: return L("多个工具共用的模型目录，不属于某一个工具。", "A model folder shared by several tools. It does not belong to any one of them.")
        }
    }
}

extension InstallRecord {
    var sourceTitle: String {
        switch source {
        case .homebrewCask, .homebrewFormula: return "Homebrew"
        case .npm: return "npm"
        case .insideApp: return L("应用自带", "came with the app")
        case .direct: return kind == .app ? L("直接安装", "installed directly") : L("安装脚本", "install script")
        }
    }
}

extension SizedPath {
    var kindTitle: String {
        switch kind {
        case "app": return L("应用", "App")
        case "cli": return L("命令行工具", "Command-line tool")
        case "models": return L("模型", "Models")
        case "cache": return L("缓存", "Cache")
        case "config": return L("配置", "Settings")
        case "runtime": return L("运行组件", "Components")
        case "old-version": return L("旧版本", "Old Versions")
        default: return L("数据", "Data")
        }
    }
}

extension AutostartItem {
    var kindTitle: String {
        switch kind {
        case .loginItem: return L("登录项", "Login item")
        case .launchAgent: return L("后台服务", "Background service")
        case .launchDaemon: return L("系统后台服务", "System background service")
        }
    }
    var stateTitle: String {
        if disabled == true { return L("已停用", "turned off") }
        if programExists == false { return L("程序已不在", "program missing") }
        return isEffective ? L("会启动", "will start") : L("不会启动", "won't start")
    }
}

enum Format {
    static func bytes(_ value: Int64) -> String {
        value == 0 ? "—" : value.formatted(.byteCount(style: .file).locale(Locale(identifier: L("zh-Hans", "en-US"))))
    }
    static func day(_ date: Date?) -> String { date.map { DateText.day($0) } ?? L("无记录", "No record") }
    static func relative(_ date: Date) -> String { DateText.relative(date) }
}

@MainActor
func revealInFinder(_ path: String) {
    let full = (path as NSString).expandingTildeInPath
    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: full)])
}

struct ToolIcon: View {
    let tool: ToolReport
    var size: CGFloat = 22

    var body: some View {
        if let path = tool.appPath {
            Image(nsImage: NSWorkspace.shared.icon(forFile: (path as NSString).expandingTildeInPath))
                .resizable().frame(width: size, height: size)
        } else {
            Image(systemName: tool.installs.isEmpty ? tool.category.symbol : "terminal")
                .font(.system(size: size * 0.55))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}

struct StatusLabel: View {
    let status: UsageStatus

    var body: some View {
        if status.needsAttention {
            Tag(status.title)
        } else {
            Text(status.title).copy(13)
        }
    }
}
