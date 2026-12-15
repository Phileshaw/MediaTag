//
//  ReleaseMatcher.swift
//  MediaTag
//
//  Created by Phil on 15/12/2026.
//

import Foundation

struct TrackDurationInput: Sendable {
    let id: TrackItem.ID
    let currentTitle: String
    let durationMs: Int?
    let discNumber: Int?
    let trackNumber: Int?
}

struct MatchedTrackTitle: Sendable {
    let trackID: TrackItem.ID
    let title: String
    let durationDeltaMs: Int?
}

struct MatchedRelease: Sendable {
    let release: MBRelease
    let score: Double
    let matchedTitles: [TrackItem.ID: MatchedTrackTitle]
}

struct ReleaseMatcher: Sendable {
    let toleranceMs: Int

    init(toleranceMs: Int = 3000) {
        self.toleranceMs = max(0, toleranceMs)
    }

    func bestMatch(
        for tracks: [TrackDurationInput],
        queryAlbum: String,
        queryArtist: String,
        queryYear: String = "",
        in candidates: [MBRelease]
    ) -> MatchedRelease? {
        guard !tracks.isEmpty, !candidates.isEmpty else { return nil }

        let orderedTracks = sortTracks(tracks)
        let scored = candidates.compactMap { release -> MatchedRelease? in
            score(
                release: release,
                tracks: orderedTracks,
                queryAlbum: queryAlbum,
                queryArtist: queryArtist,
                queryYear: queryYear
            )
        }

        return scored.max { $0.score < $1.score }
    }

