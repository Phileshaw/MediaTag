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
    private static let numericTokens: Set<String> = ["%track", "%disc"]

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
            if pattern[index] == "%" {
                if let paddedMatch = matchNumericTokenWithWidth(
                    in: pattern,
                    at: index,
                    values: values
                ) {
                    result.append(paddedMatch.formattedValue)
                    index = paddedMatch.nextIndex
                    continue
                }

                if let matchedToken = orderedTokens.first(where: { pattern[index...].hasPrefix($0) }) {
                    result.append(values[matchedToken] ?? "")
                    index = pattern.index(index, offsetBy: matchedToken.count)
                    continue
                }
            }

            result.append(pattern[index])
            index = pattern.index(after: index)
        }

        return result.trimmingCharacters(in: .whitespaces)
    }

    private static func matchNumericTokenWithWidth(
        in pattern: String,
        at startIndex: String.Index,
        values: [String: String]
    ) -> (formattedValue: String, nextIndex: String.Index)? {
        let suffix = pattern[startIndex...]

        guard let token = numericTokens
            .sorted(by: { $0.count > $1.count })
            .first(where: { suffix.hasPrefix($0) }) else {
            return nil
        }

        let afterToken = pattern.index(startIndex, offsetBy: token.count)
        guard afterToken < pattern.endIndex, pattern[afterToken] == ":" else {
            return nil
        }

        let digitsStart = pattern.index(after: afterToken)
        var cursor = digitsStart
        while cursor < pattern.endIndex, pattern[cursor].isASCII && pattern[cursor].isNumber {
            cursor = pattern.index(after: cursor)
        }

        guard cursor > digitsStart,
              let width = Int(pattern[digitsStart..<cursor]),
              (1...9).contains(width) else {
            return nil
        }

        let rawValue = values[token] ?? ""
        return (padNumericValue(rawValue, width: width), cursor)
    }

    private static func padNumericValue(_ raw: String, width: Int) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        // Handle slash-delimited tags like "01/12" by taking the leading number.
        let head = trimmed.split(separator: "/", maxSplits: 1).first.map(String.init) ?? trimmed
        let digits = head.filter(\.isASCII).filter(\.isNumber)
        guard let number = Int(digits) else { return raw }

        return number.formatted(
            .number
                .grouping(.never)
                .precision(.integerLength(width))
                .locale(Locale(identifier: "en_US_POSIX"))
        )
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
