// SPDX-License-Identifier: GPL-3.0-only
// 画应用图标：四个格子，三个留下，一个离开。
// 用法：swift scripts/make-icon.swift <输出.icns>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Assets/AppIcon.icns")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func draw(_ pixels: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)

    // 底板按 macOS 图标网格：1024 画布里的 824 圆角方形。
    let plate = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, 0.28))
    context.addPath(plate)
    context.setFillColor(color(0x0E5A55))
    context.fillPath()
    context.restoreGState()
    context.saveGState()
    context.addPath(plate)
    context.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [color(0x1C8C80), color(0x0B4A4A)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    context.restoreGState()

    let side: CGFloat = 236, gap: CGFloat = 44, radius: CGFloat = 58
    let low = 512 - gap / 2 - side, high = 512 + gap / 2
    context.setFillColor(color(0xF4F1E8))
    for (x, y) in [(low, high), (high, high), (low, low)] {
        context.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: side, height: side), cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
    }
    // 离开的那一格只剩轮廓，并稍微挪出队列。小尺寸下线条加粗，才看得清。
    let line: CGFloat = pixels <= 64 ? 44 : 30
    let leaving = CGRect(x: high + 26, y: low - 26, width: side, height: side).insetBy(dx: line / 2, dy: line / 2)
    context.addPath(CGPath(roundedRect: leaving, cornerWidth: radius - line / 2, cornerHeight: radius - line / 2, transform: nil))
    context.setStrokeColor(color(0xF2B84B))
    context.setLineWidth(line)
    context.strokePath()

    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("KeepSome-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: iconset) }
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
let tool = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", iconset.path, "-o", output.path])
tool.waitUntilExit()
guard tool.terminationStatus == 0 else { fatalError("iconutil 失败") }
print("已生成：\(output.path)")
