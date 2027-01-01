//
//  BookInfoSheet.swift
//  MediaTag
//
//  Created by Phil on 14/12/2026.
//
//  Sheet for searching Open Library for audiobook metadata, selecting which
//  fields/subjects to apply, and padding rectangular book covers onto a square
//  canvas colored from the cover's dominant tone.
//

import SwiftUI

// MARK: - Book Lookup Sheet

struct BookInfoView: View {
    let initialAuthor: String
    let initialAlbum: String
    let onApply: (BookCandidate, BookFieldSelection) -> Void
    
    @Environment(\.dismiss) private var dismiss
    
    @State private var authorQuery: String
    @State private var albumQuery: String
    @State private var candidates: [BookCandidate] = []
    @State private var selectedCandidateID: BookCandidate.ID?
    @State private var fieldSelection = BookFieldSelection()
    @State private var isSearching = false
    @State private var isLoadingSynopsis = false
    @State private var errorMessage: String?
    @State private var editableGenre: String = ""
    @State private var editableSynopsis: String = ""
    
    private let service = OpenLibraryService()
    
    
    @State private var detailCoverImage: NSImage?
    @State private var detailCoverData: Data?
    @State private var isLoadingDetailCover = false
    @State private var isDetailCoverInspectorPresented = false
    
    @State private var isArtworkHovered = false

    private var hasArtwork: Bool {
        detailCoverImage != nil
    }
    
    init(
        initialAuthor: String,
        initialAlbum: String,
        onApply: @escaping (BookCandidate, BookFieldSelection) -> Void
    ) {
        self.initialAuthor = initialAuthor
        self.initialAlbum = initialAlbum
        self.onApply = onApply
        _authorQuery = State(initialValue: initialAuthor)
        _albumQuery = State(initialValue: initialAlbum)
    }
    
