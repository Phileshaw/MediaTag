//
//  LibaryExporter.swift
//  MediaTag
//
//  Created by Phil on 17/12/2026.
//
//  Formats tracklists and optional album headers, artwork, and lyrics as CSV
//  or print-friendly self-contained HTML with proper escaping.
//

import Foundation

// MARK: - Export Models

struct AlbumExportMetadata: Sendable {
    var title: String?
    var albumArtist: String?
    var year: String?
    var genre: String?
    var comment: String?
    var artworkData: Data?
    var artworkMIMEType: String = "image/jpeg"
}

extension AlbumExportMetadata {
    static func from(tracks: [TrackItem]) -> AlbumExportMetadata {
        let firstWithArt = tracks.first(where: { ($0.artworkData?.isEmpty) == false })
        return AlbumExportMetadata(
            title: tracks.compactMap(\.album).first(where: { !$0.isEmpty }),
            albumArtist: tracks.compactMap(\.albumArtist).first(where: { !$0.isEmpty })
                ?? tracks.compactMap(\.artist).first(where: { !$0.isEmpty }),
            year: tracks.compactMap(\.year).first(where: { !$0.isEmpty }),
            genre: tracks.compactMap(\.genre).first(where: { !$0.isEmpty }),
            comment: tracks.compactMap(\.comment).first(where: { !$0.isEmpty }),
            artworkData: firstWithArt?.artworkData
        )
    }
}

struct ExportFieldOptions: Sendable {
    var includeAlbumArtist = true
    var includeYear = true
    var includeGenre = true
    var includeComment = true
    var includeArtwork = true
    var includeDuration = true
    var includeLyrics = true
    var includeTracklist = true
}


// MARK: - CSV & HTML Formatters

enum LibraryExporter {
    
    static func exportCSV(
        tracks: [TrackItem],
        options: ExportFieldOptions,
        lyricsByID: [TrackItem.ID: String]
    ) -> String {

      
        if options.includeTracklist{
            var headers = ["Track", "Title", "Artist", "Album", "Duration"]
            if options.includeAlbumArtist { headers.append("Album Artist") }
            if options.includeYear { headers.append("Year") }
            if options.includeGenre { headers.append("Genre") }
            if options.includeComment { headers.append("Comment") }
            if options.includeLyrics { headers.append("Lyrics") }

            var rows = [headers.map(csvEscape).joined(separator: ",")]
            for (index, track) in tracks.enumerated() {
                var cols = [
                    track.trackNumber == nil ? "\(index + 1)" : track.formattedTrackNumber,
                    track.title ?? "",
                    track.artist ?? "",
                    track.album ?? "",
                    formatDuration(track.durationSeconds)
                ]
                if options.includeAlbumArtist { cols.append(track.albumArtist ?? "") }
                if options.includeYear { cols.append(track.year ?? "") }
                if options.includeGenre { cols.append(track.genre ?? "") }
                if options.includeComment { cols.append(track.comment ?? "") }
                if options.includeLyrics { cols.append(lyricsByID[track.id] ?? "") }
                
                rows.append(cols.map(csvEscape).joined(separator: ","))
            }
            return rows.joined(separator: "\n")
        } else {
            var headers = ["Artist", "Album"]
            if options.includeAlbumArtist { headers.append("Album Artist") }
            if options.includeYear { headers.append("Year") }
            if options.includeGenre { headers.append("Genre") }
            if options.includeComment { headers.append("Comment") }
            

            var rows = [headers.map(csvEscape).joined(separator: ",")]
            
            var cols = [
                tracks.first?.artist ?? "",
                tracks.first?.album ?? ""
                
            ]
            if options.includeAlbumArtist { cols.append(tracks.first?.albumArtist ?? "") }
            if options.includeYear { cols.append(tracks.first?.year ?? "") }
            if options.includeGenre { cols.append(tracks.first?.genre ?? "") }
            if options.includeComment { cols.append(tracks.first?.comment ?? "") }
            
            rows.append(cols.map(csvEscape).joined(separator: ","))
            return rows.joined(separator: "\n")
            
        }

        
    }

