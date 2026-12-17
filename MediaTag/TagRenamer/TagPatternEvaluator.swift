//
//  TagPatternEvaluator.swift
//  MediaTag
//
//  Created by Phil on 03/12/2026.
//

import Foundation

enum TagPatternEvaluator {
    
    static func resolve(pattern: String, values: [String: String]) -> String {
        var result = pattern
        for (token, replacement) in values {
            result = result.replacingOccurrences(of: token, with: replacement)
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    static func previewValues(for track: TrackItem, index: Int) -> [String: String] {

        let baseName = track.url.deletingPathExtension().lastPathComponent

        return [
            "%title": track.title ?? "",
            "%artist": track.artist ?? "",
            "%album": track.album ?? "",
            "%albumartist": track.albumArtist ?? "",
            "%genre": track.genre ?? "",
            "%year": track.year ?? "",
            "%track": track.trackNumber ?? "\(index + 1)",
            "%disc": track.discNumber.map(String.init) ?? "1",
            "%comment": track.comment ?? "",
            "%filename": baseName,
            "%renumber": track.trackNumber ?? "01"
        ]
    }
}
