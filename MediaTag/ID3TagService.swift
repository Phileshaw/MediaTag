//
//  ID3TagService.swift
//  MediaTag
//
//  Created by Phil on 28/11/2026.
//



import Foundation
import ID3TagEditor

private protocol TagBuilderCommon: AnyObject {
    @discardableResult func title(frame: ID3FrameWithStringContent) -> Self
    @discardableResult func artist(frame: ID3FrameWithStringContent) -> Self
    @discardableResult func album(frame: ID3FrameWithStringContent) -> Self
    @discardableResult func albumArtist(frame: ID3FrameWithStringContent) -> Self
    @discardableResult func genre(frame: ID3FrameGenre) -> Self
    @discardableResult func comment(language: ID3FrameContentLanguage, frame: ID3FrameWithLocalizedContent) -> Self
    @discardableResult func trackPosition(frame: ID3FramePartOfTotal) -> Self
    @discardableResult func discPosition(frame: ID3FramePartOfTotal) -> Self
    @discardableResult func attachedPicture(pictureType: ID3PictureType, frame: ID3FrameAttachedPicture) -> Self
    func build() -> ID3Tag
}

private protocol TagBuilderV2: TagBuilderCommon {
    @discardableResult func recordingYear(frame: ID3FrameWithIntegerContent) -> Self

}

private protocol TagBuilderV4: TagBuilderCommon {
    @discardableResult func recordingDateTime(frame: ID3FrameRecordingDateTime) -> Self
}

extension ID32v2TagBuilder: TagBuilderV2 {}
extension ID32v3TagBuilder: TagBuilderV2 {}
extension ID32v4TagBuilder: TagBuilderV4 {}

struct ParsedTagMetadata {
    var title: String?
    var artist: String?
    var album: String?
    var albumArtist: String?
    var genre: String?
    var year: String?
    var comment: String?
    var trackNumber: String?
    var trackTotal: Int?
    var discNumber: Int?
    var discTotal: Int?
    var artworkData: Data?
}

struct ID3TagService {
    private let editor = ID3TagEditor()

