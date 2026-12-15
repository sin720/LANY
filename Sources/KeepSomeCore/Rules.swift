// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum ToolCategory: String, Codable, CaseIterable, Sendable {
    case coding, chat, browser, voice, media, translation
    case localModel = "local-model"
    case automation

    public var title: String {
        switch self {
        case .coding: return "编程"
        case .chat: return "聊天助手"
        case .browser: return "AI 浏览器"
        case .voice: return "语音与输入"
        case .media: return "图像与视频"
        case .translation: return "翻译"
        case .localModel: return "本地模型"
        case .automation: return "自动化"
        }
    }
}

public enum DataKind: String, Codable, Sendable {
    case data, config, cache, models, runtime
}

public struct ToolRule: Codable, Sendable {
    /// `store` 是多个工具共用的数据仓库，本身不是可安装的工具。
    public enum Kind: String, Codable, Sendable { case tool, store }

    public struct Executable: Codable, Sendable {
        public var name: String
        /// 命令名容易重名时，解析后的真实路径必须包含其中一段才算匹配。
        public var mustResolveTo: [String]
    }
    public struct Packages: Codable, Sendable {
        public var cask: [String]
        public var brew: [String]
        public var npm: [String]
    }
    public struct DataPath: Codable, Sendable {
        public var path: String
        public var kind: DataKind
        /// 共用这个目录的其他工具 id。
        public var sharedWith: [String]
    }
    public struct VersionStore: Codable, Sendable {
        public var path: String
        public var currentLink: String
    }
    public struct StaleFile: Codable, Sendable {
        public var directory: String
        public var prefix: String
        public var suffix: String
    }
    public struct Retirement: Codable, Sendable {
        public var since: String
        public var replacedBy: [String]
        public var note: String
        public var source: String
    }

    public var id: String
    public var name: String
    public var category: ToolCategory
    public var kind: Kind
    /// 标识的出处：公开网址，或 `local-install`（在真实安装中读到）。
    public var source: String
    public var bundleIds: [String]
    public var executables: [Executable]
    public var packages: Packages
    public var dataPaths: [DataPath]
    /// LaunchAgent / LaunchDaemon 标签前缀。
    public var launchLabels: [String]
    public var versionStores: [VersionStore]
    public var staleFiles: [StaleFile]
    public var retirement: Retirement?
}

public struct RuleLibrary: Codable, Sendable {
    public var schemaVersion: Int
    public var updated: String
    public var tools: [ToolRule]

    public var names: [String: String] { Dictionary(tools.map { ($0.id, $0.name) }) { first, _ in first } }

    public static func bundled() throws -> RuleLibrary {
        // 打包成 .app 时，规则库放在应用自己的 Resources 里。
        if let url = Bundle.main.url(forResource: "rules", withExtension: "json") { return try load(from: url) }
        guard let url = Bundle.module.url(forResource: "rules", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try load(from: url)
    }

    public static func load(from url: URL) throws -> RuleLibrary {
        try JSONDecoder().decode(RuleLibrary.self, from: Data(contentsOf: url))
    }

    /// 返回规则库中的问题；空数组表示通过。
    public func validate() -> [String] {
        var problems: [String] = []
        var seen = Set<String>()
        var bundleOwners: [String: String] = [:]
        let ids = Set(tools.map(\.id))

        for tool in tools {
            func fail(_ message: String) { problems.append("\(tool.id)：\(message)") }

            if !seen.insert(tool.id).inserted { fail("id 重复") }
            if tool.kind == .tool, tool.bundleIds.isEmpty, tool.executables.isEmpty {
                fail("没有任何可识别的标识")
            }
            if tool.source != "local-install", !tool.source.hasPrefix("https://") {
                fail("source 必须是 https 链接或 local-install")
            }
            for bundle in tool.bundleIds.map({ $0.lowercased() }) {
                if let owner = bundleOwners[bundle] { fail("应用标识 \(bundle) 已被 \(owner) 使用") }
                bundleOwners[bundle] = tool.id
            }
            let paths = tool.dataPaths.map(\.path) + tool.versionStores.flatMap { [$0.path, $0.currentLink] }
                + tool.staleFiles.map(\.directory)
            for path in paths {
                let parts = path.split(separator: "/")
                // 至少要在个人目录下具体到某个工具，避免把公共目录当成工具数据。
                if !path.hasPrefix("~/") || parts.contains("..") || path.contains("*") {
                    fail("路径必须是 ~/ 开头的具体路径：\(path)")
                }
                if path.hasPrefix("~/Library/Containers") || path.hasPrefix("~/Library/Group Containers") {
                    fail("不读取其他应用的沙盒目录：\(path)")
                }
            }
            for data in tool.dataPaths {
                let trimmed = data.path.hasSuffix("/") ? String(data.path.dropLast()) : data.path
                if PathGuard.tooBroad.contains(trimmed) { fail("数据目录范围过大：\(data.path)") }
                for other in data.sharedWith where !ids.contains(other) || other == tool.id {
                    fail("sharedWith 引用无效：\(other)")
                }
            }
            if let retirement = tool.retirement {
                if !retirement.source.hasPrefix("https://") { fail("停用信息必须附来源链接") }
                for other in retirement.replacedBy where !ids.contains(other) || other == tool.id {
                    fail("replacedBy 引用无效：\(other)")
                }
            }
        }

        // 同一路径被多个工具声明时，必须互相标明共用，否则卸载时会误伤。
        var claims: [String: [(id: String, shared: Set<String>)]] = [:]
        for tool in tools {
            for data in tool.dataPaths { claims[data.path, default: []].append((tool.id, Set(data.sharedWith))) }
        }
        for (path, owners) in claims where owners.count > 1 {
            for owner in owners {
                let missing = Set(owners.map(\.id)).subtracting([owner.id]).subtracting(owner.shared)
                if !missing.isEmpty {
                    problems.append("\(owner.id)：\(path) 还被 \(missing.sorted().joined(separator: "、")) 使用，但没有写进 sharedWith")
                }
            }
        }
        return problems.sorted()
    }
}
