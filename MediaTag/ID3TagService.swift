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

    

    
    private func nonEmptyTrimmed(_ value: String?) -> String? {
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
        onProgress: ((Int, Int) -> Void)? = nil
    ) throws -> Int {
        let dirtyIndices = tracks.indices.filter { tracks[$0].isDirty }
        let total = dirtyIndices.count
        var savedCount = 0

        for (step, index) in dirtyIndices.enumerated() {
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
                let tag = buildUpdatedTag(from: existingTag, using: track)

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
                savedCount += 1
            } catch {
                let nsError = error as NSError
                print("Write failed for \(targetURL.path): \(error) | domain=\(nsError.domain) code=\(nsError.code)")
                throw error
            }

            onProgress?(step + 1, total)
        }

        return savedCount
    }

    private func buildUpdatedTag(from existing: ID3Tag?, using track: TrackItem) -> ID3Tag {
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

    private func configureV2(_ builder: ID32v2TagBuilder, existing: ID3Tag?, track: TrackItem) {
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
    
    private func configureV3(_ builder: ID32v3TagBuilder, existing: ID3Tag?, track: TrackItem) {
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
    
    private func configureV4(_ builder: ID32v4TagBuilder, existing: ID3Tag?, track: TrackItem) {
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
    
    private func applyCommonFrames(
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
        if let existing,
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
    

    
    /*
    private func readRawTRCK(from url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        guard let header = try? handle.read(upToCount: 10), header.count == 10 else { return nil }
        let bytes = [UInt8](header)

        // Verify "ID3" header and v2.3 / v2.4 major version
        guard bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33 else { return nil }
        let majorVersion = bytes[3]
        guard majorVersion == 3 || majorVersion == 4 else { return nil }

        let tagSize = decodeSyncsafeInt(bytes[6], bytes[7], bytes[8], bytes[9])
        guard tagSize > 0, let tagData = try? handle.read(upToCount: tagSize), tagData.count == tagSize else {
            return nil
        }

        var offset = 0
        while offset + 10 <= tagData.count {
            let frameIDBytes = tagData[offset..<(offset + 4)]
            // Stop at padding (all-zero frame ID)
            if frameIDBytes.allSatisfy({ $0 == 0 }) { break }

            let s0 = tagData[offset + 4]
            let s1 = tagData[offset + 5]
            let s2 = tagData[offset + 6]
            let s3 = tagData[offset + 7]
            let frameSize = (majorVersion == 4)
                ? decodeSyncsafeInt(s0, s1, s2, s3)
                : decodeBigEndianUInt32(s0, s1, s2, s3)

            let bodyStart = offset + 10
            let bodyEnd = bodyStart + frameSize
            guard frameSize > 0, bodyEnd <= tagData.count else { break }

            if String(bytes: frameIDBytes, encoding: .isoLatin1) == "TRCK" {
                let body = tagData[bodyStart..<bodyEnd]
                return decodeID3TextFrameBody(body)
            }

            offset = bodyEnd
        }

        return nil
    }
    
    private func writeRawTRCK(_ value: String, to fileURL: URL) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let fileData = try Data(contentsOf: fileURL)
        guard fileData.count >= 10,
              fileData[0] == 0x49, fileData[1] == 0x44, fileData[2] == 0x33 else {
            return
        }

        let majorVersion = fileData[3]
        guard majorVersion == 3 || majorVersion == 4 else { return }

        let flags = fileData[5]
        let oldTagSize = decodeSyncsafeInt(fileData[6], fileData[7], fileData[8], fileData[9])
        let tagStart = 10
        let tagEnd = min(tagStart + oldTagSize, fileData.count)
        guard tagEnd > tagStart else { return }

        let framePayload = encodeID3TextFrameBody(trimmed, majorVersion: majorVersion)
        let newFrame = buildID3v2Frame(
            id: "TRCK",
            payload: framePayload,
            majorVersion: majorVersion
        )

        // Walk existing frames and find end of last non-zero frame
        var offset = tagStart
        var existingTRCKRange: Range<Int>?
        var lastFrameEnd = tagStart

        while offset + 10 <= tagEnd {
            let idSlice = fileData[offset..<(offset + 4)]
            if idSlice.allSatisfy({ $0 == 0 }) { break }

            let frameSize = (majorVersion == 4)
                ? decodeSyncsafeInt(fileData[offset + 4], fileData[offset + 5], fileData[offset + 6], fileData[offset + 7])
                : decodeBigEndianUInt32(fileData[offset + 4], fileData[offset + 5], fileData[offset + 6], fileData[offset + 7])

            let bodyStart = offset + 10
            let bodyEnd = bodyStart + frameSize
            guard frameSize >= 0, bodyEnd <= tagEnd else { break }

            if String(bytes: idSlice, encoding: .isoLatin1) == "TRCK" {
                existingTRCKRange = offset..<bodyEnd
            }

            lastFrameEnd = bodyEnd
            offset = bodyEnd
        }

        var updated = Data()

        if let trckRange = existingTRCKRange {
            let delta = newFrame.count - trckRange.count
            let availablePadding = tagEnd - lastFrameEnd

            if delta <= availablePadding {
                // Fits within existing tag block + trailing padding
                updated.append(fileData[0..<10])
                updated.append(fileData[10..<trckRange.lowerBound])
                updated.append(newFrame)
                updated.append(fileData[trckRange.upperBound..<tagEnd])
                let remainingPadding = max(0, availablePadding - delta)
                updated.append(Data(repeating: 0x00, count: remainingPadding))
                updated.append(fileData[tagEnd..<fileData.count])
            } else {
                // Need to grow the tag block
                let extraNeeded = delta - availablePadding
                let newTagSize = oldTagSize + extraNeeded
                let syncBytes = encodeSyncsafeInt(newTagSize)

                updated.append(contentsOf: [0x49, 0x44, 0x33, majorVersion, fileData[4], flags])
                updated.append(contentsOf: syncBytes)
                updated.append(fileData[10..<trckRange.lowerBound])
                updated.append(newFrame)
                updated.append(fileData[trckRange.upperBound..<lastFrameEnd])
                updated.append(fileData[lastFrameEnd..<fileData.count])
            }
        } else {
            let availablePadding = tagEnd - lastFrameEnd
            if newFrame.count <= availablePadding {
                updated.append(fileData[0..<10])
                updated.append(fileData[10..<lastFrameEnd])
                updated.append(newFrame)
                let remainingPadding = availablePadding - newFrame.count
                updated.append(Data(repeating: 0x00, count: remainingPadding))
                updated.append(fileData[tagEnd..<fileData.count])
            } else {
                let extraNeeded = newFrame.count - availablePadding
                let newTagSize = oldTagSize + extraNeeded
                let syncBytes = encodeSyncsafeInt(newTagSize)

                updated.append(contentsOf: [0x49, 0x44, 0x33, majorVersion, fileData[4], flags])
                updated.append(contentsOf: syncBytes)
                updated.append(fileData[10..<lastFrameEnd])
                updated.append(newFrame)
                updated.append(fileData[lastFrameEnd..<fileData.count])
            }
        }

        try updated.write(to: fileURL, options: .atomic)
    }
    
    private func decodeID3TextFrameBody(_ body: Data.SubSequence) -> String? {
        guard let encodingByte = body.first else { return nil }
        let textBytes = Data(body.dropFirst())
        guard !textBytes.isEmpty else { return nil }

        let decoded: String?
        switch encodingByte {
        case 0x00: // ISO-8859-1
            decoded = String(data: textBytes, encoding: .isoLatin1)
        case 0x01: // UTF-16 with BOM
            decoded = String(data: textBytes, encoding: .utf16)
        case 0x02: // UTF-16BE without BOM
            decoded = String(data: textBytes, encoding: .utf16BigEndian)
        case 0x03: // UTF-8
            decoded = String(data: textBytes, encoding: .utf8)
        default:
            decoded = String(data: textBytes, encoding: .utf8) ?? String(data: textBytes, encoding: .isoLatin1)
        }

        let cleaned = decoded?.trimmingCharacters(in: CharacterSet(charactersIn: "\0 \t\r\n"))
        return (cleaned?.isEmpty == false) ? cleaned : nil
    }

    private func encodeID3TextFrameBody(_ string: String, majorVersion: UInt8) -> Data {
        if majorVersion == 4 {
            // ID3v2.4 supports UTF-8 directly (0x03)
            var data = Data([0x03])
            if let utf8 = string.data(using: .utf8) {
                data.append(utf8)
            }
            return data
        } else {
            // ID3v2.3: use ISO-8859-1 (0x00) for ASCII, UTF-16 with BOM (0x01) otherwise
            if let latin1 = string.data(using: .isoLatin1) {
                var data = Data([0x00])
                data.append(latin1)
                return data
            } else {
                var data = Data([0x01])
                if let utf16 = string.data(using: .utf16) {
                    data.append(utf16)
                }
                return data
            }
        }
    }

    private func buildID3v2Frame(id: String, payload: Data, majorVersion: UInt8) -> Data {
        var frame = Data()
        let idData = id.data(using: .isoLatin1) ?? Data()
        frame.append(idData.prefix(4))

        let size = payload.count
        if majorVersion == 4 {
            frame.append(contentsOf: encodeSyncsafeInt(size))
        } else {
            frame.append(UInt8((size >> 24) & 0xFF))
            frame.append(UInt8((size >> 16) & 0xFF))
            frame.append(UInt8((size >> 8) & 0xFF))
            frame.append(UInt8(size & 0xFF))
        }

        // 2 flag bytes (0x00, 0x00)
        frame.append(contentsOf: [0x00, 0x00])
        frame.append(payload)
        return frame
    }

    private func decodeSyncsafeInt(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, _ b3: UInt8) -> Int {
        Int(b0 & 0x7F) << 21
        | Int(b1 & 0x7F) << 14
        | Int(b2 & 0x7F) << 7
        | Int(b3 & 0x7F)
    }

    private func encodeSyncsafeInt(_ value: Int) -> [UInt8] {
        [
            UInt8((value >> 21) & 0x7F),
            UInt8((value >> 14) & 0x7F),
            UInt8((value >> 7) & 0x7F),
            UInt8(value & 0x7F)
        ]
    }

    private func decodeBigEndianUInt32(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, _ b3: UInt8) -> Int {
        (Int(b0) << 24) | (Int(b1) << 16) | (Int(b2) << 8) | Int(b3)
    }
    */
    
}
