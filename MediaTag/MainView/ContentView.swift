//
//  ContentView.swift
//  MediaTag
//
//  Created by Phil on 27/11/2026.
//
//  Main workspace view coordinating the track table, drag-and-drop/file ingestion,
//  toolbar and modal sheets (Renumber, Tag Renamer, Book Info, Album Matcher, Export),
//  bottom playback bar, right-hand inspector pane, rename-on-save, and undo/redo history.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Supporting Types & Focused Menu Actions

enum DropMode: String, CaseIterable, Identifiable {
    case replace = "Replace"
    case additive = "Add"
    var id: String { rawValue }
}

// FocusedValue keys let menu bar commands in MediaTagApp target the active window.
private struct SaveActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct RenumberActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

struct ShowTagRenamerKey: FocusedValueKey {
    typealias Value = Binding<Bool>
}

private struct UndoTrackEditKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct RedoTrackEditKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct CanUndoTrackEditKey: FocusedValueKey {
    typealias Value = Bool
}

private struct CanRedoTrackEditKey: FocusedValueKey {
    typealias Value = Bool
}


struct TrackSaveError: Identifiable, Equatable {
    let id = UUID()
    let fileName: String
    let message: String
}

extension FocusedValues {
    var saveAction: (() -> Void)? {
        get { self[SaveActionKey.self] }
        set { self[SaveActionKey.self] = newValue }
    }

    var renumberAction: (() -> Void)? {
        get { self[RenumberActionKey.self] }
        set { self[RenumberActionKey.self] = newValue }
    }
    
    var showTagRenamer: Binding<Bool>? {
            get { self[ShowTagRenamerKey.self] }
        set { self[ShowTagRenamerKey.self] = newValue }
    }
    var undoTrackEdit: (() -> Void)? {
        get { self[UndoTrackEditKey.self] }
        set { self[UndoTrackEditKey.self] = newValue }
    }
    
    var redoTrackEdit: (() -> Void)? {
        get { self[RedoTrackEditKey.self] }
        set { self[RedoTrackEditKey.self] = newValue }
    }
    
    var canUndoTrackEdit: Bool? {
        get { self[CanUndoTrackEditKey.self] }
        set { self[CanUndoTrackEditKey.self] = newValue }
    }
    
    var canRedoTrackEdit: Bool? {
        get { self[CanRedoTrackEditKey.self] }
        set { self[CanRedoTrackEditKey.self] = newValue }
    }
    
}


// MARK: - Main Workspace View

struct ContentView: View {
    @State private var tracks: [TrackItem] = []
    @State private var selectedIDs: Set<TrackItem.ID> = []
    @State private var dropMode: DropMode = .replace
    @State private var isTargeted = false
    @State private var lastActionSummary = "Ready — drop audio files or a folder"
    @State private var sortOrder: [KeyPathComparator<TrackItem>] = [
        .init(\.fileName, order: .forward)
    ]
    @State private var showingRenumberSheet = false
    @State private var startTrackNumber: Int = 1
    @State private var useLeadingZeros: Bool = false
    

    @State private var isSaving = false
    @State private var savedProgress: Double = 0
    @State private var saveErrorMessage: String?
    
    @StateObject private var patternStore = TagPatternStore()
    
    @State private var showingTagRenamer = false
    @State private var showingBookInfo = false
    @State private var showingAlbumMatcher = false
    @State private var showingExportSheet = false
 
    
    private var sortedTracks: [TrackItem] {
        tracks.sorted(using: sortOrder)
    }
    
    private var selectedTracks: [TrackItem] {
        tracks.filter { selectedIDs.contains($0.id) }
    }
    
    private var sortedSelectedTracks: [TrackItem] {
        selectedTracks.sorted(using: sortOrder)
    }
    
    private var hasDirtyTracks: Bool {
        tracks.contains { $0.isDirty }
    }
    
    private var previewTrack: TrackItem? {
        guard let firstID = selectedIDs.first else { return nil }
        if selectedIDs.count == 1 {
            return tracks.first { $0.id == firstID }
        }
        return tracks.first { selectedIDs.contains($0.id) }
    }
    
    var urlStore: IncomingURLStore
    
    @State private var debugAlertTitle = ""
    @State private var debugAlertMessage = ""
    @State private var showDebugAlert = false
    
    private let tagStore = MediaTagStore()
    
    private let musicBrainzService = MusicBrainzService()
    private let lyricsService = LyricsService()
    
    
    @State private var previewPlayer = GaplessAudioPreviewPlayer()
    
    @Environment(InspectorState.self) private var inspectorState
    
