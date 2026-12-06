//
//  InspectorPane.swift
//  MediaTag
//
//  Created by Phil on 30/11/2026.
//

import SwiftUI

enum EditableTrackField: Hashable {
    case title, artist, album, discNumber, trackNumber, albumArtist, genre, year, comment
}


struct InspectorPane: View {
    @Binding var tracks: [TrackItem]
    let selectedIDs: Set<UUID>
    @Binding var lastActionSummary: String
    let onRecordEdit: (String, (inout [TrackItem]) -> Void) -> Void
    
    @State private var titleDraft = ""
    @State private var artistDraft = ""
    @State private var albumDraft = ""
    @State private var discDraft = ""
    @State private var trackDraft = ""
    
    @State private var albumArtistDraft = ""
    @State private var genreDraft = ""
    @State private var yearDraft = ""
    @State private var commentDraft = ""

    
    @State private var dirtyFields: Set<EditableTrackField> = []
    
    private var selectedTracks: [TrackItem] {
        tracks.filter { selectedIDs.contains($0.id) }
    }
    
    var body: some View {
        Form {
            Section("Selection") {
                LabeledContent("Selected Files") {
                    Text("\(selectedTracks.count)")
                        .monospacedDigit()
                }
            }
            
            Section("Identity") {
                LabeledContent("Title") {
                    TextField("", text: draftBinding($titleDraft, field: .title))
                }
                
                LabeledContent("Artist") {
                    TextField("", text: draftBinding($artistDraft, field: .artist))
                }
                
                LabeledContent("Album") {
                    TextField("", text: draftBinding($albumDraft, field: .album))
                }
                LabeledContent("Album Artist") {
                    TextField("", text: draftBinding($albumArtistDraft, field: .albumArtist))
                }
                
                LabeledContent("Disc Number") {
                    TextField("", text: draftBinding($discDraft, field: .discNumber))
                        .frame(width: 90)
                        .monospacedDigit()
                }
                
                LabeledContent("Track Number") {
                    TextField("", text: draftBinding($trackDraft, field: .trackNumber))
                        .frame(width: 90)
                        .monospacedDigit()
                }
            }
            
            Section("Details") {
                LabeledContent("Genre") {
                    TextField("", text: draftBinding($genreDraft, field: .genre))
                }
                LabeledContent("Year") {
                    TextField("", text: draftBinding($yearDraft, field: .year))
                }
                LabeledContent("Comment") {
                    TextField("", text: draftBinding($commentDraft, field: .comment))
                }
            }
            
            Section("Artwork") {
                HStack {
                    Spacer()
                    switch artworkState {
                    case .none:
                        Text("No Artwork")
                            .foregroundStyle(.secondary)
                            .frame(height: 120)
                    case .varies:
                        Text("<varies>")
                            .foregroundStyle(.secondary)
                            .frame(height: 120)
                    case .image(let nsImage):
                        Image(nsImage: nsImage)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 120, height: 120)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    Spacer()
                }
                
            }
            
            Section {
                HStack {
                    Spacer()
                    Button("Apply") {
                        applyInspectorEdits()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selectedTracks.isEmpty || dirtyFields.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            reloadDrafts()
        }
        .onChange(of: selectedIDs) { _, _ in
            reloadDrafts()
        }
        .onChange(of: tracks) { _, _ in
            reloadDrafts()
        }
    }

    private enum ArtworkState {
        case none
        case varies
        case image(NSImage)
    }

    private var artworkState: ArtworkState {
        let items = selectedTracks
        guard !items.isEmpty else { return .none }

        // Adjust `\.artworkData` to match your TrackItem property (e.g., Data?)
        let dataList: [Data?] = items.map(\.artworkData)
        let first = dataList[0]

        guard dataList.allSatisfy({ $0 == first }) else {
            return .varies
        }

        guard let data = first, let nsImage = NSImage(data: data) else {
            return .none
        }

        return .image(nsImage)
    }
    
    
    private func draftBinding(
        _ value: Binding<String>,
        field: EditableTrackField
    ) -> Binding<String> {
        Binding(
            get: { value.wrappedValue },
            set: { newValue in
                value.wrappedValue = newValue
                dirtyFields.insert(field)
            }
        )
    }

    private func reloadDrafts() {
        let current = selectedTracks
        titleDraft = resolvedString(for: current) { $0.title ?? "" }
        artistDraft = resolvedString(for: current) { $0.artist ?? ""  }
        albumDraft = resolvedString(for: current) { $0.album ?? "" }
        discDraft = resolvedIntString(for: current, keyPath: \.discNumber)
        trackDraft = resolvedString(for: current) { $0.trackNumber }
        albumArtistDraft = resolvedString(for: current) { $0.albumArtist ?? "" }
        genreDraft = resolvedString(for: current) { $0.genre ?? "" }
        yearDraft = resolvedString(for: current) { $0.year ?? "" }
        commentDraft = resolvedString(for: current) { $0.comment ?? "" }
        
        
        dirtyFields.removeAll()
    }

    private func resolvedString(
        for tracks: [TrackItem],
        value: (TrackItem) -> String?
    ) -> String {
        let values = tracks.map { (value($0) ?? "").trimmingCharacters(in: .whitespaces) }
        guard let first = values.first else { return "" }
        return values.allSatisfy { $0 == first } ? first : "<varies>"
    }

    private func resolvedIntString(
        for tracks: [TrackItem],
        keyPath: KeyPath<TrackItem, Int?>
    ) -> String {
        let values = tracks.map { $0[keyPath: keyPath] }
        guard let first = values.first else { return "" }
        guard values.allSatisfy({ $0 == first }) else { return "<varies>" }
        return first.map(String.init) ?? ""
    }

    
    private func resolvedFieldValue(_ values: [String?]) -> String {
        let normalized = values.map { ($0 ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let first = normalized.first else { return "" }
        return normalized.allSatisfy { $0 == first } ? first : "<varies>"
    }
    
    
    private func applyInspectorEdits() {
        guard !dirtyFields.isEmpty else { return }

        let fieldsToApply = dirtyFields
        let parsedDisc = Int(discDraft.trimmingCharacters(in: .whitespaces))
        let nextTitle = titleDraft
        let nextArtist = artistDraft
        let nextAlbum = albumDraft
        let nextAlbumArtist = albumArtistDraft
        let nextDisc = discDraft
        let nextTrack = trackDraft
        let nextGenre = genreDraft
        let nextYear = yearDraft
        let nextComment = commentDraft

        onRecordEdit("Updated inspector fields for \(selectedIDs.count) selected tracks") { currentTracks in
            for i in currentTracks.indices where selectedIDs.contains(currentTracks[i].id) {
                var changed = false

                if fieldsToApply.contains(.title), nextTitle != "<varies>" {
                    currentTracks[i].title = nextTitle
                    changed = true
                }
                if fieldsToApply.contains(.artist), nextArtist != "<varies>" {
                    currentTracks[i].artist = nextArtist
                    changed = true
                }
                if fieldsToApply.contains(.album), nextAlbum != "<varies>" {
                    currentTracks[i].album = nextAlbum
                    changed = true
                }
                if fieldsToApply.contains(.albumArtist), nextAlbumArtist != "<varies>" {
                    let trimmed = nextAlbumArtist.trimmingCharacters(in: .whitespacesAndNewlines)
                    currentTracks[i].albumArtist = trimmed.isEmpty ? nil : trimmed
                    changed = true
                }
                if fieldsToApply.contains(.discNumber), nextDisc != "<varies>" {
                    currentTracks[i].discNumber = parsedDisc.map { max(1, $0) }
                    changed = true
                }
                if fieldsToApply.contains(.trackNumber), nextTrack != "<varies>" {
                    let trimmedTrack = nextTrack.trimmingCharacters(in: .whitespacesAndNewlines)
                    currentTracks[i].trackNumber = trimmedTrack.isEmpty ? nil : trimmedTrack
                    currentTracks[i].trackNumberWidth = nil
                    changed = true
                }
                if fieldsToApply.contains(.genre), nextGenre != "<varies>" {
                    let trimmed = nextGenre.trimmingCharacters(in: .whitespacesAndNewlines)
                    currentTracks[i].genre = trimmed.isEmpty ? nil : trimmed
                    changed = true
                }
                if fieldsToApply.contains(.year), nextYear != "<varies>" {
                    let trimmed = nextYear.trimmingCharacters(in: .whitespacesAndNewlines)
                    currentTracks[i].year = trimmed.isEmpty ? nil : trimmed
                    changed = true
                }
                if fieldsToApply.contains(.comment), nextComment != "<varies>" {
                    let trimmed = nextComment.trimmingCharacters(in: .whitespacesAndNewlines)
                    currentTracks[i].comment = trimmed.isEmpty ? nil : trimmed
                    changed = true
                }

                if changed {
                    currentTracks[i].isDirty = true
                }
            }
        }

        dirtyFields.removeAll()
    }
}