    func readMetadata(from url: URL) -> ParsedTagMetadata {
        guard let tag = try? editor.read(from: url.path) else {
            return ParsedTagMetadata()
        }

        let reader = ID3TagContentReader(id3Tag: tag)
        let artworkData = reader.attachedPictures().first?.picture

        let title = nonEmptyTrimmed(reader.title())
        let artist = nonEmptyTrimmed(reader.artist())
        let album = nonEmptyTrimmed(reader.album())
        let albumArtist = nonEmptyTrimmed(reader.albumArtist())

        let genre: String? = {
            guard let genreFrame = reader.genre() else { return nil }
            if let desc = nonEmptyTrimmed(genreFrame.description) {
                return desc
            }
            if let id = genreFrame.identifier {
                return nonEmptyTrimmed(String(describing: id))
            }
            return nil
        }()

        let year: String? = {
            if let y = reader.recordingYear() {
                return String(y)
            }
            if let y = reader.recordingDateTime()?.year {
                return String(y)
            }
            return nil
        }()

        let comments = reader.comments()
        let c = comments.first(where: { $0.language == ID3FrameContentLanguage.eng })?.content ?? comments.first?.content
        let comment = nonEmptyTrimmed(c)

        let trackPos = reader.trackPosition()
        let discPos = reader.discPosition()

        let trackNumber: String? = trackPos.flatMap { pos in
            if let raw = nonEmptyTrimmed(pos.rawValue) {
                return raw
            }
            return String(pos.position)
        }

        return ParsedTagMetadata(
            title: title,
            artist: artist,
            album: album,
            albumArtist: albumArtist,
            genre: genre,
            year: year,
            comment: comment,
            trackNumber: trackNumber,
            trackTotal: trackPos?.total,
            discNumber: discPos?.position,
            discTotal: discPos?.total,
            artworkData: artworkData
        )
    }

    

    
    nonisolated private func nonEmptyTrimmed(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
    
    struct BatchSaveResult {
        let savedIDs: Set<UUID>
        let failedCount: Int
    }
    
    func saveChanges(
        tracks: inout [TrackItem],
        onProgress: ((Int, Int, [TrackItem]) -> Void)?
    ) throws -> Int {
        let dirtyIndices = tracks.indices.filter { tracks[$0].isDirty }
        let total = dirtyIndices.count
        var completed = 1
        var savedCount = 0

        for (_, index) in dirtyIndices.enumerated() {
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

            do {
                let existingTag = try editor.read(from: targetURL.path)
                let tag = try buildUpdatedTag(from: existingTag, using: track)

                // Stage updated MP3 in local temporaryDirectory instead of on the network share
                try editor.write(tag: tag, to: targetURL.path, andSaveTo: tempURL.path)

                // Overwrite targetURL in-place without sibling temp files or rename/replace
                let updatedData = try Data(contentsOf: tempURL)
                let handle = try FileHandle(forWritingTo: targetURL)
                defer { try? handle.close() }
                try handle.truncate(atOffset: 0)
                try handle.write(contentsOf: updatedData)
                try handle.synchronize()

                tracks[index].isDirty = false
                completed += 1
                onProgress?(completed, total, tracks)
                savedCount += 1
            } catch {
                let nsError = error as NSError
                print("Write failed for \(targetURL.path): \(error) | domain=\(nsError.domain) code=\(nsError.code)")
                throw error
            }

            //onProgress?(step + 1, total)
            
        }

        return savedCount
    }

    
    /*
    func saveSingleTrack(_ track: TrackItem) async throws -> TrackItem {
        let clock = ContinuousClock()
        let totalStart = clock.now
        var stepStart = totalStart

        let targetURL = track.url
        let runID = UUID().uuidString
        let localCopyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(runID)-in-\(targetURL.lastPathComponent)")
        let stagedOutputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(runID)-out-\(targetURL.lastPathComponent)")

        let didStartAccessing = targetURL.startAccessingSecurityScopedResource()
        let deferSetupElapsed = stepStart.duration(to: clock.now)

        var deferRunElapsed: Duration = .zero
        defer {
            let cleanupStart = clock.now
            if didStartAccessing {
                targetURL.stopAccessingSecurityScopedResource()
            }
            try? FileManager.default.removeItem(at: localCopyURL)
            try? FileManager.default.removeItem(at: stagedOutputURL)
            deferRunElapsed = cleanupStart.duration(to: clock.now)
        }

        // 1. Copy source file from external drive to local temp storage
        stepStart = clock.now
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.copyItem(at: targetURL, to: localCopyURL)
        }.value
        let copyInElapsed = stepStart.duration(to: clock.now)

        // 2. Read & write tags locally
        stepStart = clock.now
        let existingTag = try editor.read(from: localCopyURL.path)
        let readElapsed = stepStart.duration(to: clock.now)

        stepStart = clock.now
        let tag = try buildUpdatedTag(from: existingTag, using: track)
        try editor.write(tag: tag, to: localCopyURL.path, andSaveTo: stagedOutputURL.path)
        let buildAndWriteTempElapsed = stepStart.duration(to: clock.now)

        // 3. Copy modified file back to targetURL
        stepStart = clock.now
        try await Task.detached(priority: .userInitiated) {
            let updatedData = try Data(contentsOf: stagedOutputURL)
            let handle = try FileHandle(forWritingTo: targetURL)
            defer { try? handle.close() }
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: updatedData)
        }.value
        let copyBackElapsed = stepStart.duration(to: clock.now)

        let totalElapsed = totalStart.duration(to: clock.now)
        let fileSizeText = (try? targetURL.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            .map { "\($0 / 1024) KB" } ?? "size unknown"

        print("""
        [MediaTag Save Exp] \(targetURL.lastPathComponent) (\(fileSizeText))
          defer setup:        \(deferSetupElapsed)
          copy from ext:      \(copyInElapsed)
          read existing tag:  \(readElapsed)
          build + write temp: \(buildAndWriteTempElapsed)
          copy back to ext:   \(copyBackElapsed)
          defer cleanup:      \(deferRunElapsed)
          TOTAL:              \(totalElapsed)
        """)

        var savedTrack = track
        savedTrack.isDirty = false
        return savedTrack
    }
    
    
    func saveSingleTrack(_ track: TrackItem) async throws -> TrackItem {
        let targetURL = track.url
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString)-\(targetURL.lastPathComponent)")

        defer {
            try? FileManager.default.removeItem(at: tempURL)
        }

        let existingTag = try editor.read(from: targetURL.path)
        let tag = try buildUpdatedTag(from: existingTag, using: track)
        try editor.write(tag: tag, to: targetURL.path, andSaveTo: tempURL.path)

        return try await Task.detached(priority: .userInitiated) {
            let updatedData = try Data(contentsOf: tempURL)
            let handle = try FileHandle(forWritingTo: targetURL)
            defer { try? handle.close() }
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: updatedData)

            var savedTrack = track
            savedTrack.isDirty = false
            return savedTrack
        }.value
    }
    */
    
    func saveSingleTrack(_ track: TrackItem) async throws -> TrackItem {
        let clock = ContinuousClock()
        let totalStart = clock.now
        var stepStart = totalStart

        let targetURL = track.url
        let runID = UUID().uuidString
        let localCopyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(runID)-in-\(targetURL.lastPathComponent)")
        let stagedOutputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(runID)-out-\(targetURL.lastPathComponent)")
        let destDir = targetURL.deletingLastPathComponent()
        //let siblingTempURL = destDir
            //.appendingPathComponent(".\(runID)-\(targetURL.lastPathComponent).tmp")

        defer {
            try? FileManager.default.removeItem(at: localCopyURL)
            try? FileManager.default.removeItem(at: stagedOutputURL)
            //try? FileManager.default.removeItem(at: siblingTempURL)
        }

        // 1. Stream source file to local temp directory
        try await Task.detached(priority: .userInitiated) {
            try await Task.detached(priority: .userInitiated) {
                try Self.streamCopy(from: targetURL, to: localCopyURL)
            }.value
        }.value
        let copyInElapsed = stepStart.duration(to: clock.now)
        stepStart = clock.now

        // 2. Read & write tags locally
        let existingTag = try editor.read(from: localCopyURL.path)
        let readElapsed = stepStart.duration(to: clock.now)
        stepStart = clock.now

        let tag = try buildUpdatedTag(from: existingTag, using: track)
        try editor.write(tag: tag, to: localCopyURL.path, andSaveTo: stagedOutputURL.path)
        let buildAndWriteTempElapsed = stepStart.duration(to: clock.now)
        stepStart = clock.now

       
        // 3. Stream updated file back to targetURL
        try await Task.detached(priority: .userInitiated) {
            let reader = try FileHandle(forReadingFrom: stagedOutputURL)
            defer { try? reader.close() }

            let writer = try FileHandle(forWritingTo: targetURL)
            defer { try? writer.close() }

            try writer.truncate(atOffset: 0)

            let chunkSize = 256 * 1024
            while true {
                let chunk = try reader.read(upToCount: chunkSize) ?? Data()
                if chunk.isEmpty { break }
                try writer.write(contentsOf: chunk)
            }
        }.value
        let copyBackElapsed = stepStart.duration(to: clock.now)

        let totalElapsed = totalStart.duration(to: clock.now)
        let fileSizeText = (try? targetURL.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            .map { "\($0 / 1024) KB" } ?? "size unknown"

        print("""
        [MediaTag Save Stream+Replace] \(targetURL.lastPathComponent) (\(fileSizeText))
          copy from ext:      \(copyInElapsed)
          read existing tag:  \(readElapsed)
          build + write temp: \(buildAndWriteTempElapsed)
          stage + replace:    \(copyBackElapsed)
          TOTAL:              \(totalElapsed)
        """)

        var savedTrack = track
        savedTrack.isDirty = false
        return savedTrack
    }

    nonisolated static func streamCopy(
        from sourceURL: URL,
        to destinationURL: URL,
        chunkSize: Int = 256 * 1024
    ) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        fileManager.createFile(atPath: destinationURL.path, contents: nil)

        let reader = try FileHandle(forReadingFrom: sourceURL)
        defer { try? reader.close() }

        let writer = try FileHandle(forWritingTo: destinationURL)
        defer { try? writer.close() }

        while true {
            let chunk = try reader.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }
            try writer.write(contentsOf: chunk)
        }
    }
    
    
    nonisolated private func buildUpdatedTag(from existing: ID3Tag?, using track: TrackItem) throws -> ID3Tag {
        switch existing?.properties.version {
        case .version2:
            let builder = ID32v2TagBuilder()
            configureV2(builder, existing: existing, track: track)
            return builder.build()
        case .version4:
            let builder = ID32v4TagBuilder()
            configureV4(builder, existing: existing, track: track)
            return builder.build()
        case .version3, .none:
            let builder = ID32v3TagBuilder()
            configureV3(builder, existing: existing, track: track)
            return builder.build()
        }
    }

