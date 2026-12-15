// SPDX-License-Identifier: GPL-3.0-only
// 界面统一用 OPPO Sans，中文和西文都是它。
// 它的授权不允许另外提供下载渠道，所以不随应用附带，只用这台 Mac 上装好的；没有装就用系统字体。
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
    /// 数字“1”和其他数字一样宽。
    let hasEqualDigits: Bool
    /// 西文字身比一般字体宽出来的部分，大字要多收这么多。1.0 版明显偏宽，3.0 起正常。
    let latinSlack: CGFloat

    static let current = installed() ?? Typeface(version: nil, bold: "HelveticaNeue-Bold", regular: "HelveticaNeue")

    private init(version: String?, bold: String, regular: String) {
        self.version = version
        self.bold = bold
        self.regular = regular
        let font = NSFont(name: bold, size: 1000)
        descent = abs(font?.descender ?? -213) / 1000
        func width(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: font.map { [.font: $0] }).width }
        hasEqualDigits = abs(width("1") - width("0")) < 1
        latinSlack = max(0, width("n") / 1000 - 0.58) * 0.22
    }

    /// 装了几个版本时用最新的。各版本的字体名不一样，所以按家族名找，再按粗细挑。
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
                let text = CTFontCopyName(font, kCTFontVersionNameKey) as String? ?? ""
                let number = String(text.drop { !$0.isNumber }.prefix { $0.isNumber || $0 == "." })
                return (Double(number) ?? 0, Typeface(version: number, bold: bold, regular: regular))
            }
        return found.max { $0.version < $1.version }?.face
    }
}

extension Font {
    static func display(_ size: CGFloat) -> Font { .custom(Typeface.current.bold, fixedSize: size) }
    static func text(_ size: CGFloat) -> Font { .custom(Typeface.current.regular, fixedSize: size) }
}
