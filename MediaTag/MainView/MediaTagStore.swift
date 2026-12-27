//
//  RoutingService.swift
//  MediaTag
//
//  Created by Phil on 14/12/2026.
//
//  Format-routing facade that dispatches metadata reads and tag writes to
//  ID3TagService (MP3) or TagLibTagService (FLAC, M4A).
//

import Foundation

// MARK: - Tag Service Router

final class MediaTagStore {
    private let mp3Service: ID3TagService
    private let flacService: TagLibTagService
    private let m4aService: TagLibTagService

    init(
        mp3Service: ID3TagService = ID3TagService(),
        flacService: TagLibTagService = TagLibTagService(),
        m4aService: TagLibTagService = TagLibTagService()
    ) {
        self.mp3Service = mp3Service
        self.flacService = flacService
        self.m4aService = m4aService
        
    }

    // MARK: - Routing

    /// Selects the tag service matching the file's extension.
    func service(for url: URL) throws -> AudioTagService {
        switch url.pathExtension.lowercased() {
        case "mp3":
            return mp3Service
        case "flac":
            return flacService
        case "m4a":
            return m4aService
        default:
            throw CocoaError(.fileReadUnsupportedScheme)
        }
    }

    // MARK: - Reading

    func readMetadata(from url: URL) -> ParsedTagMetadata {
        switch url.pathExtension.lowercased() {
        case "mp3":
            return mp3Service.readMetadata(from: url)
        case "flac":
            return flacService.readMetadata(from: url)
        case "m4a":
            return m4aService.readMetadata(from: url)
        default:
            return ParsedTagMetadata()
        }
    }

    // MARK: - Saving

    /// Writes a single track asynchronously via its format-specific service (used by ContentView.performSave).
    func saveSingleTrack(_ track: TrackItem) async throws -> TrackItem {
        try await service(for: track.url).saveSingleTrack(track)
    }

    /// Batch-saves dirty tracks via copy -> write temp -> overwrite-in-place so
    /// partial library write errors cannot corrupt the original file.
    func saveChanges(
        tracks: inout [TrackItem],
        onProgress: ((Int, Int, [TrackItem]) -> Void)?
    ) throws -> Int {
        let dirtyIndices = tracks.indices.filter { tracks[$0].isDirty }
        let total = dirtyIndices.count
        var completed = 0
        var savedCount = 0

        for index in dirtyIndices {
            let track = tracks[index]
            let targetURL = track.url
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(UUID().uuidString)-\(targetURL.lastPathComponent)")

            // Preserve security-scoped access and always clean up the scratch file.
            let didStartAccessing = targetURL.startAccessingSecurityScopedResource()
            defer {
                if didStartAccessing {
                    targetURL.stopAccessingSecurityScopedResource()
                }
                try? FileManager.default.removeItem(at: tempURL)
            }

            // Copy original to temp file, let format service write into tempURL, then overwrite targetURL
            try FileManager.default.copyItem(at: targetURL, to: tempURL)

            var tempTrack = track
            tempTrack.url = tempURL

            switch targetURL.pathExtension.lowercased() {
            case "mp3":
                var single = [tempTrack]
                _ = try mp3Service.saveChanges(tracks: &single, onProgress: nil)
            case "flac":
                try flacService.writeTrack(tempTrack, toFileAt: tempURL)
            case "m4a":
                try m4aService.writeTrack(tempTrack, toFileAt: tempURL)
            default:
                throw CocoaError(.fileReadUnsupportedScheme)
            }

            let updatedData = try Data(contentsOf: tempURL)
            let handle = try FileHandle(forWritingTo: targetURL)
            defer { try? handle.close() }
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: updatedData)
            try handle.synchronize()

            tracks[index].isDirty = false
            completed += 1
            savedCount += 1
            onProgress?(completed, total, tracks)
        }

        return savedCount
    }
}
