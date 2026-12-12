import AppKit
import Foundation

func fail(_ message: String) -> Never {
    fputs("错误：\(message)\n", stderr)
    exit(1)
}

func convert(_ format: String, _ src: URL, _ dst: URL) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    p.arguments = ["-c", format, "-o", dst.path, src.path]
    try p.run()
    p.waitUntilExit()
    if p.terminationStatus != 0 { fail("iconutil 无法生成 \(dst.lastPathComponent)") }
}

// 从预乘 RGBA 还原色值，只调整有色部分，保留气泡、透明边缘和明暗层次。
func recolor(_ url: URL) throws {
    guard let image = NSImage(contentsOf: url),
          let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let ctx = CGContext(data: nil, width: cg.width, height: cg.height,
                              bitsPerComponent: 8, bytesPerRow: 4 * cg.width,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                          CGBitmapInfo.byteOrder32Big.rawValue),
          let bytes = ctx.data?.assumingMemoryBound(to: UInt8.self)
    else { fail("无法解码 \(url.lastPathComponent)") }
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))

    for i in stride(from: 0, to: ctx.bytesPerRow * cg.height, by: 4) {
        let alpha = Double(bytes[i + 3]) / 255
        if alpha == 0 { continue }
        let r = min(1, Double(bytes[i]) / 255 / alpha)
        let g = min(1, Double(bytes[i + 1]) / 255 / alpha)
        let b = min(1, Double(bytes[i + 2]) / 255 / alpha)
        let saturation = max(r, g, b) - min(r, g, b)
        let white = max(r, g, b) > 0.78 && saturation < 0.16
        let green = g > r * 1.04 && g > b * 1.02 && saturation > 0.08
        var rgb = (r, g, b)
        if green || (!white && saturation > 0.10) {
            let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let gray = min(0.74, max(0.34, 0.28 + luminance * 0.52))
            rgb = (gray * 0.96, gray * 0.98, gray)
        }
        bytes[i] = UInt8(rgb.0 * alpha * 255)
        bytes[i + 1] = UInt8(rgb.1 * alpha * 255)
        bytes[i + 2] = UInt8(rgb.2 * alpha * 255)
    }
    guard let output = ctx.makeImage(),
          let png = NSBitmapImageRep(cgImage: output).representation(using: .png, properties: [:])
    else { fail("无法编码 \(url.lastPathComponent)") }
    try png.write(to: url)
}

func main() throws {
    let args = CommandLine.arguments
    guard args.count == 3 else { fail("用法：swift tools/gray.swift 输入.icns 输出.icns") }
    let fm = FileManager.default
    let src = URL(fileURLWithPath: args[1])
    let dst = URL(fileURLWithPath: args[2])
    guard src.pathExtension == "icns" && dst.pathExtension == "icns" else { fail("需要 .icns 路径") }
    guard !fm.fileExists(atPath: dst.path) else { fail("输出已存在，不会覆盖。") }
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: temp, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: temp) }
    let icons = temp.appendingPathComponent("Gray.iconset")
    try convert("iconset", src, icons)
    let files = try fm.contentsOfDirectory(at: icons, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "png" }
    if files.isEmpty { fail("图标中没有可用的 PNG") }
    for file in files { try recolor(file) }
    let output = temp.appendingPathComponent("Gray.icns")
    try convert("icns", icons, output)
    try fm.copyItem(at: output, to: dst)
    print("已生成 \(dst.path)（\(files.count) 种尺寸）")
}

do {
    try main()
} catch {
    fail(error.localizedDescription)
}
