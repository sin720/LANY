// SPDX-License-Identifier: GPL-3.0-only
// 主窗口各栏的尺寸：可以拖动，记住上次的位置；窗口变小时自动让位，变大后恢复。
import AppKit
import SwiftUI

enum Pane: String {
    case masthead = "mastheadHeight"
    case sidebar = "sidebarWidth"
    case inspector = "inspectorWidth"

    var standard: Double {
        switch self {
        case .masthead: return 164
        case .sidebar: return 264
        case .inspector: return 316
        }
    }
    var range: ClosedRange<Double> {
        switch self {
        case .masthead: return 96...320
        case .sidebar: return 216...420  // 下限刚好放得下“使用情况未知”
        case .inspector: return 280...520
        }
    }
}

/// 按窗口大小算出各栏实际能用的尺寸。用户拖出来的数值另外保存，不会被小窗口改掉。
struct PaneLayout {
    /// 中间列表至少留这么宽。
    private static let listMinimum = 400.0

    let window: CGSize
    let hasSidebar: Bool
    let hasInspector: Bool

    private func clamp(_ value: Double, _ pane: Pane, limit: Double) -> Double {
        min(max(value, pane.range.lowerBound), max(min(pane.range.upperBound, limit), pane.range.lowerBound))
    }

    func masthead(_ value: Double) -> Double { clamp(value, .masthead, limit: window.height * 0.45) }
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
    let resize: (Double) -> Void
    let reset: () -> Void

    var body: some View {
        let vertical = edge != .top
        Group {
            // 页头自己有底色，下面不用再画线。
            if vertical { Rule(vertical: true) } else { Color.clear.frame(height: 0) }
        }
        .overlay {
            DividerHandle(title: title, edge: edge, size: size, resize: resize, reset: reset)
                .frame(width: vertical ? 9 : nil, height: vertical ? nil : 9)
        }
        .zIndex(1)
    }
}

private struct DividerHandle: NSViewRepresentable {
    let title: String
    let edge: PaneDivider.Edge
    let size: Double
    let resize: (Double) -> Void
    let reset: () -> Void

    func makeNSView(context: Context) -> Handle {
        let view = Handle()
        view.toolTip = "拖动调整，双击恢复默认"
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.splitter)
        view.setAccessibilityLabel(title)
        return view
    }

    func updateNSView(_ view: Handle, context: Context) {
        view.edge = edge
        view.size = size
        view.resize = resize
        view.reset = reset
        view.setAccessibilityValue(Int(size.rounded()))
    }

    final class Handle: NSView {
        var edge = PaneDivider.Edge.leading
        var size = 0.0
        var resize: (Double) -> Void = { _ in }
        var reset: () -> Void = {}
        private var start: (point: NSPoint, size: Double)?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: edge == .top ? .resizeUpDown : .resizeLeftRight) }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                start = nil
                reset()
            } else {
                start = (event.locationInWindow, size)
            }
        }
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
