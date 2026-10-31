import Foundation
import AppKit

// A small copy of the desktop picture for the panel's glass (spec 7.13). The panel blurs it, so little detail is needed.
let wallpaperPixels = 480

func wallpaperImage(url: URL) throws -> [String: Any] {
    let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: wallpaperPixels,
                   kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
          let jpeg = encodeJPEG(image, maxBytes: 150_000) else { throw HostError.wallpaperUnavailable }
    return ["mime": "image/jpeg", "base64": jpeg.base64EncodedString(), "width": image.width, "height": image.height]
}

// The picture of the desktop in use, which is the one behind the panel. Test builds never read the real one.
func currentWallpaper() throws -> [String: Any] {
    #if SIDECHAT_SYNTHETIC
    throw HostError.wallpaperUnavailable
    #else
    guard let screen = NSScreen.main ?? NSScreen.screens.first, let url = NSWorkspace.shared.desktopImageURL(for: screen) else { throw HostError.wallpaperUnavailable }
    return try wallpaperImage(url: url)
    #endif
}
