//
//  LyricsFinderView.swift
//  MediaTag
//
//  Created by Phil on 17/12/2026.
//
//  Sheet for fetching lyrics from LRCLIB across the export tracklist and
//  reviewing or manually editing each track's text before returning to Export.
//
import Foundation
import SwiftUI

// MARK: - Lyrics Finder Sheet

private enum TrackLyricsStatus {
    case pending
    case found
    case instrumental
    case notFound
}
struct LyricsFinderView: View {
    let tracks: [TrackItem]
    let lyricsService: LyricsService
    let onExport: ([TrackItem.ID: String]) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var lyricsByID: [TrackItem.ID: String] = [:]
    @State private var selectedTrackID: TrackItem.ID?
    @State private var isFetching = false
    @State private var fetchedCount = 0
    @State private var didInitialFetch = false
    
    init(
        tracks: [TrackItem],
        lyricsService: LyricsService,
        initialLyrics: [TrackItem.ID: String] = [:],
        onExport: @escaping ([TrackItem.ID: String]) -> Void
    ) {
        self.tracks = tracks
        self.lyricsService = lyricsService
        self.onExport = onExport
        _lyricsByID = State(initialValue: initialLyrics)
    }
    
    

    
    var body: some View {
        NavigationStack {
            HSplitView {
                List(tracks, selection: $selectedTrackID) { track in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(track.title ?? track.fileName ?? "Untitled")
                                .lineLimit(1)
                            Text(track.artist ?? "Unknown Artist")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        let hasLyrics = !(lyricsByID[track.id]?.isEmpty ?? true)
                        Image(systemName: hasLyrics ? "checkmark.circle.fill" : "minus.circle")
                            .foregroundStyle(hasLyrics ? .green : .secondary)
                    }
                    .tag(track.id)
                }
                .frame(minWidth: 220, idealWidth: 250)

                VStack(alignment: .leading, spacing: 8) {
                    if let id = selectedTrackID {
                        Text("Lyrics")
                            .font(.headline)
                        TextEditor(text: binding(for: id))
                            .font(.body.monospaced())
                            .frame(minHeight: 260)
                    } else {
                        ContentUnavailableView(
                            "Select a Track",
                            systemImage: "text.quote",
                            description: Text("Choose a track on the left to view or edit its lyrics.")
                        )
                    }
                }
                .padding()
                .frame(minWidth: 360, idealWidth: 440)
            }
            .navigationTitle("Lyrics Finder")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .automatic) {
                    if isFetching {
                        ProgressView("Fetching \(fetchedCount)/\(tracks.count)…")
                    } else {
                        Button("Fetch Missing") {
                            Task { await fetchLyrics(onlyMissing: true) }
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use Lyrics…") {
                        onExport(lyricsByID)
                        dismiss()
                    }
                    .disabled(isFetching)
                }
            }
            .task {
                guard !didInitialFetch else { return }
                didInitialFetch = true
                await fetchLyrics(onlyMissing: true)
            }
        }
        .frame(minWidth: 680, minHeight: 420)
    }

    private func binding(for id: TrackItem.ID) -> Binding<String> {
        Binding(
            get: { lyricsByID[id, default: ""] },
            set: { lyricsByID[id] = $0 }
        )
    }

    @State private var statusByID: [TrackItem.ID: TrackLyricsStatus] = [:]

    private func fetchLyrics(onlyMissing: Bool) async {
        isFetching = true
        fetchedCount = 0
        defer { isFetching = false }

        for track in tracks {
            if Task.isCancelled { break }

            let existing = lyricsByID[track.id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if onlyMissing && !existing.isEmpty {
                fetchedCount += 1
                continue
            }

            let outcome = await lyricsService.fetchLyrics(
                title: track.title,
                artist: track.artist,
                album: track.album,
                durationSeconds: track.durationSeconds
            )

            switch outcome {
            case .found(let text):
                lyricsByID[track.id] = text
                statusByID[track.id] = .found
            case .instrumental:
                if lyricsByID[track.id] == nil {
                    lyricsByID[track.id] = "[Instrumental]"
                }
                statusByID[track.id] = .instrumental
            case .notFound:
                statusByID[track.id] = .notFound
            }

            fetchedCount += 1
        }
    }
}
