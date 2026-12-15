// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import KeepSomeCore

final class DateTextTests: XCTestCase {
    private var shanghai: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }
    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    /// 上海凌晨两点，世界标准时间还是前一天。
    func testDayUsesLocalTimeZone() {
        XCTAssertEqual(DateText.day(date("2026-12-16T02:00:00+08:00"), calendar: shanghai), "2026-12-16")
        XCTAssertEqual(DateText.day(date("2026-01-01T00:30:00+08:00"), calendar: shanghai), "2026-01-01")
    }

    func testRelativeCountsCalendarDays() {
        let now = date("2026-12-16T02:00:00+08:00")
        func relative(_ text: String) -> String { DateText.relative(date(text), now: now, calendar: shanghai) }
        XCTAssertEqual(relative("2026-12-16T00:10:00+08:00"), "今天")
        XCTAssertEqual(relative("2026-12-15T23:50:00+08:00"), "昨天")
        XCTAssertEqual(relative("2026-12-14T23:50:00+08:00"), "2 天前")
        XCTAssertEqual(relative("2026-12-17T09:00:00+08:00"), "今天")
        XCTAssertEqual(relative("2026-10-01T09:00:00+08:00"), "2 个月前")
        XCTAssertEqual(relative("2024-05-16T09:00:00+08:00"), "2 年前")
    }
}
