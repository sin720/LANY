// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import KeepSomeCore

final class LanguageTests: XCTestCase {
    override func setUp() { Language.current = .english }
    override func tearDown() { Language.current = .chinese }

    private func hasChinese(_ text: String) -> Bool { text.range(of: #"\p{Han}|[，。、；：（）]"#, options: .regularExpression) != nil }

    func testSwitching() {
        XCTAssertEqual(L("设置", "Settings"), "Settings")
        XCTAssertEqual(["a", "b"].listed(), "a, b")
        Language.current = .chinese
        XCTAssertEqual(L("设置", "Settings"), "设置")
        XCTAssertEqual(["a", "b"].listed(), "a、b")
    }

    func testSystemLanguage() {
        for code in ["zh-Hans-CN", "zh-Hans-US", "zh-Hant-TW", "zh-Hant-HK", "zh-TW", "zh_CN", "zh", "yue-Hant-HK"] {
            XCTAssertEqual(Language.preferred(from: [code, "en-US"]), .chinese, code)
        }
        for code in ["en-US", "en-GB", "ja-JP", "ko-KR", "fr-FR", "de", "es-419"] {
            XCTAssertEqual(Language.preferred(from: [code, "zh-Hans-CN"]), .english, code)
        }
        XCTAssertEqual(Language.preferred(from: []), .english)
    }

    func testCountsAndDates() {
        XCTAssertEqual(plural(1, "item"), "1 item")
        XCTAssertEqual(plural(3, "item"), "3 items")
        let now = Date()
        XCTAssertEqual(DateText.relative(now, now: now), "Today")
        XCTAssertEqual(DateText.relative(now.addingTimeInterval(-400 * 86_400), now: now), "13 months ago")
        XCTAssertEqual(Scanner.schedule(["StartInterval": 3600]), "runs every hour")
        XCTAssertEqual(Scanner.schedule(["StartInterval": 7200]), "runs every 2 hours")
    }

    /// 规则库里的名称和说明在英文界面不能露出中文。
    func testBundledRulesAreEnglish() throws {
        let library = try RuleLibrary.bundled()
        XCTAssertEqual(library.validate(), [])
        for tool in library.tools {
            XCTAssertFalse(hasChinese(tool.name), tool.name)
            XCTAssertFalse(hasChinese(tool.retirement?.note ?? ""), tool.id)
        }
        Language.current = .chinese
        XCTAssertEqual(try RuleLibrary.bundled().names["doubao"], "豆包")
    }

    /// 源代码里每处中文文本都要带英文，英文里也不能混进中文。
    func testEveryTextHasEnglish() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 20)
        for file in files {
            for (index, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                let place = "\(file.lastPathComponent):\(index + 1)"
                let code = line.components(separatedBy: "//")[0]
                if !code.contains("L(\"") {
                    // 命令行的用法说明是多行文本，排字规则要处理标点本身。
                    if ["main.swift", "Typesetting.swift", "Language.swift"].contains(file.lastPathComponent) { continue }
                    if code.contains("components(separatedBy: [\"，\"") { continue }
                    XCTAssertFalse(hasChinese(code), "\(place) 没有英文")
                } else if let english = code.range(of: "\", \"", options: .backwards), !code.contains("语言 / Language") {
                    XCTAssertFalse(hasChinese(String(code[english.upperBound...])), "\(place) 的英文里有中文")
                }
            }
        }
    }
}
