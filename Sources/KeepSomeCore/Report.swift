// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum UsageStatus: String, Codable, Sendable {
    case active      // 近期用过
    case idle        // 有记录，且超过闲置天数
    case unknown     // 证据不足或互相矛盾
    case leftover    // 工具已不在，数据还在
    case store       // 多个工具共用的数据仓库

    public var title: String {
        switch self {
        case .active: return L("在用", "Active")
        case .idle: return L("闲置", "Idle")
        case .unknown: return L("未知", "Unknown")
        case .leftover: return L("疑似残留", "Leftover")
        case .store: return L("共用仓库", "Shared")
        }
    }
}

public struct InstallRecord: Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case app, cli }
    public enum Source: String, Codable, Sendable {
        case homebrewCask = "homebrew-cask"
        case homebrewFormula = "homebrew-formula"
        case npm
        case insideApp = "inside-app"
        case direct
    }
    public var kind: Kind
    public var path: String
    public var resolvedPath: String?
    public var version: String?
    public var source: Source
    public var lastUsed: Date?
    /// 由包管理器安装时的包名、安装前缀和所在目录，卸载时要用。
    public var packageName: String? = nil
    public var packagePrefix: String? = nil
    public var packageRoot: String? = nil
}

public struct SizedPath: Codable, Sendable {
    public var path: String
    public var kind: String
    public var bytes: Int64
    public var sharedWith: [String]
    /// 有内容读不到时为 false，此时 bytes 只是下限。
    public var complete: Bool
}

public struct AutostartItem: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case launchAgent, launchDaemon, loginItem }
    public var kind: Kind
    public var label: String
    public var path: String?
    public var program: String?
    public var programExists: Bool?
    /// nil 表示系统没有记录启用或停用状态。
    public var disabled: Bool?
    public var schedule: String?

    /// 是否真的会启动：没有被停用，并且有可启动的程序。
    public var isEffective: Bool {
        disabled != true && programExists != false && (kind == .loginItem || program != nil)
    }
}

public struct ToolReport: Codable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var category: ToolCategory
    public var status: UsageStatus
    public var installs: [InstallRecord]
    public var lastUsed: Date?
    /// 专属数据目录最近一次变动，只作参考，不等于使用时间。
    public var lastDataChange: Date?
    public var paths: [SizedPath]
    public var oldVersions: [SizedPath]
    public var brokenLinks: [String]
    public var runningProcesses: Int
    public var memoryBytes: Int64
    public var autostart: [AutostartItem]
    public var retirement: ToolRule.Retirement?
    public var notes: [String]

    /// 专属占用，包含旧版本，不含共用目录。
    public var exclusiveBytes: Int64 {
        let outside = oldVersions.filter { old in !paths.contains { old.path.hasPrefix($0.path + "/") } }
        return (paths.filter { $0.sharedWith.isEmpty } + outside).reduce(0) { $0 + $1.bytes }
    }
    public var oldVersionBytes: Int64 { oldVersions.reduce(0) { $0 + $1.bytes } }
}

public struct UnlistedApp: Codable, Sendable {
    public var name: String
    public var bundleId: String
    public var path: String
}

public struct ScanReport: Codable, Sendable {
    public var schemaVersion = 1
    public var generatedAt: Date
    public var idleDays: Int
    public var loginItemsChecked: Bool
    public var rulesUpdated: String
    public var tools: [ToolReport]
    /// 看起来像 AI 工具，但规则库还没有收录。
    public var unlistedApps: [UnlistedApp]
}
