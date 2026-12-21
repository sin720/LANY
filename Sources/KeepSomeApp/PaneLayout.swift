// SPDX-License-Identifier: GPL-3.0-only
// 主窗口各栏的尺寸：可以拖动，记住上次的位置；窗口变小时自动让位，变大后恢复。
import AppKit
import KeepSomeCore
import SwiftUI

enum Pane: String {
    // 页头改成顶对齐的大字后，高度的含义变了，所以换了一个名字重新记。
    case masthead = "headerHeight"
    case sidebar = "sidebarWidth"
    case inspector = "inspectorWidth"

    var standard: Double {
        switch self {
        case .masthead: return 120
        case .sidebar: return 264
        case .inspector: return 316
        }
    }
    var range: ClosedRange<Double> {
        switch self {
        case .masthead: return 88...260
        case .sidebar: return (Language.current == .english ? 240 : 216)...420  // 下限刚好放得下最长的一项
        case .inspector: return 280...520
        }
    }
}

/// 按窗口大小算出各栏实际能用的尺寸。用户拖出来的数值另外保存，不会被小窗口改掉。
struct PaneLayout {
    /// 中间列表至少留这么宽。
    private static let listMinimum = 400.0
    /// 窗口最上面放搜索和红绿灯的一条。
    static let bar = 34.0
    /// 没展开的页露出来的高度。
    static let strip = 46.0

    let window: CGSize
    let hasSidebar: Bool
    let hasInspector: Bool

    private func clamp(_ value: Double, _ pane: Pane, limit: Double) -> Double {
        min(max(value, pane.range.lowerBound), max(min(pane.range.upperBound, limit), pane.range.lowerBound))
    }

    /// 几页叠在一起能用的高度，和其中展开的那一页的高度。
    var stack: Double { max(window.height - Self.bar, 0) }
    var openSheet: Double { max(stack - Self.strip * Double(Sheet.allCases.count - 1), 0) }
    func masthead(_ value: Double) -> Double { clamp(value, .masthead, limit: openSheet * 0.45) }
    /// 一页的上边离这一叠的上边有多远：展开的那一页和它前面的依次往下错开一条，后面的贴着底边。
    func offset(of sheet: Sheet, open: Sheet) -> Double {
        sheet.rawValue <= open.rawValue
            ? Self.strip * Double(sheet.rawValue)
            : stack - Self.strip * Double(Sheet.allCases.count - sheet.rawValue)
    }
    func inspector(_ value: Double) -> Double {
        clamp(value, .inspector, limit: window.width - Self.listMinimum - (hasSidebar ? Pane.sidebar.range.lowerBound : 0))
    }
    func sidebar(_ value: Double, inspector: Double) -> Double {
        clamp(value, .sidebar, limit: window.width - Self.listMinimum - (hasInspector ? self.inspector(inspector) : 0))
    }
}

/// 两栏之间的分隔线。线本身很细，左右各多留几点方便抓住。
struct PaneDivider: View {
    enum Edge { case top, leading, trailing }

    let title: String
    /// 可调的那一栏在分隔线的哪一边。
    let edge: Edge
    let size: Double
    /// 被别的页压住时只画线，不能拖：把手是系统视图，压在下面也会改掉鼠标指针。
    var active = true
    let resize: (Double) -> Void

    var body: some View {
        let vertical = edge != .top
        Group {
            // 页头自己有底色，下面不用再画线。
            if vertical { Rule(vertical: true) } else { Color.clear.frame(height: 0) }
        }
        .overlay {
            if active {
                DividerHandle(title: title, edge: edge, size: size, resize: resize)
                    .frame(width: vertical ? 9 : nil, height: vertical ? nil : 9)
            }
        }
        .zIndex(1)
    }
}

private struct DividerHandle: NSViewRepresentable {
    let title: String
    let edge: PaneDivider.Edge
    let size: Double
    let resize: (Double) -> Void

    func makeNSView(context: Context) -> Handle {
        let view = Handle()
        view.toolTip = L("拖动调整", "Drag to resize")
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.splitter)
        view.setAccessibilityLabel(title)
        return view
    }

    func updateNSView(_ view: Handle, context: Context) {
        view.edge = edge
        view.size = size
        view.resize = resize
        view.setAccessibilityValue(Int(size.rounded()))
    }

    final class Handle: NSView {
        var edge = PaneDivider.Edge.leading
        var size = 0.0
        var resize: (Double) -> Void = { _ in }
        private var start: (point: NSPoint, size: Double)?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: edge == .top ? .resizeUpDown : .resizeLeftRight) }

        override func mouseDown(with event: NSEvent) { start = (event.locationInWindow, size) }
        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            let now = event.locationInWindow
            switch edge {
            case .top: resize(start.size + start.point.y - now.y)  // 窗口坐标向上为正
            case .leading: resize(start.size + now.x - start.point.x)
            case .trailing: resize(start.size + start.point.x - now.x)
            }
        }
        override func mouseUp(with event: NSEvent) { start = nil }

        override func accessibilityPerformIncrement() -> Bool { resize(size + 20); return true }
        override func accessibilityPerformDecrement() -> Bool { resize(size - 20); return true }
    }
}
