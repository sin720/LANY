// SPDX-License-Identifier: GPL-3.0-only
// 界面的视觉规范：炭黑、暖白、一种荧光绿；收紧的粗黑大字；通栏细线；没有圆角和阴影。
import AppKit
import KeepSomeCore
import SwiftUI

// MARK: 颜色

extension Color {
    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        func make(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? make(dark) : make(light) })
    }

    static let ground = adaptive(0xFEFEFA, 0x1C1C1B)
    static let ink = adaptive(0x262626, 0xF6F6F1)
    static let quiet = adaptive(0x686864, 0xA6A6A0)
    /// 列表里的细线，比通栏线轻。
    static let hairline = adaptive(0xCBCBC5, 0x454543)
    static let hover = adaptive(0xEFEFEA, 0x2A2A29)
    /// 荧光绿只当记号笔用：标出当前位置和需要留意的内容。上面的字固定用炭黑。
    static let marker = adaptive(0xB2FF59, 0xB2FF59)
    static let onMarker = adaptive(0x1C1C1B, 0x1C1C1B)
    /// 页头不分深浅，一直是炭黑底白字。
    static let coal = adaptive(0x222221, 0x222221)
    static let chalk = adaptive(0xFEFEFA, 0xFEFEFA)
}

/// 选中的行反白显示，里面的文字跟着换色。
private struct InvertedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var inverted: Bool {
        get { self[InvertedKey.self] }
        set { self[InvertedKey.self] = newValue }
    }
}

private struct Quiet: ViewModifier {
    @Environment(\.inverted) private var inverted
    func body(content: Content) -> some View { content.foregroundStyle(inverted ? Color.ground.opacity(0.75) : .quiet) }
}

// MARK: 文字

extension View {
    /// 小号粗字。粗体小字容易糊，字距略微放开。大标题用 Text(display:_:)。
    func label(_ size: CGFloat = 12) -> some View {
        font(.display(size)).tracking(size * 0.02)
    }
    func copy(_ size: CGFloat = 13) -> some View {
        font(.text(size)).tracking(size * 0.01)
    }
    func quiet() -> some View { modifier(Quiet()) }
}

// MARK: 线条

struct Rule: View {
    var vertical = false
    var light = false
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let width = 1 / max(displayScale, 1)
        Rectangle().fill(light ? Color.hairline : .ink)
            .frame(width: vertical ? width : nil, height: vertical ? nil : width)
            .accessibilityHidden(true)
    }
}

// MARK: 毛皮纹理

struct Hide: View {
    private static let image = Bundle.main.url(forResource: "Hide", withExtension: "jpg").flatMap(NSImage.init(contentsOf:))
    private static let natural = CGSize(width: 1600, height: 1000)

    var body: some View {
        GeometryReader { space in
            Color.coal
            if let image = Self.image {
                // 靠右上对齐：图的右上角是留白，小字都放在那里。
                let scale = max(space.size.width / Self.natural.width, space.size.height / Self.natural.height, 1)
                Image(nsImage: image).resizable()
                    .frame(width: Self.natural.width * scale, height: Self.natural.height * scale)
                    .frame(width: space.size.width, height: space.size.height, alignment: .topTrailing)
                    .clipped()
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: 记号

struct Tag: View {
    let text: String
    var size: CGFloat = 11
    init(_ text: String, size: CGFloat = 11) { self.text = text; self.size = size }

    var body: some View {
        Text(text).label(size).lineLimit(1).fixedSize()
            .foregroundStyle(Color.onMarker)
            // 字距会在最后一个字后面多出一点，右边少留一点才居中。
            .padding(.leading, size * 0.47).padding(.trailing, size * 0.45).padding(.vertical, size * 0.2)
            .background(Color.marker)
    }
}

/// 数量：绿色圆点里写数字，放在名称前面。名称的字号决定圆点大小。
struct CountBadge: View {
    let count: Int
    var beside: CGFloat
    /// 放在荧光绿的底上时反过来，用炭黑的圆。
    var onMarker = false

    var body: some View {
        let height = (beside * 1.24).rounded()
        Text("\(count)")
            .font(.display((beside * 0.6).rounded())).monospacedDigit()
            .lineLimit(1).fixedSize()
            .foregroundStyle(count == 0 ? (onMarker ? Color.onMarker : .quiet) : onMarker ? .marker : .onMarker)
            .padding(.horizontal, height * 0.12)
            .frame(minWidth: height).frame(height: height)
            .background {
                // 三位数放不进圆，自然变成胶囊形。没有内容时只留空圈，不抢眼。
                if count == 0 {
                    Capsule().strokeBorder(onMarker ? Color.onMarker : .hairline, lineWidth: 1.5)
                } else {
                    Capsule().fill(onMarker ? Color.onMarker : .marker)
                }
            }
            // 圆心对准旁边文字的中线。
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + beside * 0.36 }
            .alignmentGuide(.lastTextBaseline) { $0[VerticalAlignment.center] + beside * 0.36 }
    }
}

// MARK: 按钮与开关

struct BlockButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, prominent: prominent) }

