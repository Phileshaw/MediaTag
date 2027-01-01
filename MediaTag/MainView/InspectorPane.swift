//
//  InspectorPane.swift
//  MediaTag
//
//  Created by Phil on 30/11/2026.
//
//  Right-hand grouped inspector form for viewing and batch-editing metadata
//  and embedded artwork for the selected tracks.
//

import SwiftUI
import UniformTypeIdentifiers
import AppKit

// MARK: - Editable Fields

enum EditableTrackField: Hashable {
    case title, artist, album, discNumber, trackNumber, albumArtist, genre, year, comment
}



// MARK: - Inspector Pane

struct InspectorPane: View {
    @Binding var tracks: [TrackItem]
    let selectedIDs: Set<UUID>
    @Binding var lastActionSummary: String
    
    let onRecordEdit: (String, (inout [TrackItem]) -> Void) -> Void
    let onRemoveArtwork: () -> Void
    
    private let jpegPasteboardType = NSPasteboard.PasteboardType(UTType.jpeg.identifier)
    
    private let pngPasteboardType = NSPasteboard.PasteboardType(UTType.png.identifier)
    
    
    // Buffered draft values; only fields recorded in `dirtyFields` are committed on Apply.
    @State private var titleDraft = ""
    @State private var artistDraft = ""
    @State private var albumDraft = ""
    @State private var discDraft = ""
    @State private var trackDraft = ""
    
    @State private var albumArtistDraft = ""
    @State private var genreDraft = ""
    @State private var yearDraft = ""
    @State private var commentDraft = ""
    
    @State private var isDropTargeted = false
    
    @State private var stagedArtworkData: Data?
    @State private var stagedArtworkPreview: NSImage?
    
    @State private var dirtyFields: Set<EditableTrackField> = []
    
    //let previewPlayer: AudioPreviewPlayer
    
    
    @State private var isArtworkInspectorPresented = false
    
    @State private var isArtworkHovered = false
    
    private var hasArtwork: Bool {
        displayedArtworkImage != nil
    }
    
    @Environment(InspectorState.self) private var inspectorState
    
    private var selectedTracks: [TrackItem] {
        tracks.filter { selectedIDs.contains($0.id) }
    }
    
    private var hasArtworkInSelection: Bool {
        guard !selectedIDs.isEmpty else { return false }
        return tracks.contains { selectedIDs.contains($0.id) && $0.artworkID != nil }
    }
    
    /// Lightweight projection of editable text fields used to detect external changes
    /// (e.g. Undo/Redo, Tag Renamer, Book Info, Album Matcher) and refresh drafts.
    private struct InspectedTrackSnapshot: Equatable {
        let id: TrackItem.ID
        let title: String?
        let artist: String?
        let album: String?
        let albumArtist: String?
        let genre: String?
        let year: String?
        let comment: String?
        let fileName: String?
    }
    
    private var inspectedSnapshot: [InspectedTrackSnapshot] {
        selectedTracks.map { track in
            InspectedTrackSnapshot(
                id: track.id,
                title: track.title,
                artist: track.artist,
                album: track.album,
                albumArtist: track.albumArtist,
                genre: track.genre,
                year: track.year,
                comment: track.comment,
                fileName: track.fileName
            )
        }
    }
    
    private var suggestedArtworkName: String {
        let trimmedAlbum = albumDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawName: String
        if !trimmedAlbum.isEmpty {
            rawName = "\(trimmedAlbum) artwork"
        } else if let fallbackAlbum = selectedTracks.first?.album, !fallbackAlbum.isEmpty {
            rawName = "\(fallbackAlbum) artwork"
        } else {
            rawName = "artwork"
        }
        
        let sanitized = TagRenamer.sanitizeFilename(rawName)
        return sanitized.isEmpty ? "artwork" : sanitized
    }
    
    private var currentArtworkData: Data? {
        if let staged = stagedArtworkData {
            return staged
        }
        guard let artworkID = selectedTracks.first?.artworkID else {
            return nil
        }
        return ArtworkStore.shared.data(for: artworkID)
    }
    
    struct InspectorRowStyle: LabeledContentStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                configuration.label
                    .foregroundStyle(.secondary)
                    .frame(width: 110, alignment: .leading)
                
