// SPDX-License-Identifier: GPL-3.0-only
import KeepSomeCore
import Foundation

let usage = """
    keepsome：查看这台 Mac 上的 AI 工具。只读，不会删除或改动任何东西。

    用法：
      keepsome scan [--idle-days 天数] [--login-items] [--json]
      keepsome advise [--idle-days 天数]   列出去留建议和同类比较
      keepsome preview <工具 id 或名称>    列出卸载时会处理什么，不会执行
      keepsome rules check [文件]

    选项：
      --idle-days 天数   超过多少天没用算闲置，默认 60
      --login-items      同时检查登录项，macOS 可能会请你授权访问 System Events
      --json             输出 JSON
    """

extension Optional where Wrapped == String {
    var orEmpty: String { self ?? "" }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

func bytes(_ value: Int64) -> String {
    value == 0 ? "-" : ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
}

func day(_ date: Date?) -> String {
    guard let date else { return "-" }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
}

/// 中文在终端里占两格，按显示宽度补空格才能对齐。
func pad(_ text: String, _ width: Int) -> String {
    let shown = text.unicodeScalars.reduce(0) { total, scalar in
        let wide = (0x1100...0x115F).contains(scalar.value) || (0x2E80...0xA4CF).contains(scalar.value)
            || (0xAC00...0xD7A3).contains(scalar.value) || (0xF900...0xFAFF).contains(scalar.value)
            || (0xFE30...0xFE6F).contains(scalar.value) || (0xFF00...0xFF60).contains(scalar.value)
        return total + (wide ? 2 : 1)
    }
    return text + String(repeating: " ", count: max(1, width - shown))
}

func printReport(_ report: ScanReport) {
    let names = Dictionary(uniqueKeysWithValues: report.tools.map { ($0.id, $0.name) })
    print("找到 \(report.tools.count) 项，闲置标准：\(report.idleDays) 天没用\n")
    for category in ToolCategory.allCases {
        let tools = report.tools.filter { $0.category == category }.sorted { $0.exclusiveBytes > $1.exclusiveBytes }
        if tools.isEmpty { continue }
        print("【\(category.title)】")
        print("  " + pad("名称", 26) + pad("状态", 10) + pad("上次使用", 12) + pad("数据变动", 12) + pad("占用", 11) + pad("内存", 11) + "自启")
        for tool in tools {
            let autostart = tool.effectiveAutostart.count
            print("  " + pad(tool.name, 26) + pad(tool.status.title, 10) + pad(day(tool.lastUsed), 12)
                + pad(day(tool.lastDataChange), 12) + pad(bytes(tool.exclusiveBytes), 11) + pad(bytes(tool.memoryBytes), 11)
                + (autostart > 0 ? "\(autostart) 项" : "-"))
        }
        print("")
    }

    func section(_ title: String, _ lines: [String]) {
        if lines.isEmpty { return }
        print("■ \(title)")
        lines.forEach { print("  - \($0)") }
        print("")
    }
    section("官方已停用或被取代", report.tools.filter { $0.retirement != nil && !$0.installs.isEmpty }.map {
        "\($0.name)（\($0.retirement!.since)）：\($0.retirement!.note)"
    })
    section("闲置", report.tools.filter { $0.status == .idle }.sorted { $0.exclusiveBytes > $1.exclusiveBytes }.map {
        "\($0.name)：\(bytes($0.exclusiveBytes))，上次使用 \(day($0.lastUsed))"
    })
    section("疑似残留：没找到工具，数据还在", report.tools.filter { $0.status == .leftover }.sorted { $0.exclusiveBytes > $1.exclusiveBytes }.map {
        "\($0.name)：\(bytes($0.exclusiveBytes))" + ($0.brokenLinks.isEmpty ? "" : "，失效命令 \($0.brokenLinks.joined(separator: "、"))")
    })
    section("旧版本", report.tools.flatMap(\.oldVersions).map { "\($0.path)：\(bytes($0.bytes))" })
    section("共用目录：卸载其中一个工具时不能删", Dictionary(grouping: report.tools.flatMap { tool in
        tool.paths.filter { !$0.sharedWith.isEmpty }.map { (path: $0, owner: tool.name) }
    }, by: { $0.path.path }).sorted { $0.key < $1.key }.map { path, uses in
        let others = uses.flatMap { $0.path.sharedWith.map { names[$0] ?? $0 } }
        return "\(path)：\(bytes(uses[0].path.bytes))，\(Set(uses.map(\.owner) + others).sorted().joined(separator: "、"))"
    })
    section("可能是 AI 工具，规则库还没收录", report.unlistedApps.map { "\($0.name)（\($0.bundleId)）" })
    if !report.loginItemsChecked { print("未检查登录项。加 --login-items 可以检查。") }
}

func printAdvice(_ report: ScanReport, names: [String: String]) {
    let advice = report.advice(names: names)
    print("可以考虑清理 \(bytes(report.reviewBytes()))\n")
    for reason in Advice.Reason.allCases {
        let group = advice.filter { $0.reason == reason }
        if group.isEmpty { continue }
        print("■ \(reason.title)")
        for item in group {
            print("  - \(item.tool.name)：\(bytes(item.bytes))")
            item.evidence.forEach { print("      \($0)") }
        }
        print("")
    }
    print("同类比较：只列事实，留哪个由你决定\n")
    for group in report.comparisons {
        print("【\(group.title)】")
        for tool in group.tools {
            print("  " + pad(tool.name, 26) + pad(tool.status.title, 10) + pad(day(tool.lastUsed), 12) + bytes(tool.exclusiveBytes))
        }
        print("")
    }
}

var arguments = Array(CommandLine.arguments.dropFirst())
guard let command = arguments.first else { print(usage); exit(0) }
arguments.removeFirst()

switch command {
case "scan", "advise":
    var idleDays = 60
    var json = false
    var loginItems = false
    while let option = arguments.first {
        arguments.removeFirst()
        switch option {
        case "--json" where command == "scan": json = true
        case "--login-items" where command == "scan": loginItems = true
        case "--idle-days":
            guard let value = arguments.first.flatMap(Int.init), (1...3650).contains(value) else {
                fail("--idle-days 需要 1 到 3650 之间的整数")
            }
            idleDays = value
            arguments.removeFirst()
        default: fail("不认识的选项：\(option)\n\n\(usage)")
        }
    }
    do {
        let rules = try RuleLibrary.bundled()
        let scanner = Scanner(rules: rules, probe: .live(checkLoginItems: loginItems), idleDays: idleDays,
                              records: (try? AutostartManager.live().records()) ?? [])
        let report = scanner.scan()
        if loginItems, !report.loginItemsChecked {
            FileHandle.standardError.write(Data("没能读取登录项，可能是没有授权。\n".utf8))
        }
        if command == "advise" {
            printAdvice(report, names: rules.names)
        } else if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            print(String(decoding: try encoder.encode(report), as: UTF8.self))
        } else {
            printReport(report)
        }
    } catch { fail("扫描失败：\(error)") }

case "preview":
    guard arguments.count == 1 else { fail(usage) }
    do {
        let rules = try RuleLibrary.bundled()
        let report = Scanner(rules: rules, probe: .live(checkLoginItems: false), idleDays: 60).scan()
        let wanted = arguments[0]
        let tools = wanted == "--all" ? report.tools : report.tools.filter {
            $0.id == wanted || $0.name.localizedCaseInsensitiveCompare(wanted) == .orderedSame
        }
        if tools.isEmpty { fail("没有找到：\(wanted)") }
        for tool in tools {
            guard let plan = CleanupPlanner(rules: rules, home: NSHomeDirectory())
                .plan(for: tool, mode: tool.status == .leftover ? .leftover : .uninstall) else { continue }
            let chosen = plan.defaultSelection
            print("\(plan.toolName)：默认清理 \(bytes(plan.bytes(of: chosen)))")
            for item in plan.items {
                let mark = item.blockedReason != nil ? "锁定" : chosen.contains(item.id) ? "勾选" : "不勾"
                print("  [\(mark)] " + pad(item.group.title, 18) + pad(bytes(item.bytes), 11) + item.location
                    + (item.blockedReason ?? item.warning).map { "（\($0)）" }.orEmpty)
            }
        }
    } catch { fail("预览失败：\(error)") }

case "rules":
    guard arguments.first == "check", arguments.count <= 2 else { fail(usage) }
    do {
        let library = try arguments.count == 2 ? RuleLibrary.load(from: URL(fileURLWithPath: arguments[1])) : .bundled()
        let problems = library.validate()
        if problems.isEmpty { print("规则库通过检查，共 \(library.tools.count) 条。") } else { fail(problems.joined(separator: "\n")) }
    } catch { fail("规则库读取失败：\(error)") }

case "help", "--help", "-h": print(usage)
default: fail("不认识的命令：\(command)\n\n\(usage)")
}
