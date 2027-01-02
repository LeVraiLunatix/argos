import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

/// What is done to a picture on the phone before it costs anything.
enum VisionPrep {
    private static func thumbnail(_ data: Data, maxSide: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxSide]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The same picture with its long side brought down to `maxSide`. A picture's price grows
    /// with its area. Smaller or unreadable pictures are returned as they are.
    static func downscaled(_ jpeg: Data, maxSide: Int, quality: Double = 0.8) -> Data {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              max(width, height) > maxSide,
              let image = thumbnail(jpeg, maxSide: maxSide) else { return jpeg }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return jpeg }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : jpeg
    }

    /// 64 bits saying where the picture gets darker from left to right (a "difference hash").
    static func fingerprint(_ jpeg: Data) -> UInt64? {
        guard let image = thumbnail(jpeg, maxSide: 64) else { return nil }
        var pixels = [UInt8](repeating: 0, count: 72)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 9, height: 8, bitsPerComponent: 8, bytesPerRow: 9,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 9, height: 8))
            return true
        }
        guard drawn else { return nil }
        var hash: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 { hash = hash << 1 | (pixels[y * 9 + x] > pixels[y * 9 + x + 1] ? 1 : 0) }
        }
        return hash
    }

    /// Whether two looks differ enough to be worth describing again.
    static func differs(_ a: UInt64, _ b: UInt64) -> Bool { (a ^ b).nonzeroBitCount >= 8 }
}
