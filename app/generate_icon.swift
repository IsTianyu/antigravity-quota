import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// 优先从 app/icon-source.png 裁切生成符合 macOS Big Sur+ 规范的透明外边距圆角 Squircle 图标；缺失时回退矢量绘制
func loadSourceImage() -> CGImage? {
    let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0])
    let candidates = [
        scriptURL.deletingLastPathComponent().appendingPathComponent("icon-source.png").path,
        FileManager.default.currentDirectoryPath + "/app/icon-source.png"
    ]
    for path in candidates {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            continue
        }
        return img
    }
    return nil
}

// 绘制 macOS 标准圆角矩形 Squircle 近似路径（比普通圆角更顺滑贴合系统 Dock 图标）
func makeSquirclePath(rect: CGRect, radius r: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let x = rect.minX, y = rect.minY, w = rect.width, h = rect.height
    let maxR = min(w, h) * 0.5
    let cr = min(r, maxR)
    // 使用连续曲率近似控制点（smooth factor）
    let c = cr * 1.2819
    let k = cr * 0.65
    path.move(to: CGPoint(x: x + c, y: y))
    path.addLine(to: CGPoint(x: x + w - c, y: y))
    path.addCurve(to: CGPoint(x: x + w, y: y + c), control1: CGPoint(x: x + w - k, y: y), control2: CGPoint(x: x + w, y: y + k))
    path.addLine(to: CGPoint(x: x + w, y: y + h - c))
    path.addCurve(to: CGPoint(x: x + w - c, y: y + h), control1: CGPoint(x: x + w, y: y + h - k), control2: CGPoint(x: x + w - k, y: y + h))
    path.addLine(to: CGPoint(x: x + c, y: y + h))
    path.addCurve(to: CGPoint(x: x, y: y + h - c), control1: CGPoint(x: x + k, y: y + h), control2: CGPoint(x: x, y: y + h - k))
    path.addLine(to: CGPoint(x: x, y: y + c))
    path.addCurve(to: CGPoint(x: x + c, y: y), control1: CGPoint(x: x, y: y + k), control2: CGPoint(x: x + k, y: y))
    path.closeSubpath()
    return path
}

func renderIconPNGData(pixelSize: Int, sourceImage: CGImage?) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: pixelSize * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        throw NSError(domain: "IconGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法创建 CGContext"])
    }

    let s = CGFloat(pixelSize)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))

    // 标准 macOS Big Sur+ 安全边距：1024px 画布内约 824px 实体（inset ~ 9.7%）
    let inset = s * 0.097
    let inner = s - inset * 2
    let rect = CGRect(x: inset, y: inset, width: inner, height: inner)
    let bgPath = makeSquirclePath(rect: rect, radius: inner * 0.225)

    // 柔和外阴影
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.014),
        blur: s * 0.036,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.30)
    )
    ctx.addPath(bgPath)
    ctx.setFillColor(CGColor(red: 0.05, green: 0.07, blue: 0.11, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // 裁切并绘制主体原画（或回退矢量）
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    if let img = sourceImage {
        // 轻微缩放 1.03 倍裁掉原图极边缘可能存在的暗角过渡，保持满版玻璃质感
        let zoom: CGFloat = 1.03
        let drawW = inner * zoom
        let drawH = inner * zoom
        let drawRect = CGRect(x: rect.midX - drawW * 0.5, y: rect.midY - drawH * 0.5, width: drawW, height: drawH)
        ctx.draw(img, in: drawRect)
    } else {
        // 回退矢量：深曜石底 + 四色拱形 + 进度光环
        let grad = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                CGColor(red: 0.04, green: 0.06, blue: 0.10, alpha: 1),
                CGColor(red: 0.09, green: 0.12, blue: 0.20, alpha: 1)
            ] as CFArray,
            locations: [0, 1]
        )!
        ctx.drawLinearGradient(grad, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])

        let cx = rect.midX, cy = rect.midY
        let r = inner * 0.34
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.15))
        ctx.setLineWidth(inner * 0.042)
        ctx.addArc(center: CGPoint(x: cx, y: cy), radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()

        ctx.setStrokeColor(CGColor(red: 0.19, green: 0.53, blue: 1.0, alpha: 1))
        ctx.setLineCap(.round)
        ctx.addArc(center: CGPoint(x: cx, y: cy), radius: r, startAngle: .pi * 0.5, endAngle: .pi * 0.9, clockwise: true)
        ctx.strokePath()

        ctx.setStrokeColor(CGColor(red: 0.0, green: 0.73, blue: 0.36, alpha: 1))
        ctx.setLineWidth(inner * 0.09)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: cx - inner * 0.17, y: cy - inner * 0.14))
        ctx.addCurve(
            to: CGPoint(x: cx + inner * 0.17, y: cy - inner * 0.14),
            control1: CGPoint(x: cx - inner * 0.05, y: cy + inner * 0.25),
            control2: CGPoint(x: cx + inner * 0.05, y: cy + inner * 0.25)
        )
        ctx.strokePath()
    }
    ctx.restoreGState()

    // 极细玻璃内高光描边（贴合苹果原生质感）
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.setLineWidth(max(1.0, s * 0.004))
    ctx.strokePath()
    ctx.restoreGState()

    guard let image = ctx.makeImage() else {
        throw NSError(domain: "IconGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法生成 CGImage"])
    }
    let mutableData = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "IconGen", code: 3, userInfo: [NSLocalizedDescriptionKey: "无法创建 PNG 写入器"])
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "IconGen", code: 4, userInfo: [NSLocalizedDescriptionKey: "PNG 编码失败"])
    }
    return mutableData as Data
}

func appendUInt32BE(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.icns"
let previewPath = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil
let sourceImg = loadSourceImage()
print(sourceImg != nil ? "Using artwork app/icon-source.png" : "Fallback to vector icon")

let specs: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("ic11", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024)
]

var body = Data()
var pngCache: [Int: Data] = [:]
for (osType, px) in specs {
    let png: Data
    if let cached = pngCache[px] {
        png = cached
    } else {
        png = try renderIconPNGData(pixelSize: px, sourceImage: sourceImg)
        pngCache[px] = png
    }
    body.append(contentsOf: osType.utf8)
    appendUInt32BE(&body, UInt32(8 + png.count))
    body.append(png)
}

var icns = Data()
icns.append(contentsOf: "icns".utf8)
appendUInt32BE(&icns, UInt32(8 + body.count))
icns.append(body)

let outURL = URL(fileURLWithPath: outPath)
try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try icns.write(to: outURL, options: .atomic)
print("Generated ICNS at \(outPath) (\(icns.count) bytes)")

if let pPath = previewPath, let png512 = pngCache[512] {
    try png512.write(to: URL(fileURLWithPath: pPath), options: .atomic)
    print("Saved 512px icon preview at \(pPath)")
}
