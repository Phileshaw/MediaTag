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
    var title: String
    var artist: String
    var album: String
    var trackNumber: String?
    var discNumber: Int?
    var trackTotal: Int?
    var discTotal: Int?
    var trackNumberWidth: Int? = nil
    
    
    var artworkData: Data?
    var artworkBytes: Int? { artworkData?.count }
    var isDirty: Bool = false
    
    var fileName: String { url.lastPathComponent }
    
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
}





/*
extension TrackItem {
    static let sampleTracks: [TrackItem] = [
        TrackItem(url: URL(fileURLWithPath: "/Audiobooks/Part 01.mp3"), title: "Chapter 1 - The Arrival", artist: "Narrator A", album: "Book One", trackNumber: 1, discNumber: 1, artworkBytes: 120_000),
        TrackItem(url: URL(fileURLWithPath: "/Audiobooks/Part 02.mp3"), title: "Chapter 2 - Crossing", artist: "Narrator A", album: "Book One", trackNumber: 2, discNumber: 1, artworkBytes: 1_850_000, isDirty: true),
        TrackItem(url: URL(fileURLWithPath: "/Music/Track 01.mp3"), title: "Night Drive", artist: "Band X", album: "Late Sessions", trackNumber: 1, discNumber: 1, artworkBytes: 85_000)
    ]
}
*/
