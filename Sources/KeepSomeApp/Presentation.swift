// SPDX-License-Identifier: GPL-3.0-only
import KeepSomeCore
import AppKit
import SwiftUI

extension ToolFilter {
    var title: String {
        switch self {
        case .all: return "全部工具"
        case .idle: return "闲置"
        case .leftover: return "疑似残留"
        case .retired: return "官方已停用"
        case .oldVersions: return "旧版本"
        case .running: return "正在运行"
        case .unknown: return "使用情况未知"
        case .category(let value): return value.title
        }
    }

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .idle: return "moon.zzz"
        case .leftover: return "shippingbox"
        case .retired: return "exclamationmark.triangle"
        case .oldVersions: return "clock.arrow.circlepath"
        case .running: return "bolt"
        case .unknown: return "questionmark.circle"
        case .category(let value): return value.symbol
        }
    }

    /// 标题下的一句说明，让人不看文档也知道这一组是什么。
    func explanation(idleDays: Int) -> String {
        switch self {
        case .all: return "这台 Mac 上找到的 AI 工具"
        case .idle: return "超过 \(idleDays) 天没打开，没有在运行，数据也没有变动"
        case .leftover: return "没有找到应用或命令，但数据还留在电脑上"
        case .retired: return "官方已停止服务，或已由新产品取代"
        case .oldVersions: return "工具更新后留下的旧版本文件"
        case .running: return "现在正在占用内存"
        case .unknown: return "系统没有使用记录，或几项证据互相矛盾，需要你自己判断"
        case .category: return "同类工具放在一起比较"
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
    var color: Color {
        switch self {
        case .active: return .green
        case .idle: return .orange
        case .leftover: return .red
        case .unknown, .store: return .secondary
        }
    }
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
        case .active: return "近期打开过。"
        case .idle: return "很久没有打开，没有在运行，数据也没有近期变动。"
        case .leftover: return "没有找到应用或命令，但数据还在。如果应用在外置硬盘上，请先连接再扫描。"
        case .unknown: return "证据不足，无法判断。"
        case .store: return "多个工具共用的模型目录，不属于某一个工具。"
        }
    }
}

extension InstallRecord {
    var sourceTitle: String {
        switch source {
        case .homebrewCask, .homebrewFormula: return "Homebrew"
        case .npm: return "npm"
        case .insideApp: return "应用自带"
        case .direct: return kind == .app ? "直接安装" : "安装脚本"
        }
    }
}

extension SizedPath {
    var kindTitle: String {
        switch kind {
        case "app": return "应用"
        case "cli": return "命令行工具"
        case "models": return "模型"
        case "cache": return "缓存"
        case "config": return "配置"
        case "runtime": return "运行组件"
        case "old-version": return "旧版本"
        default: return "数据"
        }
    }
}

extension AutostartItem {
    var kindTitle: String {
        switch kind {
        case .loginItem: return "登录项"
        case .launchAgent: return "后台服务"
        case .launchDaemon: return "系统后台服务"
        }
    }
    var stateTitle: String {
        if disabled == true { return "已停用" }
        if programExists == false { return "程序已不在" }
        return isEffective ? "会启动" : "不会启动"
    }
}

enum Format {
    static func bytes(_ value: Int64) -> String {
        value == 0 ? "—" : value.formatted(.byteCount(style: .file))
    }
    static func day(_ date: Date?) -> String {
        date.map { $0.formatted(.iso8601.year().month().day().dateSeparator(.dash)) } ?? "无记录"
    }
    static func relative(_ date: Date) -> String {
        let days = Calendar.current.dateComponents([.day], from: date, to: .now).day ?? 0
        switch days {
        case ..<1: return "今天"
        case ..<60: return "\(days) 天前"
        case ..<730: return "\(days / 30) 个月前"
        default: return "\(days / 365) 年前"
        }
    }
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
        HStack(spacing: 6) {
            Circle().fill(status.color).frame(width: 7, height: 7)
            Text(status.title)
        }
        .accessibilityElement(children: .combine)
    }
}
