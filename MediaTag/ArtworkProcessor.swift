//
//  ArtworkProcessor.swift
//  MediaTag
//
//  Created by Phil on 07/12/2026.
//
import SwiftUI
import UniformTypeIdentifiers

enum ArtworkProcessor {
    static let maxWidth: CGFloat = 500
    static let jpegCompression: CGFloat = 0.85

    static func prepareJPEGData(from data: Data) -> Data? {
        guard let image = NSImage(data: data) else { return nil }
        return prepareJPEGData(from: image)
    }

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

    private static func pixelSize(of image: NSImage) -> CGSize {
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return CGSize(width: cgImage.width, height: cgImage.height)
        }
        for rep in image.representations where rep.pixelsWide > 0 && rep.pixelsHigh > 0 {
            return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        return image.size
    }
}
