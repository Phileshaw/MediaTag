//
//  TrackItem.swift
//  MediaTag
//
//  Created by Phil on 29/11/2026.
//
//  Core value-type model representing a loaded audio file, its editable tags,
//  embedded artwork, dirty state, and display/sorting helpers for the table.
//

import UniformTypeIdentifiers

// MARK: - Track Model

struct TrackItem: Identifiable, Hashable {
    let id = UUID()
    var url: URL
    var title: String?
    var artist: String?
    var album: String?
    var albumArtist: String?
    var genre: String?
    var year: String?
    var trackNumber: String?
    var discNumber: Int?
    var comment: String?
    
    var trackTotal: Int?
    var discTotal: Int?
    /// Optional zero-padding width applied when formatting `trackNumber` for display.
    var trackNumberWidth: Int? = nil
    
    var artworkData: Data?
    var artworkBytes: Int? { artworkData?.count }
    var artworkID: String?
    
    
    /// Tracks whether in-memory edits or filename changes still need to be written to disk.
    
    var isDirty: Bool = false
    
    /// Desired filename (including extension); may differ from `url.lastPathComponent` until saved.
    var fileName: String?
    
    // MARK: - Sorting & Formatting Helpers
    
    /// Missing or non-numeric track numbers return `Int.max` so they sort after numbered tracks.
    var sortTrackNumber: Int {
        guard let trackNumber, let numeric = Int(trackNumber) else {
            return Int.max
        }
        return numeric
    }
    
    var sortDiscNumber: Int { discNumber ?? Int.max }

    /// Flags tracks with large (>500 KB) embedded artwork that should use a full rewrite path when saving.
    var requiresFullRewrite: Bool {
        (artworkBytes ?? 0) > 500_000
    }
    
    var formattedTrackNumber: String {
        guard let trackNumber, !trackNumber.isEmpty else { return "—" }
        if let width = trackNumberWidth, width > 1, let numeric = Int(trackNumber) {
            return String(format: "%0\(width)d", numeric)
        }
        return trackNumber
    }
    
    var formattedDiscNumber: String {
        guard let discNumber else { return "—" }
        return "\(discNumber)"
    }
    
    var sortTitle: String { title ?? "" }
    var sortArtist: String { artist ?? "" }
    var sortAlbum: String { album ?? "" }
    var sortFileName: String { fileName ?? "" }
    
    // MARK: - Duration
    
    var durationMs: Int?
    
    /// Marked `nonisolated` so background album-matching logic can read rounded seconds directly.
    nonisolated var durationSeconds: Int? {
        guard let durationMs, durationMs > 0 else { return nil }
        return Int((Double(durationMs) / 1000.0).rounded())
    }
}



