//
//  AudioTagModels.swift
//  MediaTag
//
//  Created by Phil on 14/12/2026.
//
//  Defines the AudioTagService protocol shared by format-specific tag backends
//  and TagTextHelper utilities for trimming, slash-pair parsing, and MIME detection.
//

import Foundation
import AppKit

// MARK: - Tag Service Protocol

protocol AudioTagService {
    func readMetadata(from url: URL) -> ParsedTagMetadata
    func saveSingleTrack(_ track: TrackItem) async throws -> TrackItem
    func saveChanges(
        tracks: inout [TrackItem],
        onProgress: ((Int, Int, [TrackItem]) -> Void)?
    ) throws -> Int
}

// MARK: - Shared Tag Formatting Helpers

enum TagTextHelper {
    nonisolated static func nonEmptyTrimmed(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    /// Parses "3" or "3/12" into (number: "3", total: 12)
    nonisolated static func parseSlashPair(_ raw: String?) -> (number: String?, total: Int?) {
        guard let cleaned = nonEmptyTrimmed(raw) else { return (nil, nil) }
        let parts = cleaned.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        let num = nonEmptyTrimmed(String(parts[0]))
        let total: Int? = parts.count > 1
            ? Int(parts[1].trimmingCharacters(in: .whitespacesAndNewlines))
            : nil
        return (num, total)
    }

    /// Formats track/disc numbers for Vorbis comments like TRACKNUMBER / DISCNUMBER
    nonisolated static func formatSlashPair(number: String?, total: Int?) -> String? {
        guard let num = nonEmptyTrimmed(number) else { return nil }
        if let total {
            return "\(num)/\(total)"
        }
        return num
    }

    /// Detects basic MIME type from image bytes for FLAC PICTURE blocks
    nonisolated static func mimeType(for imageData: Data) -> String {
        if imageData.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            return "image/png"
        }
        return "image/jpeg"
    }
}
