//
//  TagLibService.swift
//  MediaTag
//
//  Created by Phil on 14/12/2026.
//
//  TagLibSwift-backed AudioTagService for reading and writing Vorbis/MP4
//  metadata and cover art on FLAC and M4A files.
//

import Foundation
import TagLibSwift 

// MARK: - TagLib Tag Service

struct TagLibTagService: AudioTagService {

    // MARK: - Batch Saving

    /// Stages each file in temp storage, writes updated tags there, then overwrites
    /// the target file in place via FileHandle to avoid partial corruption.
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

            let didStartAccessing = targetURL.startAccessingSecurityScopedResource()
            defer {
                if didStartAccessing {
                    targetURL.stopAccessingSecurityScopedResource()
                }
                try? FileManager.default.removeItem(at: tempURL)
            }

            try FileManager.default.copyItem(at: targetURL, to: tempURL)
            try writeTrack(track, toFileAt: tempURL)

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
    
    // MARK: - Reading Metadata

    func readMetadata(from url: URL) -> ParsedTagMetadata {
        guard let file = AudioFile(path: url.path), file.isValid else {
            return ParsedTagMetadata()
        }

        let props = file.properties // [String: [String]] (Vorbis keys are typically uppercase)

        func firstValue(_ keys: [String]) -> String? {
            for key in keys {
                if let vals = props[key], let first = TagTextHelper.nonEmptyTrimmed(vals.first) {
                    return first
                }
            }
            return nil
        }

        let title = firstValue(["TITLE"]) ?? TagTextHelper.nonEmptyTrimmed(file.tag.title)
        let artist = firstValue(["ARTIST"]) ?? TagTextHelper.nonEmptyTrimmed(file.tag.artist)
        let album = firstValue(["ALBUM"]) ?? TagTextHelper.nonEmptyTrimmed(file.tag.album)
        let albumArtist = firstValue(["ALBUMARTIST", "ALBUM ARTIST"])
        let genre = firstValue(["GENRE"]) ?? TagTextHelper.nonEmptyTrimmed(file.tag.genre)
        let year = firstValue(["DATE", "YEAR"])
        let comment = firstValue(["COMMENT", "DESCRIPTION"]) ?? TagTextHelper.nonEmptyTrimmed(file.tag.comment)

        let rawTrack = firstValue(["TRACKNUMBER", "TRACK"])
        let trackParsed = TagTextHelper.parseSlashPair(rawTrack)
        let trackTotal = Int(firstValue(["TOTALTRACKS", "TRACKTOTAL"]) ?? "") ?? trackParsed.total

        let rawDisc = firstValue(["DISCNUMBER", "DISC"])
        let discParsed = TagTextHelper.parseSlashPair(rawDisc)
        let discNumber = discParsed.number.flatMap(Int.init)
        let discTotal = Int(firstValue(["TOTALDISCS", "DISCTOTAL"]) ?? "") ?? discParsed.total

        // Extract front cover if present, falling back to first picture
        let artworkData: Data? = {
            let pics = file.pictures
            let front = pics.first(where: { $0.pictureType == .frontCover }) ?? pics.first
            return front?.data
        }()

        return ParsedTagMetadata(
            title: title,
            artist: artist,
            album: album,
            albumArtist: albumArtist,
            genre: genre,
            year: year,
            comment: comment,
            trackNumber: trackParsed.number,
            trackTotal: trackTotal,
            discNumber: discNumber,
            discTotal: discTotal,
            artworkData: artworkData
        )
    }

    // MARK: - Single-Track Writing

    /// Runs TagLib writes off the main actor via a detached task.
    func saveSingleTrack(_ track: TrackItem) async throws -> TrackItem {
        let targetTrack = track
        try await Task.detached(priority: .userInitiated) {
            try writeTrack(targetTrack, toFileAt: targetTrack.url)
        }.value

        var saved = track
        saved.isDirty = false
        return saved
    }

    nonisolated func writeTrack(_ track: TrackItem, toFileAt url: URL) throws {
        guard let file = AudioFile(path: url.path), file.isValid else {
            throw CocoaError(.fileReadCorruptFile)
        }

        var props = file.properties

        func setOrRemove(keys: [String], value: String?, skipIfVaries: Bool = true) {
            guard let cleaned = TagTextHelper.nonEmptyTrimmed(value) else {
                for key in keys { props.removeValue(forKey: key) }
                return
            }
            if skipIfVaries && cleaned == "<varies>" {
                return
            }
            // Write canonical uppercase Vorbis key and remove alternate casing variants
            let primaryKey = keys[0]
            for key in keys.dropFirst() {
                props.removeValue(forKey: key)
            }
            props[primaryKey] = [cleaned]
        }

        setOrRemove(keys: ["TITLE"], value: track.title, skipIfVaries: false)
        setOrRemove(keys: ["ARTIST"], value: track.artist, skipIfVaries: false)
        setOrRemove(keys: ["ALBUM"], value: track.album, skipIfVaries: false)
        setOrRemove(keys: ["ALBUMARTIST"], value: track.albumArtist)
        setOrRemove(keys: ["GENRE"], value: track.genre)
        setOrRemove(keys: ["COMMENT"], value: track.comment)
        setOrRemove(keys: ["DATE"], value: track.year)

        if let rawTrack = TagTextHelper.nonEmptyTrimmed(track.trackNumber), rawTrack != "<varies>" {
            let existingTotal = TagTextHelper.parseSlashPair(props["TRACKNUMBER"]?.first).total
            let formatted = TagTextHelper.formatSlashPair(number: rawTrack, total: existingTotal)
            setOrRemove(keys: ["TRACKNUMBER"], value: formatted)
        }

        if let discNum = track.discNumber {
            let existingTotal = TagTextHelper.parseSlashPair(props["DISCNUMBER"]?.first).total
            let formatted = TagTextHelper.formatSlashPair(number: String(discNum), total: existingTotal)
            setOrRemove(keys: ["DISCNUMBER"], value: formatted)
        }

        _ = file.setProperties(props)

        // Update artwork only when new artworkData is provided (preserve existing otherwise)
        if let artworkData = track.artworkData {
            var pics = file.pictures
            pics.removeAll(where: { $0.pictureType == .frontCover })
            let newPic = Picture(
                data: artworkData,
                mimeType: TagTextHelper.mimeType(for: artworkData),
                description: "",
                pictureType: .frontCover
            )
            pics.insert(newPic, at: 0)
            file.setPictures(pics)
        }
        try file.save()
    }
}
