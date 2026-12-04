//
//  ContentView.swift
//  MediaTag
//
//  Created by Phil on 27/11/2026.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

private let tagService = ID3TagService()

enum DropMode: String, CaseIterable, Identifiable {
    case replace = "Replace"
    case additive = "Add"
    var id: String { rawValue }
}

private struct SaveActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct RenumberActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

struct ShowTagRenamerKey: FocusedValueKey {
    typealias Value = Binding<Bool>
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
}
struct ContentView: View {
    @State private var tracks: [TrackItem] = []
    @State private var selectedIDs: Set<TrackItem.ID> = []
    @State private var dropMode: DropMode = .replace
    @State private var isTargeted = false
    @State private var lastActionSummary = "Ready — drop MP3s or a folder"
    @State private var sortOrder: [KeyPathComparator<TrackItem>] = [
        .init(\.fileName, order: .forward)
    ]
    @State private var showingRenumberSheet = false
    @State private var startTrackNumber: Int = 1
    @State private var useLeadingZeros: Bool = false
    
    @State private var tagService = ID3TagService()

    @State private var isSaving = false
    @State private var savedProgress: Double = 0
    @State private var saveErrorMessage: String?
    
    @StateObject private var patternStore = TagPatternStore()
    @State private var showingTagRenamer = false
    
    private var sortedTracks: [TrackItem] {
        tracks.sorted(using: sortOrder)
    }
    
    private var selectedTracks: [TrackItem] {
        tracks.filter { selectedIDs.contains($0.id) }
    }
    
    private var hasDirtyTracks: Bool {
        tracks.contains { $0.isDirty }
    }
    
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
                    Button("Track Numbers", systemImage: "list.number") {
                        startTrackNumber = TrackRenumberer.defaultStartNumber(
                            tracks: tracks,
                            selectedIDs: selectedIDs,
                            sortedOrder: sortedTracks.map(\.id)
                        )
                        showingRenumberSheet = true
                    }
                    .disabled(tracks.isEmpty)

                    Button("Save Changes", systemImage: "square.and.arrow.down") {
                        performSave()
                    }
                    .disabled(isSaving || !tracks.contains(where: \.isDirty))
                    
