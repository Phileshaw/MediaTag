import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum ArtworkProcessor {
    static let maxWidth: CGFloat = 500
    static let jpegCompression: CGFloat = 0.85

    static func prepareJPEGData(from data: Data) -> Data? {
        guard let image = NSImage(data: data) else { return nil }
        return prepareJPEGData(from: image)
    }

    /// Scales `image` proportionally down to `maxWidth` and encodes it as JPEG.
    static func prepareJPEGData(from image: NSImage) -> Data? {
        let source = pixelSize(of: image)
        guard source.width > 0, source.height > 0 else { return nil }

        let targetWidth = min(source.width, maxWidth)
        let targetHeight = max(1, round(source.height * (targetWidth / source.width)))
        let destRect = CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight)

        return renderJPEG(
            canvasSize: CGSize(width: targetWidth, height: targetHeight),
            fillColor: nil,
            compressionQuality: jpegCompression
        ) { ctx in
            drawImage(image, in: destRect, ctx: ctx)
        }
    }

    /// Renders `image` aspect-fitted into a square `dimension × dimension` sRGB JPEG,
    /// filling any padded area with `backgroundColor` or the sampled dominant colour.
    static func squareJPEGData(
        from image: NSImage,
        dimension: Int = 500,
        backgroundColor: NSColor? = nil,
        compressionQuality: Double = 0.85
    ) -> Data? {
        let source = pixelSize(of: image)
        guard dimension > 0, source.width > 0, source.height > 0 else { return nil }

        let side = CGFloat(dimension)
        let fillColor = backgroundColor
            ?? dominantColor(from: image)
            ?? .white

        let scale = min(side / source.width, side / source.height)
        let drawWidth = max(1, round(source.width * scale))
        let drawHeight = max(1, round(source.height * scale))
        let destRect = CGRect(
            x: round((side - drawWidth) / 2),
            y: round((side - drawHeight) / 2),
            width: drawWidth,
            height: drawHeight
        )

        return renderJPEG(
            canvasSize: CGSize(width: side, height: side),
            fillColor: fillColor,
            compressionQuality: compressionQuality
        ) { ctx in
            drawImage(image, in: destRect, ctx: ctx)
        }
    }

    static func pixelSize(of image: NSImage) -> CGSize {
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return CGSize(width: cgImage.width, height: cgImage.height)
        }
        for rep in image.representations where rep.pixelsWide > 0 && rep.pixelsHigh > 0 {
            return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        return image.size
    }

    static func dominantColor(from image: NSImage, sampleSize: Int = 24) -> NSColor? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        return dominantColor(from: cgImage, sampleSize: sampleSize)
    }

    static func dominantColor(from cgImage: CGImage, sampleSize: Int = 24) -> NSColor? {
        let size = max(1, sampleSize)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: size,
                  height: size,
                  bitsPerComponent: 8,
                  bytesPerRow: size * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        guard let raw = ctx.data else { return nil }
        let bytes = raw.bindMemory(to: UInt8.self, capacity: size * size * 4)

        var totalR = 0.0, totalG = 0.0, totalB = 0.0, totalWeight = 0.0
        for i in stride(from: 0, to: size * size * 4, by: 4) {
            let alpha = Double(bytes[i + 3]) / 255.0
            guard alpha >= 0.05 else { continue }
            // premultipliedLast already stores alpha-weighted RGB channels.
            totalR += Double(bytes[i])
            totalG += Double(bytes[i + 1])
            totalB += Double(bytes[i + 2])
            totalWeight += alpha
        }

        guard totalWeight > 0 else { return nil }
        
        let red = CGFloat((totalR / totalWeight) / 255.0)
        let green = CGFloat((totalG / totalWeight) / 255.0)
        let blue = CGFloat((totalB / totalWeight) / 255.0)
        let alpha: CGFloat = 1.0

        let sampled = NSColor(
            red: red,
            green: green,
            blue: blue,
            alpha: alpha
        )
        
        return sampled.boostingSaturation(by: 1.25)
    }

    // MARK: - Shared Rendering

    private static func renderJPEG(
        canvasSize: CGSize,
        fillColor: NSColor?,
        compressionQuality: Double,
        draw: (CGContext) -> Void
    ) -> Data? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: Int(canvasSize.width),
                  height: Int(canvasSize.height),
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            return nil
        }

        if let fillColor, let cgColor = fillColor.usingColorSpace(.sRGB)?.cgColor {
            ctx.setFillColor(cgColor)
            ctx.fill(CGRect(origin: .zero, size: canvasSize))
        }

        ctx.interpolationQuality = .high
        draw(ctx)

        guard let outImage = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }

        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: compressionQuality
        ]
        CGImageDestinationAddImage(dest, outImage, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private static func drawImage(_ image: NSImage, in rect: CGRect, ctx: CGContext) {
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            ctx.draw(cgImage, in: rect)
            return
        }
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        nsCtx.imageInterpolation = .high
        image.draw(in: rect, from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
    }
}


/*
// Temporary compatibility shim while migrating BookInfoSheet / cover-canvas callers.
enum CoverCanvasProcessor {
    static func squareJPEGData(
        from image: NSImage,
        backgroundColor: NSColor? = nil,
        jpegQuality: CGFloat = 0.88
    ) -> Data? {
        let size = ArtworkProcessor.pixelSize(of: image)
        let side = Int(max(size.width, size.height).rounded())
        return ArtworkProcessor.squareJPEGData(
            from: image,
            dimension: side,
            backgroundColor: backgroundColor,
            compressionQuality: Double(jpegQuality)
        )
    }

    static func dominantColor(from cgImage: CGImage, sampleSize: Int = 24) -> NSColor? {
        ArtworkProcessor.dominantColor(from: cgImage, sampleSize: sampleSize)
    }
}
*/

private extension NSColor {
    func boostingSaturation(by factor: CGFloat = 1.25, minimumSaturation: CGFloat = 0.0) -> NSColor {
        guard let hsb = usingColorSpace(.deviceRGB) ?? usingColorSpace(.sRGB) else { return self }
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        hsb.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let boosted = min(max(saturation * factor, minimumSaturation), 1.0)
        return NSColor(hue: hue, saturation: boosted, brightness: brightness, alpha: alpha)
    }
}

