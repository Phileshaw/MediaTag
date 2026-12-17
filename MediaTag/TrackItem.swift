//
//  TrackItem.swift
//  MediaTag
//
//  Created by Phil on 29/11/2026.
//

import UniformTypeIdentifiers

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
    var trackNumberWidth: Int? = nil
    
    
    var artworkData: Data?
    var artworkBytes: Int? { artworkData?.count }
    var isDirty: Bool = false
    
    var fileName: String?
    
    var sortTrackNumber: Int {
        guard let trackNumber, let numeric = Int(trackNumber) else {
            return Int.max
        }
        return numeric
    }
    
    var sortDiscNumber: Int { discNumber ?? Int.max }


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

    var durationMs: Int?
    
    nonisolated var durationSeconds: Int? {
        guard let durationMs, durationMs > 0 else { return nil }
        return Int((Double(durationMs) / 1000.0).rounded())
    }
    

}