    // MARK: - Main Layout & Sheets

    var body: some View {
        
        
        NavigationSplitView {
            VStack(spacing: 0) {
                
                dropBar
                Divider()
                fileList
               
            }
            .navigationSplitViewColumnWidth(min: 280, ideal: 360)
            .overlay {
                if isTargeted {
                    dropOverlay
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
                handleDrop(providers: providers)
            }
            

            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    toolbarButton(
                        id: "open",
                        title: "Open Files",
                        systemImage: "folder.badge.plus",
                        help: "Open audio files or folders (⌘O)",
                        action: openFiles
                    )
                    
                    toolbarButton(
                        id: "export",
                        title: "Export",
                        systemImage: "square.and.arrow.up",
                        disabled: tracks.isEmpty,
                        help: "Configure export format, fields, and optional lyrics lookup"
                    ) {
                        showingExportSheet = true
                    }
                    
                    toolbarButton(
                        id: "save",
                        title: "Save Changes",
                        systemImage: "square.and.arrow.down",
                        prominent: true,
                        disabled: isSaving || !tracks.contains(where: \.isDirty),
                        help: "Save the tag changes to disk - this cannot be undone",
                        action: performSave
                    )
                    
                    toolbarButton(
                        id: "remove-selected",
                        title: "Remove Selected",
                        systemImage: "trash",
                        disabled: selectedTracks.isEmpty,
                        help: "Remove selected tracks from the list"
                    ) {
                        removeSelectedTracks()
                    }
                    
                    toolbarButton(
                        id: "remove-all",
                        title: "Remove All",
                        systemImage: "trash.slash",
                        disabled: tracks.isEmpty,
                        help: "Remove all tracks from the list"
                    ) {
                        clearAllTracks()
                    }
                    
                    
                    // Invisible placeholder used to create a visual gap between toolbar groups.
                    toolbarButton(
                        id: "space",
                        title: "Space",
                        systemImage: "guidepoint.vertical",
                        disabled: true,
                        help: ""
                    ) {
                        clearAllTracks()
                    }
                    .hidden()
                }
                
                
                
                ToolbarItemGroup(placement: .primaryAction) {
                    
                    
                    
                    toolbarButton(
                        id: "undo",
                        title: "Undo",
                        systemImage: "arrow.uturn.backward",
                        disabled: !history.canUndo,
                        help: "Undo last operation change (⌘Z)",
                        action: undoTrackEdit
                    )
                    
                    toolbarButton(
                        id: "redo",
                        title: "Redo",
                        systemImage: "arrow.uturn.forward",
                        disabled: !history.canRedo,
                        help: "Redo operation (⌘Y)",
                        action: redoTrackEdit
                    )
                    
                    toolbarButton(
                        id: "renumber",
                        title: "Track Numbers",
                        systemImage: "list.number",
                        disabled: tracks.isEmpty,
                        help: "Open the renumber tracks window"
                    ) {
                        startTrackNumber = TrackRenumberer.defaultStartNumber(
                            tracks: tracks,
                            selectedIDs: selectedIDs,
                            sortedOrder: sortedTracks.map(\.id)
                        )
                        showingRenumberSheet = true
                    }
                    
                    toolbarButton(
                        id: "format-tags",
                        title: "Format Tags",
                        systemImage: "text.badge.plus",
                        disabled: selectedTracks.isEmpty,
                        help: "Open the tag renamer for tag rename workflows"
                    ) {
                        showingTagRenamer = true
                    }
                    
                    toolbarButton(
                        id: "lookup-book",
                        title: "Lookup Book",
                        systemImage: "book.closed",
                        disabled: selectedTracks.isEmpty,
                        help: "Open the book information panel"
                    ) {
                        showingBookInfo = true
                    }
                    
                    toolbarButton(
                        id: "match-album",
                        title: "Match Album",
                        systemImage: "opticaldisc",
                        disabled: selectedTracks.isEmpty,
                        help: "Search MusicBrainz and match album metadata"
                    ) {
                        showingAlbumMatcher = true
                    }
                }
            }
            
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider()
                    PlaybackBarView(player: previewPlayer)
                }
                
            }
            
            
            .alert("Save Failed", isPresented: Binding(
                get: { saveErrorMessage != nil },
                set: { if !$0 { saveErrorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveErrorMessage ?? "An unknown error occurred while saving tags.")
            }
            

            .sheet(isPresented: $showingRenumberSheet) {
                TrackRenumberSheet(
                    startNumber: $startTrackNumber,
                    useLeadingZeros: $useLeadingZeros
                ) { start, leadingZeros in
                    let currentSelection = selectedIDs
                    let currentOrder = sortedTracks.map(\.id)
                    var summary = ""
                    
                    recordTrackEdit(summary: "Renumber tracks") { workingTracks in
                        summary = TrackRenumberer.apply(
                            tracks: &workingTracks,
                            selectedIDs: currentSelection,
                            sortedOrder: currentOrder,
                            startNumber: start,
                            useLeadingZeros: leadingZeros
                        )
                    }
                    
                    if !summary.isEmpty {
                        lastActionSummary = summary
                    }
                }
            }
            
            .sheet(isPresented: $showingBookInfo, content: bookInfoSheetView)

            .sheet(isPresented: $showingAlbumMatcher, content: albumMatcherSheetView)
            
            
            .sheet(isPresented: $showingExportSheet) {
                ExportOptionsView(
                    tracks: exportTracks(),
                    lyricsService: lyricsService
                )
            }
            
            .sheet(isPresented: $showingTagRenamer) {
                let currentOrder = sortedTracks.map(\.id)
                TagRenamerSheet(
                    tracks: selectedTracks,
                    patternStore: patternStore,
                    onApply: handleApplyTagFormatSteps,
                    sortedOrder: currentOrder
                )
            }
            .focusedSceneValue(\.showTagRenamer, $showingTagRenamer)
            
            
            .onReceive(NotificationCenter.default.publisher(for: .openAudioFiles)) { notification in
                guard let urls = notification.userInfo?["urls"] as? [URL], !urls.isEmpty else { return }
                Task{
                    await ingestBatch(urls: urls)
                }
            }
            
            .onChange(of: urlStore.pendingURLs) { _, newURLs in
                guard !newURLs.isEmpty else { return }
                let batch = newURLs
                urlStore.pendingURLs.removeAll()
                
                debugAlertTitle = "ContentView .onChange (\(batch.count))"
                debugAlertMessage = batch.map(\.path).joined(separator: "\n")
                showDebugAlert = true
                Task{
                    await ingestBatch(urls: batch)
                }
            }

            .onAppear {
                drainPendingURLs()
            }
            
        } detail: {
            InspectorPane(
                tracks: $tracks,
                selectedIDs: selectedIDs,
                lastActionSummary: $lastActionSummary,
                onRecordEdit: recordTrackEdit
            )
            .environment(inspectorState)
        }
        
 
        
        .focusedValue(\.saveAction, hasDirtyTracks ? { performSave() } : nil)
        .focusedValue(\.renumberAction, tracks.isEmpty ? nil : { showingRenumberSheet = true })
        .focusedValue(\.undoTrackEdit, undoTrackEdit)
        .focusedValue(\.redoTrackEdit, redoTrackEdit)
        .focusedValue(\.canUndoTrackEdit, history.canUndo)
        .focusedValue(\.canRedoTrackEdit, history.canRedo)
        
        .frame(minWidth: 780, minHeight: 480)
        
        
    }
    
    // MARK: - Toolbar & Drop Controls

    private func exportTracks() -> [TrackItem] {
        let ordered = sortedTracks
        guard !selectedIDs.isEmpty else { return ordered }
        let selected = selectedIDs
        return ordered.filter { selected.contains($0.id) }
    }
    
    @State private var hoveredToolbarItem: String?

    private func toolbarButton(
        id: String,
        title: String,
        systemImage: String,
        prominent: Bool = false,
        disabled: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredToolbarItem == id

        return Button(action: action) {
            Label(title, systemImage: systemImage)
                .imageScale(.large)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .font(.system(size: 18, weight: .medium))
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered && !disabled ? Color.primary.opacity(0.12) : .clear)
                )
        }
        
        .controlSize(.large)
        .disabled(disabled)
        .help(help)
        .onHover { hovering in
            if hovering {
                hoveredToolbarItem = id
            } else if hoveredToolbarItem == id {
                hoveredToolbarItem = nil
            }
        }
    }
    
    struct ToolbarGroupGapContent: ToolbarContent {
        var body: some ToolbarContent {
            if #available(macOS 26.0, *) {
                ToolbarSpacer(.fixed) //
            } else {
                ToolbarItem(id: "group-gap") {
                    Spacer() //
                }
            }
        }
    }
    
    private func drainPendingURLs() {
        guard !urlStore.pendingURLs.isEmpty else { return }
        let batch = urlStore.pendingURLs
        urlStore.pendingURLs.removeAll()
        Task {
            await ingestBatch(urls: batch)
        }
    }
    
    
    @ViewBuilder
    private var saveProgressBanner: some View {
        HStack(spacing: 10) {
            Text("Saving changes…")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            ProgressView(value: savedProgress)
                .progressViewStyle(.linear)
                .frame(maxWidth: 220)

            Text("\(Int(savedProgress * 100))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }
    
    private var isReplaceMode: Binding<Bool> {
        Binding(
            get: { dropMode == .replace },
            set: { dropMode = $0 ? .replace : .additive }
        )
    }
    
    private var dropBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                
                DropModePillSwitch(mode: $dropMode)
                
                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    ProgressView(value: savedProgress)
                        .progressViewStyle(.linear)
                        .frame(width: 72)
                    Text("\(Int(savedProgress * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
                .opacity(isSaving ? 1 : 0)
                .accessibilityHidden(!isSaving)

                
            }

            Text("\(tracks.count) files · \(lastActionSummary)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(10)
    }
    
    /// Animated two-segment pill switch toggling Replace vs. Add drop behavior.
    /// Uses `matchedGeometryEffect` for the sliding thumb and exposes a single accessibility toggle.
    private struct DropModePillSwitch: View {
        @Binding var mode: DropMode

        @Namespace private var pillNamespace

        private func toggleMode() {
            withAnimation(.snappy(duration: 0.2)) {
                mode = (mode == .replace) ? .additive : .replace
            }
        }

        var body: some View {
            Button(action: toggleMode) {
                HStack(spacing: 0) {
                    modeSegment(.replace, activeFill: Color.gray)
                    modeSegment(.additive, activeFill: Color.gray)
                }
                .padding(3)
                .background(
                    Capsule()
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    Capsule()
                        .stroke(Color.primary.opacity(0.85), lineWidth: 1.5)
                )
                .clipShape(Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Drop Mode")
            .accessibilityValue(mode.rawValue)
            .accessibilityAction {
                toggleMode()
            }
        }

        private func modeSegment(_ target: DropMode, activeFill: Color) -> some View {
            let isSelected = (mode == target)

            return Text(target.rawValue)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isSelected ? Color.black : Color.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .frame(minWidth: 68)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(activeFill)
                            .matchedGeometryEffect(id: "dropModeThumb", in: pillNamespace)
                    }
                }
        }
    }
    
    // MARK: - Sheet Builders

    @ViewBuilder
    private func bookInfoSheetView() -> some View {
        let firstTrack = selectedTracks.first
        let targetIDs = selectedIDs
        BookInfoSheet(
            initialAuthor: firstTrack?.artist ?? "",
            initialAlbum: firstTrack?.album ?? ""
        ) { candidate, selection in
            applyBookMetadata(candidate, selection: selection, selectedIDs: targetIDs)
        }
    }
    
    @ViewBuilder
    private func albumMatcherSheetView() -> some View {
        let targetTracks = selectedTracks.isEmpty ? sortedTracks : sortedSelectedTracks
        AlbumMatcherView(
            tracks: targetTracks,
            musicBrainzService: musicBrainzService,
            durationLoader: durationLoader
        ) { result in
            applyAlbumMatchResult(result, to: targetTracks)
        }
        .environment(inspectorState)
    }
    
    // MARK: - Track Table

    private var fileList: some View {
        Table(sortedTracks, selection: $selectedIDs, sortOrder: $sortOrder) {
            TableColumn("Play") { track in
                TrackPlayButton(
                    url: track.url,
                    queue: sortedTracks.compactMap(\.url),
                    player: previewPlayer
                )
            }
            .width(44)
            TableColumn("Filename", value: \.sortFileName) { track in
                Text(track.fileName ?? "")
                    .lineLimit(1)
                    .monospacedDigit()
            }
            .width(min: 140, ideal: 220)
            
            TableColumn("Status") { track in
                if track.isDirty {
                    Text("Edited")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text("—")
                        .foregroundStyle(.secondary)
                }
            }
            .width(min: 60, ideal: 70)

            TableColumn("Disc", value: \.sortDiscNumber) { track in
                Text(track.formattedDiscNumber)
                    .monospacedDigit()
            }
            .width(min: 48, ideal: 60)

            TableColumn("Track", value: \.sortTrackNumber) { track in
                Text(track.formattedTrackNumber)
                    .monospacedDigit()
            }
            .width(min: 55, ideal: 70)

            TableColumn("Title", value: \.sortTitle) { track in
                Text(track.title ?? "")
                    .lineLimit(1)
            }
            .width(min: 140, ideal: 220)

            TableColumn("Artist", value: \.sortArtist) { track in
                Text(track.artist ?? "")
                    .lineLimit(1)
            }
            .width(min: 120, ideal: 180)

            TableColumn("Album", value: \.sortAlbum) { track in
                Text(track.album ?? "")
                    .lineLimit(1)
            }
            .width(min: 120, ideal: 180)
            
 
        }
        .contextMenu(forSelectionType: TrackItem.ID.self) { clickedIDs in
            if let firstID = clickedIDs.first, selectedIDs.contains(firstID) {
                Button("Remove Selected", role: .destructive) {
                    removeTracks(ids: selectedIDs, summaryPrefix: "Removed")
                }
            } else if !clickedIDs.isEmpty {
                Button("Remove Item", role: .destructive) {
                    removeTracks(ids: clickedIDs, summaryPrefix: "Removed")
                }
            }
        } primaryAction: { clickedIDs in
            // Optional double-click action if needed
        }
        .onChange(of: sortedTracks.map(\.url)) { _, newQueue in
            previewPlayer.setQueue(newQueue, startingAt: previewPlayer.playingURL)
        }
    }
    


    struct TrackPlayButton: View {
        let url: URL?
        let queue: [URL]
        @Bindable var player: GaplessAudioPreviewPlayer

        private var isPlayingThisTrack: Bool {
            guard let url else { return false }
            return player.playingURL == url && player.isPlaying
        }

        var body: some View {
            Button {
                guard let url else { return }
                if isPlayingThisTrack {
                    player.stop()
                } else {
                    let effectiveQueue = queue.isEmpty ? [url] : queue
                    do{
                        try player.play(url: url, in: effectiveQueue)
                    } catch {}
                }
            } label: {
                Image(systemName: isPlayingThisTrack ? "stop.fill" : "play.fill")
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(url == nil)
            .help(isPlayingThisTrack ? "Stop playback" : "Play track")
        }
    }
    
    private var dropOverlay: some View {
        RoundedRectangle(cornerRadius: 10)
            .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6]))
            .foregroundStyle(dropMode == .replace ? .orange : .blue)
            .background(.ultraThinMaterial)
            .overlay {
                VStack(spacing: 6) {
                    Image(systemName: dropMode == .replace ? "arrow.clockwise.circle" : "plus.circle")
                        .font(.title2)
                    Text(dropMode == .replace ? "Drop to Replace List" : "Drop to Add to List")
                        .font(.headline)
                }
            }
            .padding(8)
            .allowsHitTesting(false)
    }
    
    // MARK: - Drop Handling & File Ingestion

    /// Bridges asynchronous `NSItemProvider.loadObject` callbacks via DispatchGroup + NSLock
    /// so the entire dropped batch is ingested together on the main actor.
    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let urlProviders = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        guard !urlProviders.isEmpty else { return false }

        let group = DispatchGroup()
        let lock = NSLock()
        var droppedURLs: [URL] = []

        for provider in urlProviders {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url {
                    lock.lock()
                    droppedURLs.append(url)
                    lock.unlock()
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            Task{
                await ingestBatch(urls: droppedURLs)
            }
        }

        return true
    }
    

    private let durationLoader = AudioDurationLoader()

    /// Expands folders, deduplicates URLs within the batch (and against existing tracks in Add mode),
    /// reads tags + durations, applies display fallbacks, and records the load as one undoable edit.
    func ingestBatch(urls: [URL]) async {
        var seenBatchURLs = Set<URL>()
            var audioURLs: [URL] = []
        
        
        for url in urls {
            for candidate in collectAudioURLs(from: url) where seenBatchURLs.insert(candidate).inserted {
                audioURLs.append(candidate)
            }
        }
        
        var newItems: [TrackItem] = []
        newItems.reserveCapacity(audioURLs.count)
        
        for fileURL in audioURLs {
            let fallbackTitle = fileURL.deletingPathExtension().lastPathComponent
            let meta = tagStore.readMetadata(from: fileURL)
            let durationMs = await durationLoader.durationMs(for: fileURL)
            
            newItems.append(
                TrackItem(
                    url: fileURL,
                    title: (meta.title?.isEmpty == false) ? meta.title! : fallbackTitle,
                    artist: (meta.artist?.isEmpty == false) ? meta.artist! : "Unknown Artist",
                    album: (meta.album?.isEmpty == false) ? meta.album! : "Unknown Album",
                    albumArtist: (meta.albumArtist?.isEmpty == false) ? meta.albumArtist! : "",
                    genre: (meta.genre?.isEmpty == false) ? meta.genre! : "",
                    year: (meta.year?.isEmpty == false) ? meta.year! : "",
                    trackNumber: meta.trackNumber,
                    discNumber: meta.discNumber,
                    comment: (meta.comment?.isEmpty == false) ? meta.comment! : "",
                    trackTotal: meta.trackTotal,
                    discTotal: meta.discTotal,
                    artworkData: meta.artworkData,
                    fileName: fileURL.lastPathComponent,
                    durationMs: durationMs
                )
            )
        }
        
        let batchLabel = formatBatchNoun(for: newItems)

        if dropMode == .replace {
            recordTrackEdit(summary: "Replaced with \(newItems.count) \(batchLabel)") { currentTracks in
                currentTracks = newItems
            }
            selectedIDs = Set(newItems.map(\.id))
        } else {
            let existingURLs = Set(tracks.map(\.url))
            let uniqueAdditions = newItems.filter { !existingURLs.contains($0.url) }
            let addLabel = formatBatchNoun(for: uniqueAdditions)
            recordTrackEdit(summary: "Added \(uniqueAdditions.count) \(addLabel)") { currentTracks in
                currentTracks.append(contentsOf: uniqueAdditions)
            }
            if !uniqueAdditions.isEmpty {
                selectedIDs = Set(uniqueAdditions.map(\.id))
            }
        }
        
    }
    
    private func formatBatchNoun(for items: [TrackItem]) -> String {
        let extensions = Set(items.map { $0.url.pathExtension.lowercased() })
        if extensions == ["mp3"] {
            return items.count == 1 ? "MP3" : "MP3s"
        }
        if extensions == ["flac"] {
            return items.count == 1 ? "FLAC" : "FLACs"
        }
        if extensions == ["m4a"] {
            return items.count == 1 ? "M4A" : "M4As"
        }
        return items.count == 1 ? "audio file" : "audio files"
    }
    
    // MARK: - List Removal & Directory Scanning

    private func removeSelectedTracks() {
        guard !selectedIDs.isEmpty else { return }
        let idsToRemove = selectedIDs
        let count = idsToRemove.count
        recordTrackEdit(summary: "Removed \(count) MP3s") { currentTracks in
            currentTracks.removeAll { idsToRemove.contains($0.id) }
        }
        selectedIDs.subtract(idsToRemove)
    }

    private func clearAllTracks() {
        guard !tracks.isEmpty else { return }
        recordTrackEdit(summary: "Cleared all MP3s") { currentTracks in
            currentTracks.removeAll()
        }
        selectedIDs.removeAll()
    }
    
    
    private func removeTracks(ids: Set<TrackItem.ID>, summaryPrefix: String) {
        guard !ids.isEmpty else { return }
        recordTrackEdit(summary: "\(summaryPrefix) \(ids.count) MP3s") { currentTracks in
            currentTracks.removeAll { ids.contains($0.id) }
        }
        selectedIDs.subtract(ids)
    }
    
    private static let supportedExtensions: Set<String> = ["mp3", "flac","m4a"]

    /// Recursively collects supported regular audio files (skipping hidden files), sorted naturally by name.
    private func collectAudioURLs(from url: URL) -> [URL] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return [] }

        if !isDir.boolValue {
            return Self.supportedExtensions.contains(url.pathExtension.lowercased()) ? [url] : []
        }

        let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )

        var results: [URL] = []
        while let fileURL = enumerator?.nextObject() as? URL {
            let ext = fileURL.pathExtension.lowercased()
            if Self.supportedExtensions.contains(ext) {
                let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey])
                if values?.isRegularFile != false {
                    results.append(fileURL)
                }
            }
        }

        return results.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
    }
    
    @State private var saveErrors: [TrackSaveError] = []
    
    
    
    private func openFiles(){
        MediaTagApp.openFilesPanel()
    }
    
    
    // MARK: - Saving & File Renaming

    /// Saves only dirty tracks: renames on disk before writing tags, records per-file errors
    /// without aborting the rest of the batch, yields between tracks for UI progress updates,
    /// and resets undo history after completion since disk writes cannot be undone.
    private func performSave() {
        guard !isSaving else { return }
        
        let dirtyIndices = tracks.indices.filter { tracks[$0].isDirty }
        let total = dirtyIndices.count
        guard total > 0 else { return }
        
        isSaving = true
        savedProgress = 0
        saveErrors.removeAll()
        saveErrorMessage = nil
        
        Task {
            var completed = 0
            var savedCount = 0
            
            for index in dirtyIndices {
                guard tracks.indices.contains(index) else { continue }
                var currentTrack = tracks[index]
                
                do {
                    let resolvedURL = try renameFileIfNeeded(for: currentTrack)
                    if resolvedURL != currentTrack.url {
                        tracks[index].url = resolvedURL
                        currentTrack.url = resolvedURL
                    }
                    
                    let updatedTrack = try await tagStore.saveSingleTrack(currentTrack)
                    tracks[index].url = updatedTrack.url
                    tracks[index].isDirty = updatedTrack.isDirty
                    savedCount += 1
                } catch {
                    let nsError = error as NSError
                    let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
                    print("Save/rename failed for \(currentTrack.url.path): \(error) | domain=\(nsError.domain) code=\(nsError.code) | underlying=\(underlying?.domain ?? "none"):\(underlying?.code ?? 0)")
                    saveErrors.append(
                        TrackSaveError(
                            fileName: currentTrack.url.lastPathComponent,
                            message: "\(error.localizedDescription) (\(nsError.domain) \(nsError.code))"
                        )
                    )
                }
                
                completed += 1
                savedProgress = Double(completed) / Double(total)
                await Task.yield()
            }
            
            /*
            for i in tracks.indices {
                let awSize = tracks[i].artworkData?.count ?? 0
                let awHash = tracks[i].artworkData?.hashValue ?? 0
                let file = tracks[i].fileName ?? "none"
                let stage = "save"
                print("stage: " + stage + " file: " + file + " artwork size: \(awSize)  hash: \(awHash)")
            }
            */
            isSaving = false
            saveErrorMessage = saveErrors.first?.message
            lastActionSummary = saveErrors.isEmpty
            ? "Saved \(savedCount) files"
            : "Saved \(savedCount) of \(total) files (\(saveErrors.count) failed)"
            history.resetAfterSave(
                tracks: tracks,
                selectedIDs: selectedIDs,
                actionSummary: lastActionSummary
            )
        }
    }
    
    /// Renames the underlying file when `track.fileName` differs from disk.
    /// Steps through a temporary UUID name for case-only changes on case-insensitive volumes,
    /// rolling back if the second move fails, and refuses to overwrite existing files.
    private func renameFileIfNeeded(for track: TrackItem) throws -> URL {
        let currentURL = track.url
        let currentName = currentURL.lastPathComponent
        let desiredName = track.fileName ?? ""
        
        guard !desiredName.isEmpty, desiredName != currentName else {
            return currentURL
        }
        
        let directory = currentURL.deletingLastPathComponent()
        let targetURL = directory.appendingPathComponent(desiredName)
        
        // Case-only change on a case-insensitive volume: step through a temporary name
        if currentURL.path.lowercased() == targetURL.path.lowercased() {
            let tempURL = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
            try FileManager.default.moveItem(at: currentURL, to: tempURL)
            do {
                try FileManager.default.moveItem(at: tempURL, to: targetURL)
            } catch {
                try? FileManager.default.moveItem(at: tempURL, to: currentURL)
                throw error
            }
            return targetURL
        }
        
        if FileManager.default.fileExists(atPath: targetURL.path) {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: targetURL.path])
        }
        
        try FileManager.default.moveItem(at: currentURL, to: targetURL)
        return targetURL
    }
    
    
    
    @MainActor
    private func syncSavedFlags(from sourceTracks: [TrackItem]) {
        let dirtyByID = Dictionary(uniqueKeysWithValues: sourceTracks.map { ($0.id, $0.isDirty) })
        for i in tracks.indices {
            if let updatedDirty = dirtyByID[tracks[i].id] {
                tracks[i].isDirty = updatedDirty
            }
        }
    }
    
    // MARK: - Tag Formatting & Undo/Redo

    private func handleApplyTagFormatSteps(_ steps: [TagFormatStep]) {
        let currentOrder = sortedTracks.map(\.id)
        recordTrackEdit(summary: "Formatted \(selectedIDs.count) tracks") { currentTracks in
            TagRenamer.apply(
                steps: steps,
                tracks: &currentTracks,
                selectedIDs: selectedIDs,
                sortedOrder: currentOrder
            )
        }
    }
    
    @State private var history = TrackHistory(maxSnapshots: 30)
    
    private func recordTrackEdit(summary: String, mutate: (inout [TrackItem]) -> Void) {
        history.recordEdit(
            summary: summary,
            currentTracks: &tracks,
            selectedIDs: selectedIDs,
            lastActionSummary: &lastActionSummary,
            mutate: mutate
        )
    }

    private func recordTrackEdit(summary: String, mutate: (inout [TrackItem], inout String) -> Void) {
        history.recordEdit(
            summary: summary,
            currentTracks: &tracks,
            selectedIDs: selectedIDs,
            lastActionSummary: &lastActionSummary,
            mutate: mutate
        )
    }
    
    private func undoTrackEdit() {
        history.undo(
            tracks: &tracks,
            selectedIDs: &selectedIDs,
            lastActionSummary: &lastActionSummary
        )
    }

    private func redoTrackEdit() {
        history.redo(
            tracks: &tracks,
            selectedIDs: &selectedIDs,
            lastActionSummary: &lastActionSummary
        )
    }
    
    // MARK: - External Metadata Application

    /// Applies selected Open Library book fields and cover art to `selectedIDs` as one undoable edit.
    private func applyBookMetadata(
        _ candidate: BookCandidate,
        selection: BookFieldSelection,
        selectedIDs: Set<TrackItem.ID>
    ) {
        let yearString = candidate.firstPublishYear.map(String.init)

        recordTrackEdit(summary: "Apply book metadata") { workingTracks, summary in
            var updatedCount = 0

            for index in workingTracks.indices where selectedIDs.contains(workingTracks[index].id) {
                var changed = false

                if selection.applyAuthor, !candidate.authorName.isEmpty, workingTracks[index].artist != candidate.authorName {
                    workingTracks[index].artist = candidate.authorName
                    changed = true
                }
                if selection.applyAlbumArtist, !candidate.authorName.isEmpty, workingTracks[index].albumArtist != candidate.authorName {
                    workingTracks[index].albumArtist = candidate.authorName
                    changed = true
                }
                if selection.applyAlbum, !candidate.title.isEmpty, workingTracks[index].album != candidate.title {
                    workingTracks[index].album = candidate.title
                    changed = true
                }
                if selection.applyYear, let yearString, workingTracks[index].year != yearString {
                    workingTracks[index].year = yearString
                    changed = true
                }
                if selection.applyComments, let synopsis = candidate.synopsis, !synopsis.isEmpty, workingTracks[index].comment != synopsis {
                    workingTracks[index].comment = synopsis
                    changed = true
                }
                if selection.applyArtwork,
                   let coverData = candidate.squareCoverData,
                   workingTracks[index].artworkData != coverData {
                    workingTracks[index].artworkData = coverData
                    changed = true
                }
                if changed {
                    workingTracks[index].isDirty = true
                    updatedCount += 1
                }
            }

            summary = updatedCount == 1
                ? "Apply book metadata to 1 track"
                : "Apply book metadata to \(updatedCount) tracks"
        }
    }
    
    /// Applies matched MusicBrainz release metadata, accepted track titles, and 500 px square artwork
    /// across `targetTracks` as one undoable edit.
    private func applyAlbumMatchResult(_ result: AlbumMatchResult, to targetTracks: [TrackItem]) {
        let targetIDs = Set(targetTracks.map(\.id))
        
        let resizedArtworkData: Data? = {
            guard let rawArt = result.coverArtData,
                  !rawArt.isEmpty,
                  let image = NSImage(data: rawArt) else {
                return nil
            }
            return ArtworkProcessor.squareJPEGData(from: image, dimension: 500)
        }()

        recordTrackEdit(summary: "Match Album: \(result.release.title)") { workingTracks, summary in
            var updatedCount = 0
            for index in workingTracks.indices where targetIDs.contains(workingTracks[index].id) {
                let trackID = workingTracks[index].id
                
                var didChange = false

                if let newTitle = result.acceptedTitles[trackID], newTitle != workingTracks[index].title {
                    workingTracks[index].title = newTitle
                    didChange = true
                }

                if !result.release.title.isEmpty, workingTracks[index].album != result.release.title {
                    workingTracks[index].album = result.release.title
                    didChange = true
                }

                if !result.release.artistSummary.isEmpty, workingTracks[index].albumArtist != result.release.artistSummary {
                    workingTracks[index].albumArtist = result.release.artistSummary
                    didChange = true
                }

                if !result.release.releaseYear.isEmpty, workingTracks[index].year != result.release.releaseYear {
                    workingTracks[index].year = result.release.releaseYear
                    didChange = true
                }

                if let artData = resizedArtworkData, workingTracks[index].artworkData != artData {
                    workingTracks[index].artworkData = artData
                    didChange = true
                }
                if let genre = result.release.formattedGenres?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !genre.isEmpty,
                   workingTracks[index].genre != genre {
                    workingTracks[index].genre = genre
                    didChange = true
                }

                if let comment = result.release.cleanedAnnotation?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !comment.isEmpty,
                   workingTracks[index].comment != comment {
                    workingTracks[index].comment = comment
                    didChange = true
                }
                if didChange {
                    workingTracks[index].isDirty = true
                    updatedCount += 1
                }
            }
            summary = updatedCount == 1
                ? "Apply album metadata to 1 track"
                : "Apply album metadata to \(updatedCount) tracks"
        }
        
    }
}



