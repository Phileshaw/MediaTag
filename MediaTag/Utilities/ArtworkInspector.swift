//
//  ArtworkInspector.swift
//  MediaTag
//
//  Created by Phil on 31/12/2026.
//
import SwiftUI


struct ArtworkInspectorPopoverView: View {
    let image: NSImage
    let pixelSize: CGSize?
    let suggestedName: String
    let artworkData: Data?
    let onCopy: () -> Void
    let onSave: ((Data, String) -> Void)?

    @Environment(\.dismiss) private var dismiss

    private var dimensionsLabel: String {
        if let size = pixelSize {
            return "\(Int(size.width)) × \(Int(size.height)) px"
        }
        let rep = image.representations.first
        let w = rep?.pixelsWide ?? Int(image.size.width)
        let h = rep?.pixelsHigh ?? Int(image.size.height)
        return "\(w) × \(h) px"
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Artwork Inspector")
                    .font(.headline)
                Spacer()
                Text(dimensionsLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: 500, height: 500)
                .background(Color(nsColor: .underPageBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(.quaternary, lineWidth: 1)
                )

            HStack {
                Button("Copy Artwork") {
                    onCopy()
                }

                if let data = artworkData, let onSave {
                    Button("Save Artwork...") {
                        onSave(data, suggestedName)
                    }
                }

                Spacer()

                Button("Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .fixedSize()
    }
}
