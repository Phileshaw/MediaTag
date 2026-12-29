//
//  ArtworkProcessor.swift
//  MediaTag
//
//  Created by Phil on 07/12/2026.
//
//  Image normalization helpers for resizing embedded artwork to JPEG
//  (aspect-preserving or square-stretched) and inspecting pixel dimensions.
//
import SwiftUI
import UniformTypeIdentifiers
import ImageIO

// MARK: - Artwork Processing

enum ArtworkProcessor {
    static let maxWidth: CGFloat = 500
    static let jpegCompression: CGFloat = 0.85

    static func prepareJPEGData(from data: Data) -> Data? {
        guard let image = NSImage(data: data) else { return nil }
        return prepareJPEGData(from: image)
    }
    
    /// Scales `image` proportionally down to `maxWidth` and encodes it as JPEG.
    static func prepareJPEGData(from image: NSImage) -> Data? {
        let sourceSize = pixelSize(of: image)
        guard sourceSize.width > 0, sourceSize.height > 0 else { return nil }
        
        let targetWidth = min(sourceSize.width, maxWidth)
        let scale = targetWidth / sourceSize.width
        let targetHeight = max(1, round(sourceSize.height * scale))
        
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
        
        guard let ctx = CGContext(
            data: nil,
            width: Int(targetWidth),
            height: Int(targetHeight),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        
        ctx.interpolationQuality = .high
        
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        } else {
            let drawingContext = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = drawingContext
            image.draw(
                in: NSRect(x: 0, y: 0, width: targetWidth, height: targetHeight),
                from: .zero,
                operation: .copy,
                fraction: 1.0
            )
            NSGraphicsContext.restoreGraphicsState()
        }
        
        guard let resizedCGImage = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: resizedCGImage)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: jpegCompression])
    }
    
    
    /// Renders `image` into a square `dimension × dimension` sRGB JPEG via ImageIO.
    static func squareJPEGData(
            from image: NSImage,
            dimension: Int = 500,
            compressionQuality: Double = 0.85
        ) -> Data? {
            guard dimension > 0,
                  let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(
                      data: nil,
                      width: dimension,
                      height: dimension,
                      bitsPerComponent: 8,
                      bytesPerRow: 0,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                  ) else {
                return nil
            }

            let destRect = CGRect(x: 0, y: 0, width: dimension, height: dimension)
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fill(destRect)

            var proposedRect = destRect
            if let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) {
                ctx.interpolationQuality = .high
                ctx.draw(cgImage, in: destRect)
            } else {
                let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = nsCtx
                nsCtx.imageInterpolation = .high
                image.draw(
                    in: NSRect(origin: .zero, size: NSSize(width: dimension, height: dimension)),
                    from: NSRect(origin: .zero, size: image.size),
                    operation: .copy,
                    fraction: 1.0
                )
                NSGraphicsContext.restoreGraphicsState()
            }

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


    static func pixelSize(of image: NSImage) -> CGSize {
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return CGSize(width: cgImage.width, height: cgImage.height)
        }
        for rep in image.representations where rep.pixelsWide > 0 && rep.pixelsHigh > 0 {
            return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        return image.size
    }
}

// MARK: - Square Cover Canvas

/// Centers a rectangular book cover on a square JPEG filled with its alpha-weighted average color.
enum CoverCanvasProcessor {
    static func squareJPEGData(
        from image: NSImage,
        backgroundColor: NSColor? = nil,
        jpegQuality: CGFloat = 0.88
    ) -> Data? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }

        let sourceWidth = cgImage.width
        let sourceHeight = cgImage.height
        guard sourceWidth > 0, sourceHeight > 0 else { return nil }

        let fillColor = backgroundColor
            ?? dominantColor(from: cgImage)
            ?? .white

        let side = max(sourceWidth, sourceHeight)
        let xOffset = CGFloat(side - sourceWidth) / 2.0
        let yOffset = CGFloat(side - sourceHeight) / 2.0

        guard let bitmapRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: side,
            pixelsHigh: side,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }

        guard let context = NSGraphicsContext(bitmapImageRep: bitmapRep) else {
            return nil
        }
        NSGraphicsContext.current = context

        fillColor.setFill()
        NSRect(x: 0, y: 0, width: side, height: side).fill()

        context.cgContext.draw(
            cgImage,
            in: CGRect(x: xOffset, y: yOffset, width: CGFloat(sourceWidth), height: CGFloat(sourceHeight))
        )

        context.flushGraphics()

        return bitmapRep.representation(
            using: .jpeg,
            properties: [.compressionFactor: jpegQuality]
        )
    }
    
    static func dominantColor(from cgImage: CGImage, sampleSize: Int = 24) -> NSColor? {
        let width = max(1, sampleSize)
        let height = max(1, sampleSize)
        
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        
        guard let pixelData = context.data else { return nil }
        let bytes = pixelData.bindMemory(to: UInt8.self, capacity: width * height * 4)
        
        var totalR: Double = 0
        var totalG: Double = 0
        var totalB: Double = 0
        var totalWeight: Double = 0
        
        for i in stride(from: 0, to: width * height * 4, by: 4) {
            let a = Double(bytes[i + 3]) / 255.0
            if a < 0.05 { continue }
            
            // Un-premultiply if needed, then weight by alpha
            let r = Double(bytes[i]) / a
            let g = Double(bytes[i + 1]) / a
            let b = Double(bytes[i + 2]) / a
            
            totalR += r * a
            totalG += g * a
            totalB += b * a
            totalWeight += a
        }
        
        guard totalWeight > 0 else { return nil }
        
        let sampled = NSColor(
            red: CGFloat((totalR / totalWeight) / 255.0),
            green: CGFloat((totalG / totalWeight) / 255.0),
            blue: CGFloat((totalB / totalWeight) / 255.0),
            alpha: 1.0
        )

        return sampled.boostingSaturation(by: 1.25)
    }
}


extension NSColor {
func boostingSaturation(by factor: CGFloat = 1.25, minimumSaturation: CGFloat = 0.0) -> NSColor {
    guard let hsb = usingColorSpace(.deviceRGB) ?? usingColorSpace(.sRGB) else {
        return self
    }

    var hue: CGFloat = 0
    var saturation: CGFloat = 0
    var brightness: CGFloat = 0
    var alpha: CGFloat = 0

    hsb.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)

    let boostedSaturation = min(max(saturation * factor, minimumSaturation), 1.0)
    return NSColor(
        hue: hue,
        saturation: boostedSaturation,
        brightness: brightness,
        alpha: alpha
    )
}
}
