import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Element and window frames are AX global points with a top-left origin. The result is a pixel rect
// in the captured window image, rounded inward so partially covered edge pixels never carry background.
func cropRect(element: CGRect, window: CGRect, scale: CGFloat, inset: CGFloat) -> CGRect {
    let x0 = ((element.minX - window.minX + inset) * scale).rounded(.up)
    let y0 = ((element.minY - window.minY + inset) * scale).rounded(.up)
    let x1 = ((element.maxX - window.minX - inset) * scale).rounded(.down)
    let y1 = ((element.maxY - window.minY - inset) * scale).rounded(.down)
    return CGRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
}

// Quality steps 0.8 → 0.4, then 70% downscales until the JPEG fits or the image gets tiny.
func encodeJPEG(_ image: CGImage, maxBytes: Int, startQuality: CGFloat = 0.8) -> Data? {
    var current = image
    while current.width >= 64 && current.height >= 64 {
        for step in 0...4 {
            let quality = startQuality - CGFloat(step) * 0.1
            guard quality >= 0.39 else { break }
            if let data = jpegData(current, quality: quality), data.count <= maxBytes { return data }
        }
        guard let smaller = scaled(current, by: 0.7) else { return nil }
        current = smaller
    }
    return nil
}

private func jpegData(_ image: CGImage, quality: CGFloat) -> Data? {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    return CGImageDestinationFinalize(destination) ? data as Data : nil
}

func scaled(_ image: CGImage, by factor: CGFloat) -> CGImage? {
    let width = max(1, Int(CGFloat(image.width) * factor)), height = max(1, Int(CGFloat(image.height) * factor))
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()
}
