// SPDX-License-Identifier: GPL-3.0-only
// 画应用图标：列表里的四行，三行留下，一行正滑出边缘。配色和纹理与界面一致。
// 在项目文件夹里运行，要用到 Assets/Hide.jpg。
// 用法：swift scripts/make-icon.swift <输出.icns>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Assets/AppIcon.icns")

guard let hide = NSImage(contentsOfFile: "Assets/Hide.jpg")?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fatalError("找不到 Assets/Hide.jpg，请在项目文件夹里运行")
}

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
    context.setFillColor(color(0x222221))
    context.fillPath()
    context.restoreGState()
    // 小尺寸下毛皮会糊成脏点，只留纯色。
    if pixels >= 128 {
        context.saveGState()
        context.addPath(plate)
        context.clip()
        context.interpolationQuality = .high
        // 取纹理左上一块，斑块从格子后面露出来。
        if let patch = hide.cropping(to: CGRect(x: 0, y: 60, width: 1100, height: 1100)) {
            context.draw(patch, in: CGRect(x: 100, y: 100, width: 824, height: 824))
        }
        context.restoreGState()
    }

    context.saveGState()
    context.addPath(plate)
    context.clip()
    let height: CGFloat = 112, gap: CGFloat = 36
    let bottom = 512 - (height * 4 + gap * 3) / 2
    for row in 0..<4 {
        // 从下往上数第二行要离开，用荧光绿标出来，一直伸到底板外面。
        let leaving = row == 1
        context.setFillColor(color(leaving ? 0xB2FF59 : 0xFEFEFA))
        context.fill(CGRect(x: leaving ? 452 : 232, y: bottom + CGFloat(row) * (height + gap), width: leaving ? 560 : 440, height: height))
    }
    context.restoreGState()

    // 一圈细亮边，放在深色背景上也看得出轮廓。
    let line: CGFloat = pixels <= 64 ? 18 : 6
    context.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824).insetBy(dx: line / 2, dy: line / 2),
                           cornerWidth: 185 - line / 2, cornerHeight: 185 - line / 2, transform: nil))
    context.setStrokeColor(color(0xFEFEFA, 0.22))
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