    private struct Face: View {
        let configuration: Configuration
        let prominent: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            let lit = isEnabled && hovering
            let filled = prominent != configuration.isPressed
            configuration.label
                .label(12).lineLimit(1).fixedSize()
                .foregroundStyle(lit && !configuration.isPressed ? Color.onMarker : filled ? Color.ground : .ink)
                .padding(.horizontal, 11).frame(height: 26)
                .background(lit && !configuration.isPressed ? Color.marker : filled ? Color.ink : .clear)
                .overlay(Rectangle().strokeBorder(lit && !configuration.isPressed ? Color.marker : .ink, lineWidth: 1))
                .opacity(isEnabled ? 1 : 0.4)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// 只有文字的按钮，悬停时用记号笔标出来。
struct WordButtonStyle: ButtonStyle {
    var underlined = false
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, underlined: underlined) }

    private struct Face: View {
        let configuration: Configuration
        let underlined: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.inverted) private var inverted
        @State private var hovering = false

        var body: some View {
            let lit = isEnabled && (hovering || configuration.isPressed)
            configuration.label
                .label(12).underline(underlined).lineLimit(1).fixedSize()
                .foregroundStyle(lit ? Color.onMarker : inverted ? .ground : .ink)
                .padding(.horizontal, 5).padding(.vertical, 3)
                .background(lit ? Color.marker : .clear)
                .padding(.horizontal, -5)
                .opacity(isEnabled ? 1 : 0.4)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

extension ButtonStyle where Self == BlockButtonStyle {
    static var block: BlockButtonStyle { BlockButtonStyle() }
    static var blockProminent: BlockButtonStyle { BlockButtonStyle(prominent: true) }
}
extension ButtonStyle where Self == WordButtonStyle {
    static var word: WordButtonStyle { WordButtonStyle() }
    static var wordLink: WordButtonStyle { WordButtonStyle(underlined: true) }
}

/// 方形勾选框。
struct SquareCheckStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            ZStack {
                Rectangle().fill(configuration.isOn ? Color.marker : .clear)
                Rectangle().strokeBorder(Color.ink, lineWidth: 1)
                if configuration.isOn {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .black)).foregroundStyle(Color.onMarker)
                }
            }
            .frame(width: 17, height: 17).padding(4).contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(-4)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// “开 / 关”两格，直接读字，不靠颜色猜。
struct OnOffStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 0) {
                cell(L("开", "On"), active: configuration.isOn, fill: .marker, text: .onMarker)
                cell(L("关", "Off"), active: !configuration.isOn, fill: .ink, text: .ground)
            }
            .overlay(Rectangle().strokeBorder(Color.ink, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }

    private func cell(_ title: String, active: Bool, fill: Color, text: Color) -> some View {
        Text(title).label(12).foregroundStyle(active ? text : .quiet).frame(width: 32, height: 24).background(active ? fill : .clear)
    }
}

// MARK: 版式

/// 一组内容：大标题加右侧小注，下面一条通栏线。
struct Block<Content: View>: View {
    let title: String
    var count: Int?
    var figure: String?
    var note: String?
    var inset: CGFloat = 20
    var size: CGFloat = 22
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .lastTextBaseline, spacing: 16) {
                HStack(alignment: .lastTextBaseline, spacing: size * 0.4) {
                    if let count { CountBadge(count: count, beside: size).accessibilityHidden(true) }
                    Text(display: title, size).accessibilityAddTraits(.isHeader)
                        .accessibilityLabel(count.map { L("\(title)，\($0)", "\(title), \($0)") } ?? title)
                }
                Spacer(minLength: 0)
                if let figure { Text(figure: figure, size).fixedSize() }
            }
            .padding(.horizontal, inset).padding(.bottom, 7)
            Rule()
            content
            if let note {
                Text(note).copy(12).quiet().fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, inset).padding(.top, 9)
            }
        }
        .padding(.top, 24)
    }
}

extension View {
    /// 列表里的一行，下面带细线。
    func ruled(inset: CGFloat = 20, vertical: CGFloat = 11) -> some View {
        VStack(spacing: 0) {
            self.padding(.horizontal, inset).padding(.vertical, vertical).frame(maxWidth: .infinity, alignment: .leading)
            Rule(light: true)
        }
    }
}

struct EmptyNote: View {
    let title: String
    var note: String?
    var size: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(display: title, size)
            if let note { Text(note).copy().quiet().lineSpacing(3) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    static func search(_ text: String) -> EmptyNote { EmptyNote(title: L("没有找到“\(text)”", "No Results for “\(text)”"), note: L("换个名称或用途再试试", "Try another name or use")) }
}

/// 需要先看到的提示，前面用记号标出来。
struct NoticeRow<Action: View>: View {
    let tag: String
    let text: String
    @ViewBuilder let action: Action

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Tag(tag)
            Text(text).copy().fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            action
        }
    }
}
extension NoticeRow where Action == EmptyView {
    init(tag: String, text: String) { self.init(tag: tag, text: text) { EmptyView() } }
}

// MARK: 外观设置

enum Appearance: String, CaseIterable {
    case system, light, dark

    var title: String {
        switch self {
        case .system: return L("跟随系统", "System")
        case .light: return L("浅色", "Light")
        case .dark: return L("深色", "Dark")
        }
    }
    /// 直接设在应用上，确认框和菜单也一起变。
    @MainActor func apply() {
        NSApplication.shared.appearance = self == .system ? nil : NSAppearance(named: self == .light ? .aqua : .darkAqua)
    }
}
