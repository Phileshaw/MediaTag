//
//  LyricsCacheStore.swift
//  MediaTag
//
//  Created by Phil on 17/12/2026.
//
//  Persistent JSON cache actor for lyrics keyed by artist, album, and title
//  under Application Support/MediaTag/lyrics-cache.json.
//

import Foundation

// MARK: - Lyrics Cache Store

actor LyricsCacheStore {
    private var entries: [String: String] = [:]
    private let fileURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MediaTag", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("lyrics-cache.json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            self.entries = decoded
        }
    }

    nonisolated static func key(for track: TrackItem) -> String {
        let a = (track.artist ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let al = (track.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let t = (track.title ?? track.fileName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(a)|\(al)|\(t)"
    }

    func lyrics(for tracks: [TrackItem]) -> [TrackItem.ID: String] {
        var result: [TrackItem.ID: String] = [:]
        for track in tracks {
            if let text = entries[Self.key(for: track)], !text.isEmpty {
                result[track.id] = text
            }
        }
        return result
    }

    func save(tracks: [TrackItem], lyricsByID: [TrackItem.ID: String]) {
        for track in tracks {
            let key = Self.key(for: track)
            if let text = lyricsByID[track.id]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                entries[key] = lyricsByID[track.id]
            } else {
                entries.removeValue(forKey: key)
            }
        }
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