    nonisolated private func configureV2(_ builder: ID32v2TagBuilder, existing: ID3Tag?, track: TrackItem) {
        applyCommonFrames(
            track: track,
            existing: existing,
            setTitle: { _ = builder.title(frame: $0) },
            setArtist: { _ = builder.artist(frame: $0) },
            setAlbum: { _ = builder.album(frame: $0) },
            setAlbumArtist: { _ = builder.albumArtist(frame: $0) },
            setGenre: { _ = builder.genre(frame: $0) },
            setComment: { _ = builder.comment(language: .eng, frame: $0) },
            setArtwork: { _ = builder.attachedPicture(pictureType: $0, frame: $1) }
        )

        if let existing,
           let yearFrame = existing.frames[.recordingYear] as? ID3FrameWithIntegerContent {
            _ = builder.recordingYear(frame: yearFrame)
        }

        if let rawTrack = nonEmptyTrimmed(track.trackNumber) {
            let existingTotal = (existing?.frames[.trackPosition] as? ID3FramePartOfTotal)?.total
            let numericPart = Int(rawTrack) ?? 0
            let frame = ID3FramePartOfTotal(
                part: numericPart,
                total: existingTotal,
                rawValue: rawTrack
            )
            _ = builder.trackPosition(frame: frame)
        }

        if let discNumber = track.discNumber {
            let existingTotal = (existing?.frames[.discPosition] as? ID3FramePartOfTotal)?.total
            _ = builder.discPosition(frame: ID3FramePartOfTotal(part: discNumber, total: existingTotal))
        }
        
        if let yearStr = nonEmptyTrimmed(track.year), let yearInt = Int(yearStr) {
            _ = builder.recordingYear(frame: ID3FrameWithIntegerContent(value: yearInt))
        }
    }
    