    private func sortTracks(_ tracks: [TrackDurationInput]) -> [TrackDurationInput] {
        tracks.enumerated().sorted { lhs, rhs in
            let lDisc = lhs.element.discNumber ?? 1
            let rDisc = rhs.element.discNumber ?? 1
            if lDisc != rDisc { return lDisc < rDisc }

            let lTrack = lhs.element.trackNumber ?? Int.max
            let rTrack = rhs.element.trackNumber ?? Int.max
            if lTrack != rTrack { return lTrack < rTrack }

            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private func score(
        release: MBRelease,
        tracks: [TrackDurationInput],
        queryAlbum: String,
        queryArtist: String,
        queryYear: String
    ) -> MatchedRelease? {
        let candidateTracks = flattenedTracks(from: release)
        guard !candidateTracks.isEmpty else { return nil }

        var totalScore: Double = 0

        // 1. Track count proximity
        let countDiff = abs(candidateTracks.count - tracks.count)
        if countDiff == 0 {
            totalScore += 40.0
        } else {
            totalScore -= Double(countDiff) * 8.0
        }

        // 2. Duration alignment & title mapping
        var mappings: [TrackItem.ID: MatchedTrackTitle] = [:]
        var usedCandidateIndices = Set<Int>()

        for (index, fileTrack) in tracks.enumerated() {
            if let fileMs = fileTrack.durationMs {
                var bestIdx: Int?
                var bestDelta = Int.max

                for (cIdx, cTrack) in candidateTracks.enumerated() where !usedCandidateIndices.contains(cIdx) {
                    guard let cMs = cTrack.durationMs else { continue }
                    let delta = abs(cMs - fileMs)
                    if delta <= toleranceMs && delta < bestDelta {
                        bestDelta = delta
                        bestIdx = cIdx
                    }
                }

                let chosenIdx = bestIdx ?? (index < candidateTracks.count && !usedCandidateIndices.contains(index) ? index : nil)

                if let cIdx = chosenIdx {
                    usedCandidateIndices.insert(cIdx)
                    let cTrack = candidateTracks[cIdx]

                    if let cMs = cTrack.durationMs {
                        let delta = abs(cMs - fileMs)
                        if delta <= toleranceMs {
                            let proximity = 1.0 - (Double(delta) / Double(max(1, toleranceMs)))
                            totalScore += 10.0 + (10.0 * proximity)
                            mappings[fileTrack.id] = MatchedTrackTitle(
                                trackID: fileTrack.id,
                                title: cTrack.title,
                                durationDeltaMs: cMs - fileMs
                            )
                        } else {
                            totalScore -= min(15.0, Double(delta) / 2000.0)
                            mappings[fileTrack.id] = MatchedTrackTitle(
                                trackID: fileTrack.id,
                                title: cTrack.title,
                                durationDeltaMs: cMs - fileMs
                            )
                        }
                    } else {
                        mappings[fileTrack.id] = MatchedTrackTitle(
                            trackID: fileTrack.id,
                            title: cTrack.title,
                            durationDeltaMs: nil
                        )
                    }
                }
            } else if index < candidateTracks.count, !usedCandidateIndices.contains(index) {
                usedCandidateIndices.insert(index)
                mappings[fileTrack.id] = MatchedTrackTitle(
                    trackID: fileTrack.id,
                    title: candidateTracks[index].title,
                    durationDeltaMs: nil
                )
            }
        }

        // 3. Release year proximity (when file year is present)
        totalScore += yearScore(queryYear: queryYear, releaseYear: release.releaseYear)

        // 4. Album / artist tie-breaker
        totalScore += textSimilarity(queryAlbum, release.title) * 8.0
        if queryArtist.caseInsensitiveCompare("Unknown Artist") != .orderedSame {
            totalScore += textSimilarity(queryArtist, release.artistSummary) * 6.0
        }

        return MatchedRelease(release: release, score: totalScore, matchedTitles: mappings)
    }

    private func yearScore(queryYear: String, releaseYear: String) -> Double {
        let trimmedTarget = queryYear.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let targetInt = Int(String(trimmedTarget.prefix(4))),
              let candidateInt = Int(String(releaseYear.prefix(4))) else {
            return 0.0
        }

        let yearDiff = abs(candidateInt - targetInt)
        if yearDiff == 0 {
            return 12.0
        }
        // Gradual penalty for anniversary/reissue year drift without overriding strong duration matches
        return -min(12.0, Double(yearDiff) * 0.4)
    }

    private func flattenedTracks(from release: MBRelease) -> [MBTrack] {
        guard let media = release.media else { return [] }
        let sortedMedia = media.sorted { ($0.position ?? 1) < ($1.position ?? 1) }
        return sortedMedia.flatMap { $0.tracks ?? [] }
    }

    private func textSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let a = lhs.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let b = rhs.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        if a == b { return 1.0 }
        if b.contains(a) || a.contains(b) { return 0.75 }
        return 0.0
    }
    
    
    func rankSearchCandidates(
            for tracks: [TrackDurationInput],
            queryAlbum: String,
            queryArtist: String,
            queryYear: String = "",
            in candidates: [MBRelease]
        ) -> [MatchedRelease] {
            guard !candidates.isEmpty else { return [] }

            let orderedTracks = sortTracks(tracks)

            return candidates.compactMap { release in
                let flatTracks = flattenedTracks(from: release)
                if !flatTracks.isEmpty {
                    return score(
                        release: release,
                        tracks: orderedTracks,
                        queryAlbum: queryAlbum,
                        queryArtist: queryArtist,
                        queryYear: queryYear
                    )
                }

                var totalScore: Double = 0

                // 1. Track count proximity when summary track count is available
                if let mbTrackCount = summaryTrackCount(for: release), !tracks.isEmpty {
                    let countDiff = abs(mbTrackCount - tracks.count)
                    if countDiff == 0 {
                        totalScore += 40.0
                    } else {
                        totalScore -= Double(countDiff) * 8.0
                    }
                }

                // 2. Release year proximity
                totalScore += yearScore(queryYear: queryYear, releaseYear: release.releaseYear)

                // 3. Album / artist similarity
                totalScore += textSimilarity(queryAlbum, release.title) * 8.0
                if queryArtist.caseInsensitiveCompare("Unknown Artist") != .orderedSame {
                    totalScore += textSimilarity(queryArtist, release.artistSummary) * 6.0
                }

                return MatchedRelease(release: release, score: totalScore, matchedTitles: [:])
            }
            .sorted { $0.score > $1.score }
        }

        func matchFullRelease(
            _ fullRelease: MBRelease,
            for tracks: [TrackDurationInput],
            queryAlbum: String,
            queryArtist: String,
            queryYear: String = ""
        ) -> MatchedRelease? {
            let orderedTracks = sortTracks(tracks)
            return score(
                release: fullRelease,
                tracks: orderedTracks,
                queryAlbum: queryAlbum,
                queryArtist: queryArtist,
                queryYear: queryYear
            )
        }

        private func summaryTrackCount(for release: MBRelease) -> Int? {
            // Adjust property name if your MBRelease uses `trackCount` / `track-count`
            if let media = release.media, !media.isEmpty {
                let total = media.compactMap(\.trackCount).reduce(0, +)
                if total > 0 { return total }
            }
            return nil
        }
}
