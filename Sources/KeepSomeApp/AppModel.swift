// SPDX-License-Identifier: GPL-3.0-only
import KeepSomeCore
import Foundation
import Observation

/// 层叠的几页，一页一项功能。顺序就是从后到前叠放的顺序。
enum Sheet: Int, CaseIterable, Identifiable {
    case tools, advice, autostart, history

    var id: Int { rawValue }
    /// 印在页头左上角的编号。
    var number: String { "0\(rawValue + 1)" }
    var name: String {
        switch self {
        case .tools: return L("工具", "Tools")
        case .advice: return L("去留建议", "Suggestions")
        case .autostart: return L("开机自启", "Autostart")
        case .history: return L("清理记录", "Cleanup Log")
        }
    }
}

/// “工具”页左侧目录里的一项。
enum SidebarItem: Hashable {
    case filter(ToolFilter)
    case unlisted
}

enum AdvicePage: Hashable { case advice, comparison }

@MainActor @Observable
final class AppModel {
    private(set) var report: ScanReport?
    private(set) var isScanning = false
    private(set) var errorMessage: String?
    /// 用户要求检查登录项，但系统没有返回结果，通常是没有授权。
    private(set) var loginItemsFailed = false

    /// 现在展开的是哪一页。
    var sheet = Sheet.tools
    var sidebar = SidebarItem.filter(.all)
    var search = ""
    /// 每加一次，搜索框就获得一次焦点。
    var searchRequests = 0
    var selection: ToolReport.ID?
    var advicePage = AdvicePage.advice

    /// 等待用户确认停用的项目。
    var pendingDisable: AutostartEntry?
    var autostartError: AutostartError?
    /// 正在停用或恢复的项目 id，期间不接受其他操作。
    private(set) var changingEntry: AutostartEntry.ID?

    var cleanup: CleanupSession?
    /// 正在统计要清理的内容。
    private(set) var isPlanning = false
    private(set) var history: [CleanupRecord] = []
    private(set) var historyError: String?
    private(set) var restoringRecord: CleanupRecord.ID?
    /// 没能放回的项目和原因。
    var putBackProblems: [String] = []

    /// 用户决定留下、不再提醒的建议。
    private(set) var keptAdvice = Set(UserDefaults.standard.stringArray(forKey: "keptAdvice") ?? [])
    /// 规则库里全部工具的名称，没有安装的后继产品也要能显示名字。
    private(set) var ruleNames = (try? RuleLibrary.bundled())?.names ?? [:]

    private var generation = 0

    var filter: ToolFilter {
        if case .filter(let value) = sidebar { return value }
        return .all
    }
    var visibleTools: [ToolReport] { report?.tools(matching: filter, search: search) ?? [] }
    var selectedTool: ToolReport? {
        guard case .filter = sidebar else { return nil }
        return visibleTools.first { $0.id == selection }
    }

    /// 旧的结果还是上一种语言，清掉后由主窗口重新扫描。
    func languageChanged() {
        ruleNames = (try? RuleLibrary.bundled())?.names ?? [:]
        report = nil
        errorMessage = nil
    }

    /// 重新扫描。扫描期间保留上一次的结果；连续触发时只采用最后一次。
    func scan(idleDays: Int, loginItems: Bool) async {
        generation += 1
        let current = generation
        isScanning = true
        let result = await Task.detached(priority: .userInitiated) {
            Result {
                // 记录读不出来时照样可以扫描，停用操作会另行报错。
                Scanner(rules: try RuleLibrary.bundled(), probe: .live(checkLoginItems: loginItems), idleDays: idleDays,
                        records: (try? AutostartManager.live().records()) ?? []).scan()
            }
        }.value
        guard current == generation else { return }
        isScanning = false
        loadHistory()
        switch result {
        case .success(let value):
            report = value
            errorMessage = nil
            loginItemsFailed = loginItems && !value.loginItemsChecked
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }

    func changeAutostart(_ entry: AutostartEntry, enable: Bool, idleDays: Int, loginItems: Bool) async {
        guard changingEntry == nil else { return }
        changingEntry = entry.id
        let failure: AutostartError? = await Task.detached(priority: .userInitiated) {
            do {
                let manager = AutostartManager.live()
                if enable { try manager.restore(entry.item) } else { try manager.disable(entry.item, toolId: entry.tool.id) }
                return nil
            } catch { return error as? AutostartError ?? .notApplied }
        }.value
        // 不管成败都重新扫描，界面只显示系统的真实状态。
        await scan(idleDays: idleDays, loginItems: loginItems)
        changingEntry = nil
        autostartError = failure
    }

    func setKept(_ advice: Advice, _ keep: Bool) {
        if keep { keptAdvice.insert(advice.id) } else { keptAdvice.remove(advice.id) }
        saveKeptAdvice()
    }

    /// 取消“留下”，情况还在的话会重新出现在去留建议里。
    func remindAgain(_ id: Advice.ID) {
        keptAdvice.remove(id)
        saveKeptAdvice()
    }

    private func saveKeptAdvice() { UserDefaults.standard.set(keptAdvice.sorted(), forKey: "keptAdvice") }

    // MARK: 清理

    private func loadHistory() {
        do {
            history = try CleanupExecutor.live(rules: .bundled()).history()
            historyError = nil
        } catch {
            history = []
            historyError = error.localizedDescription
        }
    }

    /// 只统计并打开预览，不做任何改动。
    func prepareCleanup(_ tool: ToolReport, mode: CleanupMode) async {
        guard !isPlanning, cleanup == nil else { return }
        isPlanning = true
        let prepared: (plan: CleanupPlan, isRunning: Bool)? = await Task.detached(priority: .userInitiated) {
            guard let rules = try? RuleLibrary.bundled(),
                let plan = CleanupPlanner(rules: rules, home: NSHomeDirectory()).plan(for: tool, mode: mode) else { return nil }
            return (plan, CleanupExecutor.live(rules: rules).isRunning(plan))
        }.value
        isPlanning = false
        if let prepared { cleanup = CleanupSession(tool: tool, plan: prepared.plan, isRunning: prepared.isRunning) }
    }

    func executeCleanup(_ session: CleanupSession) async {
        guard case .review = session.phase else { return }
        session.phase = .working
        session.error = nil
        let (plan, selected) = (session.plan, session.selected)
        let result = await Task.detached(priority: .userInitiated) {
            Result { try CleanupExecutor.live(rules: .bundled()).run(plan, selected: selected) }
        }.value
        switch result {
        case .success(let value): session.phase = .finished(value)
        case .failure(let error):
            session.error = error.localizedDescription
            session.phase = .review
        }
    }

    func putBack(_ record: CleanupRecord) async {
        guard restoringRecord == nil else { return }
        restoringRecord = record.id
        let id = record.id
        putBackProblems = await Task.detached(priority: .userInitiated) {
            do { return try CleanupExecutor.live(rules: .bundled()).putBack(id) } catch { return [error.localizedDescription] }
        }.value
        restoringRecord = nil
        loadHistory()
    }
}