    nonisolated private func configureV3(_ builder: ID32v3TagBuilder, existing: ID3Tag?, track: TrackItem) {
        applyCommonFrames(
            track: track,
            existing: existing,
            setTitle: { _ = builder.title(frame: $0) },
            setArtist: { _ = builder.artist(frame: $0) },
            setAlbum: { _ = builder.album(frame: $0) },
            setAlbumArtist: { _ = builder.albumArtist(frame: $0) },
            setGenre: { _ = builder.genre(frame: $0) },
            setComment: { _ = builder.comment(language: .eng, frame: $0) },
            setArtwork: { _ = builder.attachedPicture(pictureType: $0, frame: $1) }
        )

        if let existing,
           let yearFrame = existing.frames[.recordingYear] as? ID3FrameWithIntegerContent {
            _ = builder.recordingYear(frame: yearFrame)
        }

        if let rawTrack = nonEmptyTrimmed(track.trackNumber) {
            let existingTotal = (existing?.frames[.trackPosition] as? ID3FramePartOfTotal)?.total
            let numericPart = Int(rawTrack) ?? 0
            let frame = ID3FramePartOfTotal(
                part: numericPart,
                total: existingTotal,
                rawValue: rawTrack
            )
            _ = builder.trackPosition(frame: frame)
        }

        if let discNumber = track.discNumber {
            let existingTotal = (existing?.frames[.discPosition] as? ID3FramePartOfTotal)?.total
            _ = builder.discPosition(frame: ID3FramePartOfTotal(part: discNumber, total: existingTotal))
        }
        
        if let yearStr = nonEmptyTrimmed(track.year), let yearInt = Int(yearStr) {
            _ = builder.recordingYear(frame: ID3FrameWithIntegerContent(value: yearInt))
        }
    }
    
