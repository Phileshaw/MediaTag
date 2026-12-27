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

struct BookInfoSheet: View {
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
                            AsyncImage(url: candidate.coverURL) { phase in
                                switch phase {
                                case .success(let image):
                                    image
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                case .failure:
                                    Image(systemName: "book")
                                        .font(.largeTitle)
                                        .foregroundStyle(.secondary)
                                case .empty:
                                    ProgressView()
                                @unknown default:
                                    EmptyView()
                                }
                            }
                            .frame(width: 72, height: 104)
                            .background(Color.secondary.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: 6))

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
                                        if hasText {
                                            fieldSelection.applyGenre = true
                                        } else {
                                            fieldSelection.applyGenre = false
                                        }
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
                                    if hasText {
                                        fieldSelection.applyComments = true
                                    } else {
                                        fieldSelection.applyComments = false
                                    }
                                }
                        }
                        .toggleStyle(.checkbox)

                    }
                    .padding(16)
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
    private var footerBar: some View {
        HStack {
            Spacer()
            Button("Apply to Selected Tracks") {
                guard var candidate = selectedCandidate else { return }

                let trimmedGenre = editableGenre.trimmingCharacters(in: .whitespacesAndNewlines)
                candidate.genre = trimmedGenre.isEmpty ? nil : trimmedGenre

                let trimmedSynopsis = editableSynopsis.trimmingCharacters(in: .whitespacesAndNewlines)
                candidate.synopsis = trimmedSynopsis.isEmpty ? nil : trimmedSynopsis

                onApply(candidate, fieldSelection)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .disabled(selectedCandidate == nil)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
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

    private func loadSynopsis(forCandidateID id: BookCandidate.ID) async {
        guard let index = candidates.firstIndex(where: { $0.id == id }) else { return }
        if candidates[index].synopsis != nil { return }

        let workKey = candidates[index].workKey
        isLoadingSynopsis = true
        defer { isLoadingSynopsis = false }

        do {
            let text = try await service.fetchSynopsis(forWorkKey: workKey)
            if let currentIndex = candidates.firstIndex(where: { $0.id == id }) {
                candidates[currentIndex].synopsis = text
                if text == nil || text?.isEmpty == true {
                    fieldSelection.applyComments = false
                }
            }
        } catch {
            // Leave synopsis nil on failure without breaking selection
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
                   let squared = CoverCanvasProcessor.squareJPEGData(from: nsImage) {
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
    


    // MARK: - Square Cover Canvas

    /// Centers a rectangular book cover on a square JPEG filled with its alpha-weighted average color.
    enum CoverCanvasProcessor {
        static func squareJPEGData(
            from image: NSImage,
            backgroundColor: NSColor? = nil,
            jpegQuality: CGFloat = 0.88
        ) -> Data? {
            guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                return nil
            }

            let sourceWidth = cgImage.width
            let sourceHeight = cgImage.height
            guard sourceWidth > 0, sourceHeight > 0 else { return nil }

            let fillColor = backgroundColor
                ?? dominantColor(from: cgImage)
                ?? .white

            let side = max(sourceWidth, sourceHeight)
            let xOffset = CGFloat(side - sourceWidth) / 2.0
            let yOffset = CGFloat(side - sourceHeight) / 2.0

            guard let bitmapRep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: side,
                pixelsHigh: side,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else {
                return nil
            }

            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }

            guard let context = NSGraphicsContext(bitmapImageRep: bitmapRep) else {
                return nil
            }
            NSGraphicsContext.current = context

            fillColor.setFill()
            NSRect(x: 0, y: 0, width: side, height: side).fill()

            context.cgContext.draw(
                cgImage,
                in: CGRect(x: xOffset, y: yOffset, width: CGFloat(sourceWidth), height: CGFloat(sourceHeight))
            )

            context.flushGraphics()

            return bitmapRep.representation(
                using: .jpeg,
                properties: [.compressionFactor: jpegQuality]
            )
        }
        
        static func dominantColor(from cgImage: CGImage, sampleSize: Int = 24) -> NSColor? {
            let width = max(1, sampleSize)
            let height = max(1, sampleSize)
            
            guard let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return nil
            }
            
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            
            guard let pixelData = context.data else { return nil }
            let bytes = pixelData.bindMemory(to: UInt8.self, capacity: width * height * 4)
            
            var totalR: Double = 0
            var totalG: Double = 0
            var totalB: Double = 0
            var totalWeight: Double = 0
            
            for i in stride(from: 0, to: width * height * 4, by: 4) {
                let a = Double(bytes[i + 3]) / 255.0
                if a < 0.05 { continue }
                
                // Un-premultiply if needed, then weight by alpha
                let r = Double(bytes[i]) / a
                let g = Double(bytes[i + 1]) / a
                let b = Double(bytes[i + 2]) / a
                
                totalR += r * a
                totalG += g * a
                totalB += b * a
                totalWeight += a
            }
            
            guard totalWeight > 0 else { return nil }
            
            let sampled = NSColor(
                red: CGFloat((totalR / totalWeight) / 255.0),
                green: CGFloat((totalG / totalWeight) / 255.0),
                blue: CGFloat((totalB / totalWeight) / 255.0),
                alpha: 1.0
            )

            return sampled.boostingSaturation(by: 1.25)
        }
    }
}

extension NSColor {
    func boostingSaturation(by factor: CGFloat = 1.25, minimumSaturation: CGFloat = 0.0) -> NSColor {
        guard let hsb = usingColorSpace(.deviceRGB) ?? usingColorSpace(.sRGB) else {
            return self
        }

        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0

        hsb.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)

        let boostedSaturation = min(max(saturation * factor, minimumSaturation), 1.0)
        return NSColor(
            hue: hue,
            saturation: boostedSaturation,
            brightness: brightness,
            alpha: alpha
        )
    }
}
