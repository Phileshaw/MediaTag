//
//  InspectorPane.swift
//  MediaTag
//
//  Created by Phil on 30/11/2026.
//

import SwiftUI

enum EditableTrackField: Hashable {
    case title, artist, album, discNumber, trackNumber
}


struct InspectorPane: View {
    @Binding var tracks: [TrackItem]
    let selectedIDs: Set<UUID>
    @Binding var lastActionSummary: String

    @State private var titleDraft = ""
    @State private var artistDraft = ""
    @State private var albumDraft = ""
    @State private var discDraft = ""
    @State private var trackDraft = ""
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

            Section("Tags") {
                LabeledContent("Title") {
                    TextField("", text: draftBinding($titleDraft, field: .title))
                }

                LabeledContent("Artist") {
                    TextField("", text: draftBinding($artistDraft, field: .artist))
                }

                LabeledContent("Album") {
                    TextField("", text: draftBinding($albumDraft, field: .album))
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
        titleDraft = resolvedString(for: current) { Optional($0.title) }
        artistDraft = resolvedString(for: current) { Optional($0.artist) }
        albumDraft = resolvedString(for: current) { Optional($0.album) }
        discDraft = resolvedIntString(for: current, keyPath: \.discNumber)
        trackDraft = resolvedString(for: current) { $0.trackNumber }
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

    private func applyInspectorEdits() {
        guard !dirtyFields.isEmpty else { return }

        let parsedDisc = Int(discDraft.trimmingCharacters(in: .whitespaces))

        for i in tracks.indices where selectedIDs.contains(tracks[i].id) {
            var changed = false

            if dirtyFields.contains(.title), titleDraft != "<varies>" {
                tracks[i].title = titleDraft
                changed = true
            }
            if dirtyFields.contains(.artist), artistDraft != "<varies>" {
                tracks[i].artist = artistDraft
                changed = true
            }
            if dirtyFields.contains(.album), albumDraft != "<varies>" {
                tracks[i].album = albumDraft
                changed = true
            }
            if dirtyFields.contains(.discNumber), discDraft != "<varies>" {
                tracks[i].discNumber = parsedDisc.map { max(1, $0) }
                changed = true
            }
            if dirtyFields.contains(.trackNumber), trackDraft != "<varies>" {
                let trimmedTrack = trackDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                tracks[i].trackNumber = trimmedTrack.isEmpty ? nil : trimmedTrack
                tracks[i].trackNumberWidth = nil
                changed = true
            }

            if changed {
                tracks[i].isDirty = true
            }
        }

        dirtyFields.removeAll()
        lastActionSummary = "Updated inspector fields for \(selectedIDs.count) selected tracks"
    }
}
