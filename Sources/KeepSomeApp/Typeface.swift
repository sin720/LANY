// SPDX-License-Identifier: GPL-3.0-only
// 界面统一用 OPPO Sans，中文和西文都是它。
// 字体按它自带的许可协议随应用附带（Assets/Fonts），打开时只在本应用里启用，不装进系统。
// 协议要求在软件里注明用了 OPPO Sans，写在设置的“关于”里，不要去掉。
// 这台 Mac 上另外装了更新的版本就用更新的；直接运行没有打包的程序时找不到字体，用系统字体。
import AppKit
import KeepSomeCore
import SwiftUI

struct Typeface {
    /// 写在设置的“关于”里，方便确认用的是哪个版本。
    private let version: String?
    var title: String { version.map { "OPPO Sans \($0)" } ?? L("系统字体，没有找到 OPPO Sans", "System font (OPPO Sans not found)") }
    let bold: String
    let regular: String
    /// 基线以下的高度，以字号为单位。不同版本差很多，对齐时要用。
    let descent: CGFloat
    /// 大写字母的高度，汉字的顶和底离基线多远，g 的尾巴有多长，都以字号为单位。
    /// 页头的大字靠它们顶对齐。各版本的汉字高低不一样，所以直接量字形。
    private let capHeight: CGFloat
    private let hanTop: CGFloat
    private let hanDrop: CGFloat
    private let tail: CGFloat
    /// 标题的字顶到基线有多高。西文看大写字母，中文看汉字。
    var titleRise: CGFloat { Language.current == .english ? capHeight : hanTop }
    /// 标题的字底算在基线以下多少。西文只给 g、y 的尾巴留一部分，其余伸进下边的留白。
    var titleDrop: CGFloat { Language.current == .english ? max(tail - 0.1, 0) : hanDrop }
    /// 数字“1”和其他数字一样宽。
    let hasEqualDigits: Bool
    /// 西文字身比一般字体宽出来的部分，大字要多收这么多。1.0 版明显偏宽，3.0 起正常。
    let latinSlack: CGFloat

    static let current: Typeface = {
        registerBundled()
        return installed() ?? Typeface(version: nil, bold: "HelveticaNeue-Bold", regular: "HelveticaNeue")
    }()

    private init(version: String?, bold: String, regular: String) {
        self.version = version
        self.bold = bold
        self.regular = regular
        let font = NSFont(name: bold, size: 1000)
        descent = abs(font?.descender ?? -213) / 1000
        capHeight = (font?.capHeight ?? 714) / 1000
        /// 几个字的字形合起来的上下范围。字体里没有这些字时没有结果。
        func ink(_ text: String) -> CGRect? {
            guard let font else { return nil }
            var characters = Array(text.utf16)
            var glyphs = [CGGlyph](repeating: 0, count: characters.count)
            guard CTFontGetGlyphsForCharacters(font as CTFont, &characters, &glyphs, characters.count) else { return nil }
            return CTFontGetBoundingRectsForGlyphs(font as CTFont, .horizontal, &glyphs, nil, glyphs.count)
        }
        // 没有汉字的字体会退回系统字体，按常见的高度估。
        // 取几个高低不同的字：国清具录全自。写成编码，免得被当成没配英文的界面文字。
        let han = ink("\u{56FD}\u{6E05}\u{5177}\u{5F55}\u{5168}\u{81EA}")
        hanTop = han.map { $0.maxY / 1000 } ?? 0.84
        hanDrop = han.map { -$0.minY / 1000 } ?? 0.08
        tail = ink("g").map { -$0.minY / 1000 } ?? 0.21
        func width(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: font.map { [.font: $0] }).width }
        hasEqualDigits = abs(width("1") - width("0")) < 1
        latinSlack = max(0, width("n") / 1000 - 0.58) * 0.22
    }

    /// 启用应用里附带的字体，要赶在第一次找字体之前。
    /// 这台 Mac 上已经装了同名的字体时系统不让重复启用，照旧用装好的那份，所以不看结果。
    private static func registerBundled() {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Fonts", isDirectory: true),
            let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension.lowercased() == "ttf" {
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        }
    }

    /// 附带的和这台 Mac 上装的合起来有几个版本时用最新的。各版本的字体名不一样，所以按家族名找，再按粗细挑。
    private static func installed() -> Typeface? {
        let manager = NSFontManager.shared
        let found = manager.availableFontFamilies
            .filter { $0.replacingOccurrences(of: " ", with: "").lowercased().hasPrefix("opposans") }
            .compactMap { family -> (version: Double, face: Typeface)? in
                // 每一项依次是字体名、样式名、粗细（5 是常规，9 是粗体）和特征。
                let members = (manager.availableMembers(ofFontFamily: family) ?? []).compactMap { member -> (name: String, style: String, weight: Int)? in
                    guard member.count > 2, let name = member[0] as? String, let style = member[1] as? String,
                        let weight = member[2] as? Int else { return nil }
                    return (name, style, weight)
                }
                // 先认样式名：1.0 版的特粗体也标成了常规的粗细。
                func pick(_ style: String, _ weight: Int) -> String? {
                    (members.first { $0.style == style } ?? members.min { abs($0.weight - weight) < abs($1.weight - weight) })?.name
                }
                guard let bold = pick("Bold", 9), let regular = pick("Regular", 5), let font = NSFont(name: bold, size: 12) else { return nil }
                // 4.0 的版本写在家族名里（OPPO Sans 4.0），字体文件里记的是另一套编号（1.700），不能用。
                func digits(_ text: String) -> String { String(text.drop { !$0.isNumber }.prefix { $0.isNumber || $0 == "." }) }
                let named = digits(family)
                let number = named.isEmpty ? digits(CTFontCopyName(font, kCTFontVersionNameKey) as String? ?? "") : named
                return (Double(number) ?? 0, Typeface(version: number, bold: bold, regular: regular))
            }
        return found.max { $0.version < $1.version }?.face
    }
}

extension Font {
    static func display(_ size: CGFloat) -> Font { .custom(Typeface.current.bold, fixedSize: size) }
    static func text(_ size: CGFloat) -> Font { .custom(Typeface.current.regular, fixedSize: size) }
}