    @MainActor
    static func exportHTML(
        album: AlbumExportMetadata,
        tracks: [TrackItem],
        options: ExportFieldOptions,
        lyricsByID: [TrackItem.ID: String]
    ) -> String {
        let pageTitle = album.title ?? tracks.first?.album ?? "MediaTag Export"
        let effectiveAlbumArtist = album.albumArtist?.trimmingCharacters(in: .whitespacesAndNewlines)
        
        var headerMeta: [String] = []
        if options.includeAlbumArtist, let artist = effectiveAlbumArtist, !artist.isEmpty {
            headerMeta.append("<strong>Album Artist:</strong> \(htmlEscape(artist))")
        }
        if options.includeYear, let year = album.year, !year.isEmpty {
            headerMeta.append("<strong>Year:</strong> \(htmlEscape(year))")
        }
        if options.includeGenre, let genre = album.genre, !genre.isEmpty {
            headerMeta.append("<strong>Genre:</strong> \(htmlEscape(genre))")
        }
        
        var html = """
            <!DOCTYPE html>
            <html lang="en">
            <head>
              <meta charset="utf-8">
              <title>\(htmlEscape(pageTitle))</title>
              <style>
                body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; max-width: 840px; margin: 2rem auto; padding: 0 1rem; color: #1d1d1f; line-height: 1.5; }
                .album-header { display: flex; gap: 1.5rem; align-items: flex-start; margin-bottom: 2rem; }
                .album-cover { width: 180px; height: 180px; object-fit: cover; border-radius: 8px; flex-shrink: 0; }
                .album-meta { color: #444; font-size: 0.95rem; margin: 0.4rem 0; }
                .album-comment { color: #555; font-size: 0.9rem; margin-top: 0.6rem; }
                .track { border-top: 1px solid #ddd; padding: 1.1rem 0; }
                .track-head { display: flex; justify-content: space-between; gap: 1rem; align-items: baseline; }
                .track-meta { color: #555; font-size: 0.9rem; margin-top: 0.25rem; }
                pre { white-space: pre-wrap; font-family: inherit; margin: 0.75rem 0 0; }
                @media print {
                  body { max-width: none; margin: 0; padding: 0.5rem; }
                  .track { break-inside: avoid; }
                }
              </style>
            </head>
            <body>
              <header class="album-header">
            """
        
        if options.includeArtwork, let data = album.artworkData, !data.isEmpty {
            let base64 = data.base64EncodedString()
            html += "    <img class=\"album-cover\" src=\"data:\(album.artworkMIMEType);base64,\(base64)\" alt=\"Album Artwork\">\n"
        }
        
        html += "    <div>\n      <h1>\(htmlEscape(pageTitle))</h1>\n"
        if !headerMeta.isEmpty {
            html += "      <div class=\"album-meta\">\(headerMeta.joined(separator: " • "))</div>\n"
        }
        if options.includeComment, let comment = album.comment, !comment.isEmpty {
            html += "      <div class=\"album-comment\">\(htmlEscape(comment))</div>\n"
        }
        html += "    </div>\n  </header>\n"
        if options.includeTracklist{
            for (index, track) in tracks.enumerated() {
                let num = track.trackNumber ?? "\(index + 1)"
                let title = track.title ?? track.fileName ?? "Untitled"
                let durationText = options.includeDuration ? formatDuration(track.durationSeconds) : ""
                
                let trackArtist = track.artist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let differsFromAlbumArtist: Bool = {
                    guard !trackArtist.isEmpty else { return false }
                    guard let albumArtist = effectiveAlbumArtist, !albumArtist.isEmpty else { return true }
                    return trackArtist.caseInsensitiveCompare(albumArtist) != .orderedSame
                }()
                
                html += "  <section class=\"track\">\n    <div class=\"track-head\">\n"
                html += "      <h2>\(htmlEscape(num)). \(htmlEscape(title))</h2>\n"
                if !durationText.isEmpty {
                    html += "      <span>\(htmlEscape(durationText))</span>\n"
                }
                html += "    </div>\n"
                
                if differsFromAlbumArtist {
                    html += "    <div class=\"track-meta\">Artist: \(htmlEscape(trackArtist))</div>\n"
                }
                
                if options.includeLyrics, let lyrics = lyricsByID[track.id], !lyrics.isEmpty {
                    html += "    <pre>\(htmlEscape(lyrics))</pre>\n"
                }
                
                html += "  </section>\n"
            }
        }
        
        html += "</body>\n</html>"
        return html
    }

    nonisolated private static func htmlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    nonisolated private static func formatDuration(_ seconds: Int?) -> String {
        guard let seconds, seconds > 0 else { return "" }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
    
    
    private nonisolated static func csvEscape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }
}
