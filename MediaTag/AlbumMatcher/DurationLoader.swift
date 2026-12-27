//
//  DurationLoader.swift
//  MediaTag
//
//  Created by Phil on 14/12/2026.
//
//  Actor that reads and caches audio file durations (in milliseconds) using AVURLAsset.
//

import AVFoundation
import Foundation

// MARK: - Audio Duration Loader

actor AudioDurationLoader {
    private var cache: [URL: Int] = [:]

    func durationMs(for url: URL) async -> Int? {
        if let cached = cache[url] {
            return cached
        }

        let asset = AVURLAsset(url: url)
        do {
            let duration = try await asset.load(.duration)
            guard duration.isValid, !duration.isIndefinite else { return nil }
            let seconds = CMTimeGetSeconds(duration)
            guard seconds.isFinite, seconds >= 0 else { return nil }

            let ms = Int((seconds * 1000.0).rounded())
            cache[url] = ms
            return ms
        } catch {
            return nil
        }
    }

    func durationsByID(for tracks: [TrackItem]) async -> [TrackItem.ID: Int] {
        var results: [TrackItem.ID: Int] = [:]
        results.reserveCapacity(tracks.count)

        for track in tracks {
            if let existing = track.durationMs {
                results[track.id] = existing
                continue
            }
            if let ms = await durationMs(for: track.url) {
                results[track.id] = ms
            }
        }

        return results
    }
}
