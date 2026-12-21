// SPDX-License-Identifier: GPL-3.0-only
// 大字的字距。同一个比例不能用在所有字上：字越大越要收紧，小字收紧就会粘连；
// 中文字身自带空隙，收紧量和西文不同；括号、数字 1 和全角标点还要单独处理。
import AppKit
import SwiftUI

enum Typesetting {
    private enum Script { case han, latin }

    /// 西文：21 号约 -1.7%，40 号约 -3.5%，60 号以上 -5%。
    private static func latin(_ size: CGFloat) -> CGFloat {
        -0.05 * pow(min(max((size - 10) / 50, 0), 1), 0.7) - Typeface.current.latinSlack
    }
    /// 中文：18 号几乎不动，40 号约 -2.6%，92 号以上 -6.5%。
    private static func han(_ size: CGFloat) -> CGFloat { -0.065 * pow(min(max((size - 16) / 76, 0), 1), 0.8) }

    private static func script(_ character: Character) -> Script {
        guard let value = character.unicodeScalars.first?.value else { return .latin }
        return (0x2E80...0x9FFF).contains(value) || (0xF900...0xFAFF).contains(value) || (0xFF00...0xFFEF).contains(value) ? .han : .latin
    }

    /// 两个字之间要加的间距，以字号为单位。
    private static func gap(_ left: Character, _ right: Character, size: CGFloat) -> CGFloat {
        let (a, b) = (script(left), script(right))
        var value = a == b ? (a == .han ? han(size) : latin(size)) : (han(size) + latin(size)) / 2
        // 空格两边各收一次会把单词挤到一起，只收一点。
        if left == " " || right == " " { value *= 0.25 }
        // 全角标点有半个字是空的。
        if "，。、；：".contains(left) { value -= 0.34 }
        // 括号不跟着收紧，否则会贴住数字。
        if left == "(" || right == ")" { value = 0.015 }
        // 数字等宽的字体，1 两边空得太多。
        guard Typeface.current.hasEqualDigits else { return value }
        if left == "1", right.isNumber || right == ")" || right == "." { value -= 0.045 }
        if right == "1", left.isNumber || left == "(" || left == "." { value -= 0.045 }
        return value
    }

    /// 每个字和它后面要加的间距。
    private static func pieces(_ text: String, size: CGFloat) -> [(character: Character, kern: CGFloat?)] {
        // 大字里的全角括号太空，统一换成半角。换行时也从空格处断开。
        let characters = Array(text.replacingOccurrences(of: "（", with: " (").replacingOccurrences(of: "）", with: ")"))
        return characters.enumerated().map { index, character in
            // 最后一个字后面不加，右对齐时才能贴齐边线。
            (character, index + 1 < characters.count ? gap(character, characters[index + 1], size: size) * size : nil)
        }
    }

    static func attributed(_ text: String, size: CGFloat) -> AttributedString {
        var result = AttributedString()
        for (character, kern) in pieces(text, size: size) {
            var piece = AttributedString(String(character))
            piece.kern = kern
            result += piece
        }
        result.font = .display(size)
        return result
    }

    /// 一行大字排出来有多宽。页头的标题放不下时，靠它提前算出该缩到多大。
    static func width(_ text: String, size: CGFloat) -> CGFloat {
        let font = NSFont(name: Typeface.current.bold, size: size) ?? .boldSystemFont(ofSize: size)
        let line = NSMutableAttributedString()
        for (character, kern) in pieces(text, size: size) {
            var attributes: [NSAttributedString.Key: Any] = [.font: font]
            if let kern { attributes[.kern] = kern }
            line.append(NSAttributedString(string: String(character), attributes: attributes))
        }
        return ceil(line.size().width)
    }
}

extension Text {
    /// 标题字：粗、大，字距按上面的规则排。
    init(display text: String, _ size: CGFloat) {
        self.init(Typesetting.attributed(text, size: size))
    }

    /// 大号的容量数字：单位缩小，先读到数。
    init(figure text: String, _ size: CGFloat) {
        let parts = text.split(whereSeparator: \.isWhitespace)
        guard parts.count == 2 else { self.init(display: text, size); return }
        var number = Typesetting.attributed(String(parts[0]), size: size)
        // 不换行空格，数字和单位不会分到两行。
        var space = AttributedString("\u{00A0}")
        space.font = .display(size * 0.4)
        var unit = Typesetting.attributed(String(parts[1]), size: size * 0.58)
        unit.font = .display(size * 0.58)
        number += space
        number += unit
        self.init(number)
    }
}