                configuration.content
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.vertical, 2)
        }
    }
    
    // MARK: - Form Body
    
    var body: some View {
        
        Form {
            
            Section("Selection") {
                LabeledContent("Selected Files") {
                    Text("\(selectedTracks.count)")
                        .monospacedDigit()
                }
            }
            
            Section("Details") {
                LabeledContent("Title") {
                    SelectOnClickTextField(text: draftBinding($titleDraft, field: .title))
                }
                
                LabeledContent("Artist") {
                    SelectOnClickTextField(text: draftBinding($artistDraft, field: .artist))
                    
                }
                
                LabeledContent("Album") {
                    SelectOnClickTextField(text: draftBinding($albumDraft, field: .album))
                    
                }
                LabeledContent("Album Artist") {
                    SelectOnClickTextField(text: draftBinding($albumArtistDraft, field: .albumArtist))
                    
                }
                
                HStack{
                    LabeledContent("Disc Number") {
                        SelectOnClickTextField(text: draftBinding($discDraft, field: .discNumber))
                        
                            .frame(width: 90)
                            .monospacedDigit()
                    }
                    
                    LabeledContent("Track Number") {
                        SelectOnClickTextField(text: draftBinding($trackDraft, field: .trackNumber))
                        
                            .frame(width: 90)
                            .monospacedDigit()
                    }
                    LabeledContent("Year") {
                        SelectOnClickTextField(text: draftBinding($yearDraft, field: .year))
                        
                            .frame(width: 90)
                            .monospacedDigit()
                    }
                }
                
                LabeledContent("Genre") {
                    SelectOnClickTextField(text: draftBinding($genreDraft, field: .genre))
                    
                }
                
                
                VStack(alignment: .leading, spacing: 6) {
                    Text("Comment")
                        .foregroundStyle(.primary)
                    SelectOnClickTextEditor(text: draftBinding($commentDraft, field: .comment))
                        .font(.body)
                        .frame(maxWidth: .infinity, minHeight: 58, maxHeight: 72)
                        .scrollContentBackground(.hidden)
                        .padding(4)
                    
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color(nsColor: .textBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                        )
                }
                
                
            }
            .labeledContentStyle(InspectorRowStyle())
            
            Section("Artwork") {
                HStack {
                    Spacer()
                    
                    Group {
                        if let image = displayedArtworkImage {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 120, height: 120)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        } else if case .varies = artworkState {
                            Text("<varies>")
                                .foregroundStyle(.secondary)
                                .frame(width: 120, height: 120)
                        } else {
                            Text("No Artwork")
                                .foregroundStyle(.secondary)
                                .frame(width: 120, height: 120)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(
                                (hasArtwork && isArtworkHovered) ? Color.accentColor : Color.secondary.opacity(0.35),
                                lineWidth: (hasArtwork && isArtworkHovered) ? 2 : 1
                            )
                    }
                    .onHover { hovering in
                        updateArtworkHover(hovering && hasArtwork)
                    }
                    .onChange(of: displayedArtworkImage) { _, newImage in
                        if newImage == nil {
                            updateArtworkHover(false)
                        }
                    }
                    .onDisappear {
                        updateArtworkHover(false)
                    }
                    .onTapGesture {
                        guard displayedArtworkImage != nil else { return }
                        isArtworkInspectorPresented = true
                    }
                    .contextMenu {
                        Button("Inspect Artwork...") {
                            isArtworkInspectorPresented = true
                        }
                        .disabled(displayedArtworkImage == nil)
                        
                        Divider()
                        
                        Button("Copy Artwork") {
                            copyArtworkToPasteboard()
                        }
                        .disabled(displayedArtworkImage == nil)
                        
                        Button("Paste Artwork") {
                            pasteArtworkFromPasteboard()
                        }
                        
                        Button("Save Artwork") {
                            guard let data = currentArtworkData else { return }
                            saveArtworkToDisk(data: data, suggestedName: suggestedArtworkName)
                        }
                        .disabled(displayedArtworkImage == nil)
                        
                        Button("Remove Artwork", role: .destructive) {
                            onRemoveArtwork()
                        }
                        .disabled(!hasArtworkInSelection)
                    }
                    // Reset any unsaved artwork drop/paste when the track selection changes.
                    .onChange(of: selectedIDs) { _, _ in
                        stagedArtworkData = nil
                        stagedArtworkPreview = nil
                        isArtworkInspectorPresented = false
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(isDropTargeted ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(
                                isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.25),
                                style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1, dash: isDropTargeted ? [] : [4])
                            )
                    )
                    // Images dragged directly from a browser/webpage or image view
                    .dropDestination(for: NSImage.self) { images, _ in
                        guard let image = images.first,
                              let jpegData = ArtworkProcessor.prepareJPEGData(from: image) else {
                            return false
                        }
                        handleArtworkPrepared(jpegData)
                        return true
                    } isTargeted: { targeted in
                        isDropTargeted = targeted
                    }
                    // Image files dragged from Finder
                    .dropDestination(for: URL.self) { urls, _ in
                        guard let fileURL = urls.first(where: { isImageFileURL($0) }),
                              let data = try? Data(contentsOf: fileURL),
                              let jpegData = ArtworkProcessor.prepareJPEGData(from: data) else {
                            return false
                        }
                        handleArtworkPrepared(jpegData)
                        return true
                    }
                    
                    Spacer()
                }
                .sheet(isPresented: $isArtworkInspectorPresented) {
                    if let image = displayedArtworkImage {
                        ArtworkInspectorPopoverView(
                            image: image,
                            pixelSize: inspectorState.existingArtworkSize,
                            suggestedName: suggestedArtworkName,
                            artworkData: currentArtworkData,
                            onCopy: copyArtworkToPasteboard,
                            onSave: { data, name in
                                saveArtworkToDisk(data: data, suggestedName: name)
                            }
                        )
                    }
                }
            }
            .task(id: selectionArtworkKey) {
                await refreshArtworkState()
            }
            
            Section {
                HStack {
                    Spacer()
                    Button("Apply") {
                        applyInspectorEdits()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selectedTracks.isEmpty || (dirtyFields.isEmpty && stagedArtworkData == nil))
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
        .onChange(of: inspectedSnapshot) { oldValue, newValue in
            guard oldValue != newValue else { return }
            reloadDrafts()
        }
    }
    
    
    
    
    // MARK: - Artwork State
    
    private func updateArtworkHover(_ shouldShowHand: Bool) {
        guard shouldShowHand != isArtworkHovered else { return }
        isArtworkHovered = shouldShowHand
        if shouldShowHand {
            NSCursor.pointingHand.push()
        } else {
            NSCursor.pop()
        }
    }
    
    private func updateExistingArtworkSize() {
        if let image = displayedArtworkImage {
            inspectorState.existingArtworkSize = ArtworkProcessor.pixelSize(of: image)
        } else {
            inspectorState.existingArtworkSize = nil
        }
    }
    
    private enum ArtworkState {
        case none
        case varies
        case image(NSImage)
    }
    
    @State private var artworkState: ArtworkState = .none
    
    private struct SelectionArtworkKey: Equatable {
        let ids: [String?]
    }
    
    private var selectionArtworkKey: SelectionArtworkKey {
        SelectionArtworkKey(ids: selectedTracks.map(\.artworkID))
    }
    
    private func refreshArtworkState() async {
        let ids = selectedTracks.map(\.artworkID)
        guard !ids.isEmpty else {
            artworkState = .none
            return
        }
        
        let first = ids[0]
        guard ids.allSatisfy({ $0 == first }) else {
            artworkState = .varies
            return
        }
        
        guard let id = first else {
            artworkState = .none
            return
        }
        
        let decoded = ArtworkStore.shared.image(for: id)
        guard !Task.isCancelled else { return }
        artworkState = decoded.map { .image($0) } ?? .none
    }
    
    
    // MARK: - Draft Synchronization
    
    /// Wraps a draft binding so any user edit automatically marks `field` as dirty for Apply.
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
        
        updateExistingArtworkSize()
    }
    
    /// Returns the shared trimmed value across selected tracks, or "<varies>" if they differ.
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
    
    
    
    // MARK: - Committing Edits
    
    /// Commits only dirty fields (skipping any still showing "<varies>") and staged artwork
    /// as a single undoable edit across all selected tracks.
    private func applyInspectorEdits() {
        guard !dirtyFields.isEmpty || stagedArtworkData != nil else { return }
        let hasArtwork = stagedArtworkData != nil
        let hasFieldEdits = !dirtyFields.isEmpty
        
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
        
        let targetLabel = "\(selectedIDs.count) selected tracks"
        let summary: String
        if hasArtwork && hasFieldEdits {
            summary = "Apply Inspector Edits & Artwork to \(targetLabel)"
        } else if hasArtwork {
            summary = "Apply Album Artwork to \(targetLabel)"
        } else {
            summary = "Apply Inspector Edits to \(targetLabel)"
        }
        
        let artworkToApply = stagedArtworkData
        
        let newArtworkID: String?
        if let artworkData = artworkToApply, !artworkData.isEmpty {
            newArtworkID = ArtworkStore.shared.intern(artworkData)
        } else {
            newArtworkID = nil
        }
        
        onRecordEdit(summary) { currentTracks in
            for i in currentTracks.indices where selectedIDs.contains(currentTracks[i].id) {
                var changed = false
                
                if let artworkToApply, !artworkToApply.isEmpty {
                    if currentTracks[i].artworkID != newArtworkID {
                        currentTracks[i].artworkID = newArtworkID
                        changed = true
                    }
                }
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
        stagedArtworkData = nil
        stagedArtworkPreview = nil
        
    }
    
    
    // MARK: - Artwork File & Pasteboard Actions
    
    private func isImageFileURL(_ url: URL) -> Bool {
        guard url.isFileURL,
              let type = UTType(filenameExtension: url.pathExtension) else {
            return false
        }
        return type.conforms(to: .image)
    }
    
    @MainActor
    private func chooseArtworkFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        
        guard panel.runModal() == .OK,
              let url = panel.url,
              let data = try? Data(contentsOf: url),
              let jpegData = ArtworkProcessor.prepareJPEGData(from: data) else {
            return
        }
        handleArtworkPrepared(jpegData)
    }
    
    private func handleArtworkPrepared(_ jpegData: Data) {
        guard let preview = NSImage(data: jpegData) else { return }
        stagedArtworkData = jpegData
        stagedArtworkPreview = preview
    }
    
    private var displayedArtworkImage: NSImage? {
        if let stagedArtworkPreview {
            return stagedArtworkPreview
        }
        if case .image(let nsImage) = artworkState {
            return nsImage
        }
        return nil
    }
    
    private func saveSelectedArtworkToDisk(suggestedName: String = "artwork") {
        Task { @MainActor in
            let artworkID = selectedTracks.first?.artworkID
            let data: Data?
            if let artworkID {
                data = ArtworkStore.shared.data(for: artworkID)
            } else {
                data = stagedArtworkData
            }
            guard let data, !data.isEmpty else { return }
            saveArtworkToDisk(data: data, suggestedName: suggestedName)
        }
    }
    
    private func saveArtworkToDisk(data: Data, suggestedName: String = "artwork") {
        let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
        let ext = isPNG ? "png" : "jpg"
        
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(suggestedName).\(ext)"
        panel.allowedContentTypes = [isPNG ? .png : .jpeg]
        panel.canCreateDirectories = true
        
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url, options: .atomic)
        }
    }
    
    
    
    
    /// Writes both JPEG and TIFF representations so receiving apps can pick their preferred format.
    @MainActor
    private func copyArtworkToPasteboard() {
        Task { @MainActor in
            let sourceArtworkData: Data?
            if let artworkID = selectedTracks.first?.artworkID {
                sourceArtworkData = ArtworkStore.shared.data(for: artworkID)
            } else {
                sourceArtworkData = stagedArtworkData
            }
            
            guard let image = displayedArtworkImage ?? sourceArtworkData.flatMap(NSImage.init(data:)) else {
                return
            }
            
            let pb = NSPasteboard.general
            pb.clearContents()
            
            let dataToCopy = sourceArtworkData ?? ArtworkProcessor.prepareJPEGData(from: image)
            if let dataToCopy {
                stagedArtworkData = dataToCopy
                let item = NSPasteboardItem()
                item.setData(dataToCopy, forType: jpegPasteboardType)
                if let tiffData = image.tiffRepresentation {
                    item.setData(tiffData, forType: .tiff)
                }
                pb.writeObjects([item])
            } else {
                pb.writeObjects([image])
            }
        }
    }
    
    /// Checks Finder file URLs first, then raw JPEG/PNG bytes (avoiding re-encoding), then generic NSImage.
    @MainActor
    private func pasteArtworkFromPasteboard() {
        let pb = NSPasteboard.general
        
        // 1. File URLs copied in Finder
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let imageURL = urls.first(where: { isImageFileURL($0) }),
           let data = try? Data(contentsOf: imageURL),
           let jpegData = ArtworkProcessor.prepareJPEGData(from: data) {
            handleArtworkPrepared(jpegData)
            return
        }
        
        // 2. Prefer raw JPEG/PNG bytes first to avoid re-encoding
        if let rawData = pb.data(forType: jpegPasteboardType) ?? pb.data(forType: pngPasteboardType) {
            handleArtworkPrepared(rawData)
            return
        }
        
        // 3. Fallback for external images (e.g., browser/Preview)
        if let images = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let image = images.first,
           let jpegData = ArtworkProcessor.prepareJPEGData(from: image) {
            handleArtworkPrepared(jpegData)
        }
    }
    

    
}