                    if isSaving {
                        ProgressView(value: savedProgress)
                            .padding(.horizontal)
                    }
                }
                ToolbarItem {
                    Button {
                        showingTagRenamer = true
                    } label: {
                        Label("Format Tags", systemImage: "text.badge.plus")
                    }
                    .disabled(selectedTracks.isEmpty) // or tracks.isEmpty if operating on all loaded tracks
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
                    lastActionSummary = TrackRenumberer.apply(
                        tracks: &tracks,
                        selectedIDs: selectedIDs,
                        sortedOrder: sortedTracks.map(\.id),
                        startNumber: start,
                        useLeadingZeros: leadingZeros
                    )
                }
            }
            
            .sheet(isPresented: $showingTagRenamer) {
                TagRenamerSheet(
                    tracks: selectedTracks.isEmpty ? tracks : selectedTracks,
                    patternStore: patternStore
                ) { appliedSteps in
                    // Apply `appliedSteps` to target tracks and write via ID3TagService
                }
            }
            .focusedSceneValue(\.showTagRenamer, $showingTagRenamer)
            
            
        } detail: {
            InspectorPane(
                tracks: $tracks,
                selectedIDs: selectedIDs,
                lastActionSummary: $lastActionSummary
            )
        }
        
        .focusedValue(\.saveAction, hasDirtyTracks ? { performSave() } : nil)
        .focusedValue(\.renumberAction, tracks.isEmpty ? nil : { showingRenumberSheet = true })
        .frame(minWidth: 780, minHeight: 480)
        
        
    }
    
    
    private var dropBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("Drop Mode", selection: $dropMode) {
                    ForEach(DropMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                
                Spacer()
                
                Button("Clear") {
                    tracks.removeAll()
                    selectedIDs.removeAll()
                    lastActionSummary = "Cleared queue"
                }
                .disabled(tracks.isEmpty)
            }
            
            Text("\(tracks.count) files · \(lastActionSummary)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(10)
    }
    
    private var fileList: some View {
        Table(sortedTracks, selection: $selectedIDs, sortOrder: $sortOrder) {
            TableColumn("Filename", value: \.fileName) { track in
                Text(track.fileName)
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
    
    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            guard provider.canLoadObject(ofClass: URL.self) else { continue }

            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }

                DispatchQueue.main.async {
                    ingest(url: url)
                }
            }
        }
        return true
    }


    
    private func ingest(url: URL) {
        let collected = collectMP3URLs(from: url)
        let fallbackTitle = { (fileURL: URL) in
            fileURL.deletingPathExtension().lastPathComponent
        }

        let newItems: [TrackItem] = collected.map { fileURL in
            let meta = tagService.readMetadata(from: fileURL)
            let cleanTitle = (meta.title?.isEmpty == false) ? meta.title! : fallbackTitle(fileURL)
            let cleanArtist = (meta.artist?.isEmpty == false) ? meta.artist! : "Unknown Artist"
            let cleanAlbum = (meta.album?.isEmpty == false) ? meta.album! : "Unknown Album"
            let cleanAlbumArtist = (meta.albumArtist?.isEmpty == false) ? meta.albumArtist! : ""
            let cleanGenre = (meta.genre?.isEmpty == false) ? meta.genre! : ""
            let cleanYear = (meta.year?.isEmpty == false) ? meta.year! : ""
            let cleanComment = (meta.comment?.isEmpty == false) ? meta.comment! : ""
            
            
            return TrackItem(
                url: fileURL,
                title: cleanTitle,
                artist: cleanArtist,
                album: cleanAlbum,
                albumArtist: cleanAlbumArtist,
                genre: cleanGenre,
                year: cleanYear,
                trackNumber: meta.trackNumber,
                discNumber: meta.discNumber,
                comment: cleanComment,
                trackTotal: meta.trackTotal,
                discTotal: meta.discTotal,
                artworkData: meta.artworkData
            )
        }

        if dropMode == .replace {
            tracks = newItems
            selectedIDs = newItems.first.map { [$0.id] } ?? []
            lastActionSummary = "Replaced with \(newItems.count) MP3s"
        } else {
            let existingURLs = Set(tracks.map(\.url))
            let uniqueAdditions = newItems.filter { !existingURLs.contains($0.url) }
            tracks.append(contentsOf: uniqueAdditions)
            lastActionSummary = "Added \(uniqueAdditions.count) MP3s"
        }
    }
    
    private func collectMP3URLs(from url: URL) -> [URL] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return [] }
        
        if !isDir.boolValue {
            return url.pathExtension.lowercased() == "mp3" ? [url] : []
        }
        
        let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )
        
        var results: [URL] = []
        while let fileURL = enumerator?.nextObject() as? URL {
            if fileURL.pathExtension.lowercased() == "mp3" {
                results.append(fileURL)
            }
        }
        return results.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
    
    
    private func performSave() {
        guard !isSaving else { return }

        let dirtyCount = tracks.filter(\.isDirty).count
        guard dirtyCount > 0 else { return }

        isSaving = true
        savedProgress = 0
        saveErrorMessage = nil

        var workingTracks = tracks
        let service = tagService

        Task {
            do {
                let count = try service.saveChanges(tracks: &workingTracks) { completed, total in
                    Task { @MainActor in
                        savedProgress = total > 0 ? Double(completed) / Double(total) : 1.0
                    }
                }
                await MainActor.run {
                    tracks = workingTracks
                    savedProgress = 1.0
                    isSaving = false
                    _ = count
                }
            } catch {
                await MainActor.run {
                    tracks = workingTracks
                    isSaving = false
                    saveErrorMessage = error.localizedDescription
                }
            }
        }
    }
}




#Preview {
    ContentView()
}