    private var selectedCandidate: BookCandidate? {
        candidates.first { $0.id == selectedCandidateID }
    }
    
    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            searchBar
            Divider()
            
            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                Divider()
            }
            
            HSplitView {
                resultsList
                    .frame(minWidth: 280, idealWidth: 320)
                
                detailAndApplyPane
                    .frame(minWidth: 340, idealWidth: 400)
            }
            
            Divider()
            footerBar
        }
        .frame(minWidth: 680, idealWidth: 760, minHeight: 460, idealHeight: 540)
        .onChange(of: selectedCandidateID) { _, newID in
            guard let newID else {
                editableGenre = ""
                return
            }
            editableGenre = selectedCandidate?.genre ?? ""
            Task { await loadWorkDetails(forCandidateID: newID) }
        }
    }
    
    private var headerBar: some View {
        HStack {
            Text("Book Lookup (Open Library)")
                .font(.headline)
            Spacer()
            Button("Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
    
    private var searchBar: some View {
        HStack(spacing: 12) {
            LabeledContent("Author") {
                TextField("Author", text: $authorQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await runSearch() } }
            }
            .frame(maxWidth: 240)
            
            LabeledContent("Album / Title") {
                TextField("Album or title", text: $albumQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await runSearch() } }
            }
            
            Button {
                Task { await runSearch() }
            } label: {
                if isSearching {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text("Search")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isSearching || (authorQuery.trimmingCharacters(in: .whitespaces).isEmpty && albumQuery.trimmingCharacters(in: .whitespaces).isEmpty))
        }
        .padding(12)
    }
    
    private var resultsList: some View {
        List(candidates, selection: $selectedCandidateID) { item in
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if !item.authorName.isEmpty {
                        Text(item.authorName)
                    }
                    if let year = item.firstPublishYear {
                        Text("(\(String(year)))")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .padding(.vertical, 3)
            .tag(item.id)
        }
        .overlay {
            if candidates.isEmpty && !isSearching {
                ContentUnavailableView(
                    "No Matches",
                    systemImage: "book.closed",
                    description: Text("Enter an author or album title and click Search.")
                )
            }
        }
    }
    
    private var detailAndApplyPane: some View {
        Group {
            if let candidate = selectedCandidate {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top, spacing: 12) {
                            Group {
                                if let image = detailCoverImage {
                                    Image(nsImage: image)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                } else if isLoadingDetailCover {
                                    ProgressView()
                                } else {
                                    Image(systemName: "book")
                                        .font(.largeTitle)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: 72, height: 104)
                            .background(Color.secondary.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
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
                                .onChange(of: detailCoverImage) { _, newImage in
                                    if newImage == nil {
                                        updateArtworkHover(false)
                                    }
                                }
                                .onDisappear {
                                    updateArtworkHover(false)
                                }
                            
                            
                            .onTapGesture {
                                guard detailCoverImage != nil else { return }
                                isDetailCoverInspectorPresented = true
                            }
                            .sheet(isPresented: $isDetailCoverInspectorPresented) {
                                if let image = detailCoverImage {
                                    let rep = image.representations.first
                                    let pixelSize = rep.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) }
                                    ArtworkInspectorPopoverView(
                                        image: image,
                                        pixelSize: pixelSize,
                                        suggestedName: candidate.title,
                                        artworkData: detailCoverData,
                                        onCopy: {
                                            let pb = NSPasteboard.general
                                            pb.clearContents()
                                            pb.writeObjects([image])
                                        },
                                        onSave: nil
                                    )
                                }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text(candidate.title)
                                    .font(.title3.bold())
                                Text(candidate.authorName.isEmpty ? "Unknown Author" : candidate.authorName)
                                    .foregroundStyle(.secondary)
                                if let year = candidate.firstPublishYear {
                                    Text("First published: \(String(year))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        Divider()

                        Text("Fields to Apply")
                            .font(.subheadline.weight(.semibold))

                        VStack(alignment: .leading, spacing: 8) {
                            Toggle("Author: \(candidate.authorName.isEmpty ? "—" : candidate.authorName)", isOn: $fieldSelection.applyAuthor)
                                .disabled(candidate.authorName.isEmpty)

                            Toggle("Album Artist: \(candidate.authorName.isEmpty ? "—" : candidate.authorName)", isOn: $fieldSelection.applyAlbumArtist)
                                .disabled(candidate.authorName.isEmpty)

                            Toggle("Album: \(candidate.title)", isOn: $fieldSelection.applyAlbum)

                            Toggle(
                                "Year: \(candidate.firstPublishYear.map(String.init) ?? "—")",
                                isOn: $fieldSelection.applyYear
                            )
                            .disabled(candidate.firstPublishYear == nil)

                            Toggle("Artwork (Square Canvas)", isOn: $fieldSelection.applyArtwork)
                                .disabled(candidate.squareCoverData == nil)

                            HStack(spacing: 8) {
                                Toggle("Genre:", isOn: $fieldSelection.applyGenre)
                                    .disabled(editableGenre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                                TextField("Enter or choose subject", text: $editableGenre)
                                    .textFieldStyle(.roundedBorder)
                                    .onChange(of: editableGenre) { _, newValue in
                                        let hasText = !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        fieldSelection.applyGenre = hasText
                                    }

                                if !candidate.subjects.isEmpty {
                                    Menu {
                                        ForEach(candidate.subjects, id: \.self) { subject in
                                            Button(subject) {
                                                editableGenre = subject
                                                fieldSelection.applyGenre = true
                                            }
                                        }
                                    } label: {
                                        Label("Subjects", systemImage: "list.bullet")
                                            .labelStyle(.iconOnly)
                                    }
                                    .menuStyle(.borderlessButton)
                                    .fixedSize()
                                    .help("Choose from Open Library subjects")
                                }
                            }

                            HStack {
                                Toggle("Comments (Synopsis)", isOn: $fieldSelection.applyComments)
                                    .toggleStyle(.checkbox)
                                    .disabled(editableSynopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                                if isLoadingSynopsis {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                            }

                            TextEditor(text: $editableSynopsis)
                                .font(.callout)
                                .frame(minHeight: 90, maxHeight: 150)
                                .padding(4)
                                .background(Color(nsColor: .textBackgroundColor))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(Color.secondary.opacity(0.35), lineWidth: 1)
                                )
                                .onChange(of: editableSynopsis) { _, newValue in
                                    let hasText = !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    fieldSelection.applyComments = hasText
                                }
                                .onChange(of: selectedCandidateID) { _, _ in
                                    let initialSynopsis = selectedCandidate?.synopsis ?? ""
                                    editableSynopsis = initialSynopsis
                                    fieldSelection.applyComments = !initialSynopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                }
                        }
                        .toggleStyle(.checkbox)
                    }
                    .padding(16)
                }
                .task(id: selectedCandidateID) {
                    isDetailCoverInspectorPresented = false
                    detailCoverImage = nil
                    detailCoverData = nil

                    if let squareData = candidate.squareCoverData,
                       let squareImage = NSImage(data: squareData) {
                        detailCoverData = squareData
                        detailCoverImage = squareImage
                        isLoadingDetailCover = false
                        return
                    }

                    guard candidate.coverURL != nil else {
                        isLoadingDetailCover = false
                        return
                    }

                    isLoadingDetailCover = true
                    if let loaded = await BookCoverLoader.shared.load(from: candidate.coverURL) {
                        detailCoverData = loaded.data
                        detailCoverImage = loaded.image
                    }
                    isLoadingDetailCover = false
                }
            } else {
                ContentUnavailableView(
                    "Select a Match",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("Choose a result on the left to inspect its details and choose which tags to apply.")
                )
            }
        }
    }
    
    private func updateArtworkHover(_ shouldShowHand: Bool) {
        guard shouldShowHand != isArtworkHovered else { return }
        isArtworkHovered = shouldShowHand
        if shouldShowHand {
            NSCursor.pointingHand.push()
        } else {
            NSCursor.pop()
        }
    }
    
    private var footerBar: some View {
        HStack {
            Spacer()
            Button("Apply to Selected Tracks") {
                guard var candidate = selectedCandidate else { return }
                
                let trimmedGenre = editableGenre.trimmingCharacters(in: .whitespacesAndNewlines)
                candidate.genre = trimmedGenre.isEmpty ? nil : trimmedGenre
                
                let trimmedSynopsis = editableSynopsis.trimmingCharacters(in: .whitespacesAndNewlines)
                candidate.synopsis = trimmedSynopsis.isEmpty ? nil : trimmedSynopsis
                
                fieldSelection.synopsisOverride = trimmedSynopsis.isEmpty ? nil : trimmedSynopsis
                
                onApply(candidate, fieldSelection)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .disabled(selectedCandidate == nil)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
    
    
    @MainActor
    final class BookCoverLoader {
        static let shared = BookCoverLoader()

        private let cache = NSCache<NSURL, CachedCover>()

        private final class CachedCover {
            let data: Data
            let image: NSImage
            init(data: Data, image: NSImage) {
                self.data = data
                self.image = image
            }
        }

        func load(from url: URL?) async -> (image: NSImage, data: Data)? {
            guard let url else { return nil }
            if let cached = cache.object(forKey: url as NSURL) {
                return (cached.image, cached.data)
            }
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = NSImage(data: data) else {
                return nil
            }
            cache.setObject(CachedCover(data: data, image: image), forKey: url as NSURL)
            return (image, data)
        }
    }
    // MARK: - Network Loading
    
    private func runSearch() async {
        errorMessage = nil
        isSearching = true
        defer { isSearching = false }
        
        do {
            let results = try await service.searchBooks(title: albumQuery, author: authorQuery)
            candidates = results
            selectedCandidateID = results.first?.id
        } catch {
            errorMessage = error.localizedDescription
            candidates = []
            selectedCandidateID = nil
        }
    }

    private func loadWorkDetails(forCandidateID id: BookCandidate.ID) async {
        guard let index = candidates.firstIndex(where: { $0.id == id }) else { return }
        if candidates[index].synopsis != nil && !candidates[index].subjects.isEmpty { return }
        
        let workKey = candidates[index].workKey
        isLoadingSynopsis = true
        defer { isLoadingSynopsis = false }
        
        do {
            let details = try await service.fetchWorkDetails(forWorkKey: workKey)
            if let currentIndex = candidates.firstIndex(where: { $0.id == id }) {
                candidates[currentIndex].synopsis = details.synopsis
                candidates[currentIndex].subjects = details.subjects
                
                let best = OpenLibraryService.bestGenre(from: details.subjects)
                if candidates[currentIndex].genre == nil {
                    candidates[currentIndex].genre = best
                }
                if selectedCandidateID == id, editableGenre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    editableGenre = candidates[currentIndex].genre ?? ""
                }
                if (details.synopsis ?? "").isEmpty {
                    fieldSelection.applyComments = false
                }
            }
            if let coverURL = candidates[index].coverURL {
                if let (imageData, response) = try? await URLSession.shared.data(from: coverURL),
                   let http = response as? HTTPURLResponse,
                   (200...299).contains(http.statusCode),
                   let nsImage = NSImage(data: imageData),
                   let squared = ArtworkProcessor.squareJPEGData(from: nsImage, dimension: 500) {
                    if let currentIndex = candidates.firstIndex(where: { $0.id == id }) {
                        candidates[currentIndex].squareCoverData = squared
                    }
                }
            }
            
            if selectedCandidateID == id, editableSynopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                editableSynopsis = details.synopsis ?? ""
            }
            let hasSynopsis = !editableSynopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !hasSynopsis {
                fieldSelection.applyComments = false
            }
        } catch {
            // Leave existing fields intact on failure
        }
    }
    
}

   
