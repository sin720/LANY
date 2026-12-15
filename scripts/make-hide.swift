// SPDX-License-Identifier: GPL-3.0-only
// 画页头用的毛皮纹理：先算出斑块的分布，再一根一根画毛。
// 只用炭黑和中灰，白色大字压在哪里都看得清；右上角始终留成炭黑，给小字用。
// 用法：swiftc -O scripts/make-hide.swift -o /tmp/make-hide && /tmp/make-hide Assets
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Assets")
let width = 1600, height = 1000, scale = 2

struct Random {
    var state: UInt64
    mutating func next() -> Double {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Double(state >> 11) / Double(1 << 53)
    }
}

func hash(_ x: Int, _ y: Int) -> Double {
    var h = UInt64(bitPattern: Int64(x &* 374_761_393 &+ y &* 668_265_263))
    h = (h ^ (h >> 13)) &* 1_274_126_177
    return Double((h ^ (h >> 16)) & 0xFFFF) / 65535 * 2 - 1
}
func noise(_ x: Double, _ y: Double) -> Double {
    let (ix, iy) = (Int(floor(x)), Int(floor(y)))
    let (fx, fy) = (x - floor(x), y - floor(y))
    let (u, v) = (fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy))
    let top = hash(ix, iy) * (1 - u) + hash(ix + 1, iy) * u
    let bottom = hash(ix, iy + 1) * (1 - u) + hash(ix + 1, iy + 1) * u
    return top * (1 - v) + bottom * v
}
func layered(_ x: Double, _ y: Double) -> Double {
    noise(x, y) * 0.55 + noise(x * 2.1 + 7, y * 2.1) * 0.28 + noise(x * 4.3, y * 4.3 + 3) * 0.17
}

typealias Patch = (x: Double, y: Double, rx: Double, ry: Double)
let patches: [Patch] = [
    (90, 40, 190, 150), (470, 175, 150, 105), (735, -10, 135, 92), (960, 190, 120, 74), (610, 60, 34, 26),
    (250, 520, 270, 170), (860, 600, 290, 190), (1370, 470, 150, 120), (1500, 930, 250, 150),
    (560, 960, 210, 110), (40, 920, 130, 130), (1130, 900, 70, 50), (590, 400, 60, 44),
]

/// 大于 0 的地方是斑块。
func field(_ x: Double, _ y: Double) -> Double {
    let bend = layered(x / 150 + 3, y / 125 + 9)
    let fray = noise(x / 11, y / 11) * 0.035
    return patches.map { p in 1 - hypot((x - p.x) / p.rx, (y - p.y) / p.ry) }.max()! + bend * 1.25 + fray
}
func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = min(max((x - a) / (b - a), 0), 1)
    return t * t * (3 - 2 * t)
}
typealias RGB = (Double, Double, Double)
func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB { (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t) }

let coal: RGB = (0.135, 0.135, 0.133), ash: RGB = (0.400, 0.398, 0.388), edge: RGB = (0.270, 0.268, 0.262)

func color(_ x: Double, _ y: Double) -> RGB {
    let f = field(x, y)
    // 右上角留白。
    let clear = smooth(1090, 1180, x) * (1 - smooth(210, 300, y))
    let value = f - clear * 2
    let patch = mix(edge, ash, smooth(0.02, 0.34, value + noise(x / 70, y / 70) * 0.16))
    return mix(coal, patch, smooth(-0.015, 0.03, value))
}

func draw() -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: width * scale, height: height * scale, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.translateBy(x: 0, y: CGFloat(height * scale))
    context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
    func set(_ c: RGB, _ light: Double, _ alpha: Double) -> CGColor {
        CGColor(srgbRed: min(max(c.0 * light, 0), 1), green: min(max(c.1 * light, 0), 1), blue: min(max(c.2 * light, 0), 1), alpha: alpha)
    }
    for y in stride(from: 0, to: height, by: 4) {
        for x in stride(from: 0, to: width, by: 4) {
            context.setFillColor(set(color(Double(x) + 2, Double(y) + 2), 0.9, 1))
            context.fill(CGRect(x: x, y: y, width: 4, height: 4))
        }
    }
    var random = Random(state: 0x9E37_79B9_7F4A_7C15)
    context.setLineCap(.round)
    for _ in 0..<420_000 {
        let x = random.next() * Double(width + 60) - 30, y = random.next() * Double(height + 60) - 30
        let coat = color(x, y)
        let angle = 0.62 + layered(x / 260 + 40, y / 260) * 0.9 + (random.next() - 0.5) * 0.34
        let length = 9 + random.next() * 17
        let bend = (random.next() - 0.5) * 5
        let end = CGPoint(x: x + cos(angle) * length, y: y + sin(angle) * length)
        let middle = CGPoint(x: x + cos(angle) * length / 2 - sin(angle) * bend, y: y + sin(angle) * length / 2 + cos(angle) * bend)
        let light = 0.62 + random.next() * 0.72
        context.setStrokeColor(set(coat, light, 0.55))
        context.setLineWidth(0.45 + random.next() * 0.6)
        context.move(to: CGPoint(x: x, y: y))
        context.addQuadCurve(to: end, control: middle)
        context.strokePath()
    }
    return context.makeImage()!
}

let data = NSBitmapImageRep(cgImage: draw()).representation(using: .jpeg, properties: [.compressionFactor: 0.6])!
let url = folder.appendingPathComponent("Hide.jpg")
try data.write(to: url)
print("已生成：\(url.path)（\(data.count / 1024) KB）")
