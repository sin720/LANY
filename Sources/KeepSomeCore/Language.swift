// SPDX-License-Identifier: GPL-3.0-only
// 中文和英文写在同一处：L("中文", "English")。加新文本时两种一起写，漏了测试会报错。
import Foundation

public enum Language: String, CaseIterable, Sendable {
    case chinese = "zh"
    case english = "en"

    /// 用各自的文字写，切错了也认得出来。
    public var title: String { self == .chinese ? "中文" : "English" }
    /// 系统提供的菜单项按它选择语言。
    public var systemCode: String { self == .chinese ? "zh-Hans" : "en" }

    /// 没有手动选过语言时用它：系统首选中文（简体、繁体、粤语）就用中文，其他都用英文。
    public static var system: Language {
        // 应用自己的设置里也有 AppleLanguages，是我们写给系统菜单用的，所以只读全局的那一份。
        let languages = CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication,
                                               kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]
        return preferred(from: languages ?? [])
    }

    /// 只看排在第一位的语言，后面的是备选。
    static func preferred(from languages: [String]) -> Language {
        let code = languages.first.flatMap { Locale.Language(identifier: $0).languageCode?.identifier }
        return ["zh", "yue"].contains(code) ? .chinese : .english
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var value = Language.chinese

    /// 扫描和清理在后台线程里生成文字，所以要加锁。
    public static var current: Language {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// 按当前语言取一种。
public func L(_ chinese: @autoclosure () -> String, _ english: @autoclosure () -> String) -> String {
    Language.current == .chinese ? chinese() : english()
}

/// 英文的数量：1 item、3 items。
public func plural(_ count: Int, _ noun: String) -> String { "\(count) \(noun)\(count == 1 ? "" : "s")" }

/// 周期：every hour、every 3 hours。
func every(_ count: Int, _ noun: String) -> String { "every " + (count == 1 ? noun : plural(count, noun)) }

extension Sequence where Element == String {
    /// 并列的几项：中文用顿号，英文用逗号。
    public func listed() -> String { joined(separator: L("、", ", ")) }
}
