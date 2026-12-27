//
//  ExportOptionsView.swift
//  MediaTag
//
//  Created by Phil on 17/12/2026.
//
//  Sheet for configuring CSV/HTML export options, optionally launching
//  LyricsFinderView, and saving the generated file via NSSavePanel.
//

import Foundation
import SwiftUI


import UniformTypeIdentifiers

// MARK: - Export Format

enum ExportFormat: String, CaseIterable, Identifiable {
    case csv
    case html

    var id: String { rawValue }

    var label: String {
        switch self {
        case .csv: "CSV"
        case .html: "HTML"
        }
    }

    var contentType: UTType {
        switch self {
        case .csv: .commaSeparatedText
        case .html: .html
        }
    }

    var fileExtension: String {
        rawValue
    }
}

// MARK: - Export Options Sheet

struct ExportOptionsView: View {
    let tracks: [TrackItem]
    let lyricsService: LyricsService
    
    @Environment(\.dismiss) private var dismiss
    
    @State private var format: ExportFormat = .html
    @State private var includeArtwork = true
    @State private var includeComment = true
    @State private var includeLyrics = false
    @State private var includeTracklist = false
    @State private var showingLyricsFinder = false
    @State private var lyricsByID: [TrackItem.ID: String] = [:]
    
    var body: some View {
        NavigationStack {
            Form {
                Section("Format") {
                    Picker("Export as", selection: $format) {
                        ForEach(ExportFormat.allCases, id: \.self) { fmt in
                            Text(fmt.label).tag(fmt)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                
                Section("Fields") {
                    Toggle("Include Album Artwork", isOn: $includeArtwork)
                    Toggle("Include Comments", isOn: $includeComment)
                    Toggle("Include Tracklist", isOn: $includeTracklist)
                    Toggle("Include Lyrics", isOn: $includeLyrics)
                    
                    if includeLyrics {
                        HStack {
                            let foundCount = tracks.filter { !(lyricsByID[$0.id]?.isEmpty ?? true) }.count
                            Text("\(foundCount) of \(tracks.count) tracks have lyrics ready")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Find Lyrics…") {
                                showingLyricsFinder = true
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Export Library")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Export…") {
                        runExport()
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showingLyricsFinder) {
                LyricsFinderView(
                    tracks: tracks,
                    lyricsService: lyricsService,
                    initialLyrics: lyricsByID
                ) { updatedLyrics in
                    lyricsByID = updatedLyrics
                }
            }
        }
        .frame(minWidth: 420, minHeight: 280)
    }
    
    private func runExport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.contentType]
        
        let album = AlbumExportMetadata.from(tracks: tracks)
        let artist = sanitizeFilenameComponent(album.albumArtist) ?? "Unknown Artist"
        let albumTitle = sanitizeFilenameComponent(album.title) ?? "Unknown Album"
        
        panel.nameFieldStringValue = "\(artist)-\(albumTitle)-Details"
        if let sourceDirectory = tracks.first?.url.deletingLastPathComponent() {
            panel.directoryURL = sourceDirectory
        }
        
        var options = ExportFieldOptions()
        options.includeArtwork = includeArtwork
        options.includeComment = includeComment
        options.includeLyrics = includeLyrics
        options.includeTracklist = includeTracklist
        
        guard panel.runModal() == .OK, let url = panel.url else { return }
        
        let lyrics = includeLyrics ? lyricsByID : [:]
        let output: String = switch format {
        case .csv:
            LibraryExporter.exportCSV(
                tracks: tracks,
                options: options,
                lyricsByID: lyrics
            )
        case .html:
            LibraryExporter.exportHTML(
                album: album,
                tracks: tracks,
                options: options,
                lyricsByID: lyrics
            )
        }
        
        try? output.write(to: url, atomically: true, encoding: .utf8)
    }
    
    private func sanitizeFilenameComponent(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = trimmed.components(separatedBy: invalid).joined(separator: "_")
        return cleaned.isEmpty ? nil : cleaned
    }
    
}
