// Renders the Sidechat logo SVGs into the extension's PNG icons and the app's AppIcon.icns.
// Run: swift scripts/render_icons.swift   (from the repository root)
import AppKit

func render(_ svg: String, size: Int, inset: CGFloat = 0) -> Data {
    guard let image = NSImage(contentsOfFile: svg) else { fatalError("cannot read \(svg)") }
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    let edge = CGFloat(size) * inset
    image.draw(in: NSRect(x: edge, y: edge, width: CGFloat(size) - 2 * edge, height: CGFloat(size) - 2 * edge))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let full = "extension/icons/sidechat.svg", small = "extension/icons/sidechat-small.svg"
for size in [16, 32, 48, 128] {
    try! render(size <= 32 ? small : full, size: size).write(to: URL(fileURLWithPath: "extension/icons/sidechat-\(size).png"))
}
// macOS app icons keep a margin around the tile (about 10% each side).
let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! render(px <= 32 ? small : full, size: px, inset: 0.1).write(to: set.appendingPathComponent(name))
    }
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", "installer/AppIcon.icns"]
try! tool.run()
tool.waitUntilExit()
print(tool.terminationStatus == 0 ? "icons written" : "iconutil failed")
