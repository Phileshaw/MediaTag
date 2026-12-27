//
//  TagPatternEvaluator.swift
//  MediaTag
//
//  Created by Phil on 03/12/2026.
//
//  Resolves `%token` placeholders in Tag Formatter patterns against a track's
//  metadata dictionary.
//

import Foundation

// MARK: - Pattern Evaluation

enum TagPatternEvaluator {
    
    /// Resolves `%token` placeholders in a single left-to-right pass using longest-match-first.
    /// This prevents prefix collisions (e.g. `%album` matching inside `%albumartist`) and avoids
    /// re-expanding literal `%...` text that came from a replacement value.
    static func resolve(pattern: String, values: [String: String]) -> String {
        guard !pattern.isEmpty, !values.isEmpty else {
            return pattern.trimmingCharacters(in: .whitespaces)
        }

        // Order longest tokens first so `%albumartist` always wins over `%album`.
        let orderedTokens = values.keys.sorted { lhs, rhs in
            lhs.count != rhs.count ? lhs.count > rhs.count : lhs < rhs
        }

        var result = ""
        result.reserveCapacity(pattern.count)
        var index = pattern.startIndex

        while index < pattern.endIndex {
            if pattern[index] == "%",
               let matchedToken = orderedTokens.first(where: { pattern[index...].hasPrefix($0) }) {
                result.append(values[matchedToken] ?? "")
                index = pattern.index(index, offsetBy: matchedToken.count)
            } else {
                result.append(pattern[index])
                index = pattern.index(after: index)
            }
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
