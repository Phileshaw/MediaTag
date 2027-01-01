//
//  CoverArtCheck.swift
//  MediaTag
//
//  Created by Phil on 15/12/2026.
//
//  Decodes downloaded cover art bytes and records its pixel dimensions and squareness.
//

import AppKit

// MARK: - Cover Art Inspection

struct CoverArtCheck: Sendable, Equatable {
    let data: Data
    let image: NSImage
    let width: Int
    let height: Int
    let isSquare: Bool

    init?(data: Data) {
        guard let nsImage = NSImage(data: data) else { return nil }
        // Prefer pixel dimensions from representation when available
        let rep = nsImage.representations.first
        let w = (rep?.pixelsWide).flatMap { $0 > 0 ? $0 : nil } ?? Int(nsImage.size.width.rounded())
        let h = (rep?.pixelsHigh).flatMap { $0 > 0 ? $0 : nil } ?? Int(nsImage.size.height.rounded())
        guard w > 0, h > 0 else { return nil }

        self.data = data
        self.image = nsImage
        self.width = w
        self.height = h
        self.isSquare = abs(w - h) <= 2
    }
}
