import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

/// Makes a smaller or more compatible copy of a photo before it is sent (F39). The original is never touched.
public enum PhotoSize: String, CaseIterable, Sendable {
    case original, jpeg, small
    public var title: String {
        switch self {
        case .original: "Original"
        case .jpeg: "JPEG, full size"
        case .small: "Smaller JPEG (2048 px)"
        }
    }
}
public enum PhotoConvert {
    static let extensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "bmp"]
    /// GIFs are left alone: converting would lose the animation.
    public static func isPhoto(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }
    public struct Failure: Error {}

    /// The file to send: the original, or a converted copy in its own new folder under `folder`.
    public static func prepare(_ url: URL, size: PhotoSize, in folder: URL) throws -> URL {
        guard size != .original, isPhoto(url) else { return url }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { throw Failure() }
        let edge = size == .small ? min(2048, max(width, height)) : max(width, height)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: edge]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: image.colorSpace?.model == .rgb ? image.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failure() }
        // JPEG has no transparency; a clear background would turn black.
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); context.fill(frame); context.draw(image, in: frame)
        guard let flat = context.makeImage() else { throw Failure() }

        let own = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let target = own.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".jpg")
        guard let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw Failure() }
        // Keep the date and place; the picture itself is already turned the right way up.
        properties[kCGImagePropertyOrientation] = 1
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] { tiff[kCGImagePropertyTIFFOrientation] = 1; properties[kCGImagePropertyTIFFDictionary] = tiff }
        properties.removeValue(forKey: kCGImagePropertyPixelWidth); properties.removeValue(forKey: kCGImagePropertyPixelHeight)
        properties[kCGImageDestinationLossyCompressionQuality] = 0.85
        CGImageDestinationAddImage(destination, flat, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { try? FileManager.default.removeItem(at: own); throw Failure() }
        return target
    }
}