    nonisolated private func configureV4(_ builder: ID32v4TagBuilder, existing: ID3Tag?, track: TrackItem) {
        applyCommonFrames(
            track: track,
            existing: existing,
            setTitle: { _ = builder.title(frame: $0) },
            setArtist: { _ = builder.artist(frame: $0) },
            setAlbum: { _ = builder.album(frame: $0) },
            setAlbumArtist: { _ = builder.albumArtist(frame: $0) },
            setGenre: { _ = builder.genre(frame: $0) },
            setComment: { _ = builder.comment(language: .eng, frame: $0) },
            setArtwork: { _ = builder.attachedPicture(pictureType: $0, frame: $1) }
        )

        if let rawTrack = nonEmptyTrimmed(track.trackNumber) {
            let existingTotal = (existing?.frames[.trackPosition] as? ID3FramePartOfTotal)?.total
            let numericPart = Int(rawTrack) ?? 0
            let frame = ID3FramePartOfTotal(
                part: numericPart,
                total: existingTotal,
                rawValue: rawTrack
            )
            _ = builder.trackPosition(frame: frame)
        }

        if let discNumber = track.discNumber {
            let existingTotal = (existing?.frames[.discPosition] as? ID3FramePartOfTotal)?.total
            _ = builder.discPosition(frame: ID3FramePartOfTotal(part: discNumber, total: existingTotal))
        }
        
        if let yearStr = nonEmptyTrimmed(track.year),
           yearStr != "<varies>" {
            let parts = yearStr.split(separator: "-")
            let yearInt = parts.first.flatMap { Int($0) } ?? Int(yearStr)
            let monthInt = parts.count > 1 ? Int(parts[1]) : nil
            let dayInt = parts.count > 2 ? Int(parts[2]) : nil

            if let yearInt {
                let recordingDate = RecordingDate(
                    day: dayInt,
                    month: monthInt,
                    year: yearInt
                )
                let dateTime = RecordingDateTime(date: recordingDate, time: nil)
                _ = builder.recordingDateTime(frame: ID3FrameRecordingDateTime(recordingDateTime: dateTime))
            }
        }
    }
    
    nonisolated private func applyCommonFrames(
        track: TrackItem,
        existing: ID3Tag?,
        setTitle: (ID3FrameWithStringContent) -> Void,
        setArtist: (ID3FrameWithStringContent) -> Void,
        setAlbum: (ID3FrameWithStringContent) -> Void,
        setAlbumArtist: ((ID3FrameWithStringContent) -> Void)? = nil,
        setGenre: (ID3FrameGenre) -> Void,
        setComment: ((ID3FrameWithLocalizedContent) -> Void)? = nil,
        setArtwork: (ID3PictureType, ID3FrameAttachedPicture) -> Void
    ) {
        
        if let artworkData = track.artworkData {
            let artworkFrame = ID3FrameAttachedPicture(
                picture: artworkData,
                type: .frontCover,
                format: .jpeg
            )
            setArtwork(.frontCover, artworkFrame)
        } else if let existing,
                  let artworkFrame = existing.frames[.attachedPicture(.frontCover)] as? ID3FrameAttachedPicture {
            setArtwork(.frontCover, artworkFrame)
        }

        if let title = nonEmptyTrimmed(track.title) {
            setTitle(ID3FrameWithStringContent(content: title))
        }
        if let artist = nonEmptyTrimmed(track.artist) {
            setArtist(ID3FrameWithStringContent(content: artist))
        }
        if let album = nonEmptyTrimmed(track.album) {
            setAlbum(ID3FrameWithStringContent(content: album))
        }
        if let albumArtistText = nonEmptyTrimmed(track.albumArtist),
           albumArtistText != "<varies>" {
            setAlbumArtist?(ID3FrameWithStringContent(content: albumArtistText))
        }
        if let genreText = nonEmptyTrimmed(track.genre),
           genreText != "<varies>" {
            setGenre(ID3FrameGenre(genre: nil, description: genreText))
        }
        if let commentText = nonEmptyTrimmed(track.comment),
           commentText != "<varies>" {
            let existingComment = existing?.frames[.comment(.eng)] as? ID3FrameWithLocalizedContent
            let contentDescription = existingComment?.contentDescription ?? ""
            let commentFrame = ID3FrameWithLocalizedContent(
                language: .eng,
                contentDescription: contentDescription,
                content: commentText
            )
            setComment?(commentFrame)
        }
    }
    

    
}
