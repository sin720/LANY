// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// 界面上的日期文字，一律按用户所在时区的自然日计算。
public enum DateText {
    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// 按隔了几个自然日算，昨晚用过的不会显示成“今天”。
    public static func relative(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ..<1: return L("今天", "Today")
        case 1: return L("昨天", "Yesterday")
        case ..<60: return L("\(days) 天前", "\(days) days ago")
        case ..<730: return L("\(days / 30) 个月前", "\(plural(days / 30, "month")) ago")
        default: return L("\(days / 365) 年前", "\(plural(days / 365, "year")) ago")
        }
    }
}
