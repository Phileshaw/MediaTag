//
//  AlbumMatcherView.swift
//  MediaTag
//
//  Created by Phil on 15/12/2026.
//
//  Sheet for searching MusicBrainz releases, scoring candidates by duration and
//  metadata similarity, previewing cover art and track diffs, and applying matches.
//

import SwiftUI

// MARK: - View Models

struct ExtraReleaseTrack: Identifiable, Hashable {
    let id: UUID
    let trackNumberLabel: String
    let title: String
    let durationMs: Int?

    init(
        id: UUID = UUID(),
        trackNumberLabel: String,
        title: String,
        durationMs: Int? = nil
    ) {
        self.id = id
        self.trackNumberLabel = trackNumberLabel
        self.title = title
        self.durationMs = durationMs
    }
}

struct ScoredReleaseCandidate: Identifiable {
    let id: String
    let release: MBRelease
    let score: Double
    let matchedTitles: [TrackItem.ID: MatchedTrackTitle]
    let extraReleaseTracks: [ExtraReleaseTrack]

    init(
        id: String,
        release: MBRelease,
        score: Double,
        matchedTitles: [TrackItem.ID: MatchedTrackTitle],
        extraReleaseTracks: [ExtraReleaseTrack] = []
    ) {
        self.id = id
        self.release = release
        self.score = score
        self.matchedTitles = matchedTitles
        self.extraReleaseTracks = extraReleaseTracks
    }
}

struct TrackTitleProposal: Identifiable, Sendable {
    let id: UUID
    let isExtraReleaseTrack: Bool
    let trackNumberLabel: String
    let currentTitle: String
    let proposedTitle: String
    let localDurationMs: Int?
    let mbDurationMs: Int?
    let durationDeltaMs: Int?
    var accepted: Bool

    init(
        id: UUID,
        isExtraReleaseTrack: Bool,
        trackNumberLabel: String,
        currentTitle: String,
        proposedTitle: String,
        localDurationMs: Int? = nil,
        mbDurationMs: Int? = nil,
        durationDeltaMs: Int? = nil,
        accepted: Bool
    ) {
        self.id = id
        self.isExtraReleaseTrack = isExtraReleaseTrack
        self.trackNumberLabel = trackNumberLabel
        self.currentTitle = currentTitle
        self.proposedTitle = proposedTitle
        self.localDurationMs = localDurationMs
        self.mbDurationMs = mbDurationMs
        self.durationDeltaMs = durationDeltaMs
        self.accepted = accepted
    }

    var hasChange: Bool {
        !isExtraReleaseTrack && !proposedTitle.isEmpty && proposedTitle != currentTitle
    }
}

struct AlbumMatchResult: Sendable {
    let release: MBRelease
    let acceptedTitles: [TrackItem.ID: String]
    let coverArtData: Data?
    let genre: String?
    let comment: String?
}



// MARK: - Album Matcher Sheet

struct AlbumMatcherView: View {
    let tracks: [TrackItem]
    let musicBrainzService: MusicBrainzService
    let durationLoader: AudioDurationLoader
    let onApply: (AlbumMatchResult) -> Void
    
    @Environment(\.dismiss) private var dismiss
    
    @State private var albumQuery: String
    @State private var artistQuery: String
    @State private var yearQuery: String
    
    @State private var workingTracks: [TrackItem]
    @State private var candidates: [ScoredReleaseCandidate] = []
    @State private var selectedCandidateID: String?
    @State private var trackProposals: [TrackTitleProposal] = []
    
    @State private var isLoading = false
    @State private var statusMessage = ""
    @State private var errorMessage: String?
    
    @State private var coverArt: CoverArtCheck?
    @State private var applyCoverArt = true
    
    @State private var coverArtChecks: [String: CoverArtCheck] = [:]
    @State private var failedCoverArtIDs: Set<String> = []
    
    
    @State private var isLoadingDetails = false
    @State private var localDurationsMs: [TrackItem.ID: Int] = [:]
    
    @State private var coverArtTask: Task<Void, Never>?
    @State private var isLoadingCoverArt = false
    @State private var shouldUpdateArtwork: Bool = false
    
    @State private var detailLoadTask: Task<Void, Never>?
    
    
    @State private var scrollTargetID: ScoredReleaseCandidate.ID?
    @State private var scrollTrigger = 0
    
    @State private var applyGenre = false
    @State private var editableGenre = ""
    
    @State private var applyComment = false
    @State private var editableComment = ""
    
    @State private var releaseGroupCache = ReleaseGroupCache()

    @State private var isCoverArtInspectorPresented = false
    
    @State private var isArtworkHovered = false

    private var hasArtwork: Bool {
        coverArt != nil
    }
    
    @Environment(InspectorState.self) private var inspectorState
    
    private let matcher = ReleaseMatcher()
    
    private var coverArtNSImage: NSImage? {
        guard let _ = coverArt else { return nil }
        if let data = coverArtData, let image = NSImage(data: data) {
            return image
        }
        return nil
    }

    private var coverArtData: Data? {
        guard let art = coverArt?.data else { return nil }
        return art
    }

    private var coverArtPixelSize: CGSize? {
        guard let art = coverArt else { return nil }
        return CGSize(width: art.width, height: art.height)
    }

    private var suggestedCoverArtName: String {
        guard let art = coverArt else { return "cover" }
        return "cover_\(art.width)x\(art.height)"
    }

    private func copyCoverArtToPasteboard(_ image: NSImage) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let data = coverArtData {
            pb.setData(data, forType: .tiff) // or appropriate UTType/NSPasteboardType if raw JPEG/PNG
        }
        pb.writeObjects([image])
    }
    
    
    init(
        tracks: [TrackItem],
        musicBrainzService: MusicBrainzService = MusicBrainzService(),
        durationLoader: AudioDurationLoader,
        onApply: @escaping (AlbumMatchResult) -> Void
    ) {
        self.tracks = tracks
        self.musicBrainzService = musicBrainzService
        self.durationLoader = durationLoader
        self.onApply = onApply
        
        let first = tracks.first
        _albumQuery = State(initialValue: first?.album == "Unknown Album" ? "" : (first?.album ?? ""))
        _artistQuery = State(initialValue: first?.artist == "Unknown Artist" ? "" : (first?.artist ?? ""))
        _yearQuery = State(initialValue: first?.year ?? "")
        _workingTracks = State(initialValue: tracks)
        
        refreshArtworkDefault()
    }
    
    private var selectedCandidate: ScoredReleaseCandidate? {
        candidates.first { $0.id == selectedCandidateID }
    }
    
    var body: some View {
        VStack(spacing: 0) {
            searchHeader
                .fixedSize(horizontal: false, vertical: true)
            
            Divider()
            
            HSplitView {
                candidatesListPane
                    .frame(minWidth: 210, idealWidth: 240, maxWidth: 280)
                    .frame(maxHeight: .infinity)
                
                detailsAndTracksPane
                    .frame(minWidth: 740, maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            
            Divider()
            
            footerBar
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 1020, height: 680)
        .task {
            await runSearch()
        }
    }
    
    // MARK: - Layout Subviews

    private var searchHeader: some View {
        HStack(spacing: 12) {
            TextField("Album", text: $albumQuery)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await runSearch() } }
            
            TextField("Artist", text: $artistQuery)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await runSearch() } }
            
            TextField("Year", text: $yearQuery)
                .textFieldStyle(.roundedBorder)
                .frame(width: 80)
                .onSubmit { Task { await runSearch() } }
            
            Button {
                Task { await runSearch() }
            } label: {
                Label("Search", systemImage: "magnifyingglass")
            }
            .buttonStyle(.borderedProminent)
            .disabled(isLoading)
        }
        .padding()
    }
    
    private var candidatesListPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Matches (\(candidates.count))")
                .font(.headline)
                .padding(.horizontal)
                .padding(.vertical, 10)
            
            Divider()
            
            if candidates.isEmpty && !isLoading {
                ContentUnavailableView(
                    "No Matching Releases",
                    systemImage: "opticaldisc",
                    description: Text(errorMessage ?? "Adjust album, artist, or year and search again.")
                )
                .frame(maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(candidates, selection: $selectedCandidateID) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.release.title)
                                    .font(.body.weight(.semibold))
                                    .lineLimit(1)
                                Spacer()
                                Text(String(format: "%.1f", item.score))
                                    .font(.caption.monospacedDigit().bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.quaternary, in: Capsule())
                            }
                            
                            Text(item.release.artistSummary)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            
                            HStack(spacing: 8) {
                                if !item.release.releaseYear.isEmpty {
                                    Text(item.release.releaseYear)
                                }
                                if let country = item.release.country {
                                    Text(country)
                                }
                                Text("\(item.release.totalTrackCount) tracks")
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        .tag(item.id)
                        .id(item.id)
                    }
                    .frame(maxHeight: .infinity)
                    .onChange(of: scrollTrigger) { _, _ in
                        guard let targetID = scrollTargetID else { return }
                        DispatchQueue.main.async {
                            proxy.scrollTo(targetID, anchor: .top)
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .onChange(of: selectedCandidateID) { _, _ in
            coverArtTask?.cancel()
            coverArt = nil
            rebuildProposalsForSelection()
            
            guard let release = selectedCandidate?.release else { return }
            coverArtTask = Task {
                await loadCoverArt(for: release)
            }
        }
    }
    
    private var detailsAndTracksPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let candidate = selectedCandidate {
                releaseSummaryCard(candidate.release)
                Divider()
                trackComparisonTable
                    .frame(maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "Select a Release",
                    systemImage: "music.note.list",
                    description: Text("Choose a candidate on the left to inspect its tracklist and title changes.")
                )
            }
        }
        .padding()
    }
    
    private func releaseSummaryCard(_ release: MBRelease) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                coverArtView
                    .frame(width: 88, height: 88)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard coverArtNSImage != nil else { return }
                        isCoverArtInspectorPresented = true
                    }
                    .sheet(isPresented: $isCoverArtInspectorPresented) {
                        if let image = coverArtNSImage {
                            ArtworkInspectorPopoverView(
                                image: image,
                                pixelSize: coverArtPixelSize,
                                suggestedName: suggestedCoverArtName,
                                artworkData: coverArtData,
                                onCopy: { copyCoverArtToPasteboard(image) },
                                onSave: nil
                            )
                        }
                    }

                if let art = coverArt {
                    Text("\(art.width)×\(art.height) \(art.isSquare ? "· Square" : "· Non-square")")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(art.isSquare ? Color.secondary : Color.orange)
                }
                if let size = inspectorState.existingArtworkSize {
                    let minDim = min(size.width, size.height)
                    let isLowRes = minDim < 500
                    Label {
                        Text("Current: \(Int(size.width))×\(Int(size.height))")
                    } icon: {
                        Image(systemName: isLowRes ? "exclamationmark.triangle.fill" : "photo")
                    }
                    .font(.caption)
                    .foregroundStyle(isLowRes ? .orange : .secondary)
                }
                Toggle("Update Artwork", isOn: $applyCoverArt)
                    .font(.caption)
            }
            
            VStack(alignment: .leading, spacing: 4) {
                Text(release.title)
                    .font(.title3.bold())
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                
                Text(release.artistSummary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                
                HStack(spacing: 14) {
                    if !release.releaseYear.isEmpty {
                        Label(release.releaseYear, systemImage: "calendar")
                    }
                    if let format = release.media?.first?.format {
                        Label(format, systemImage: "opticaldisc")
                    }
                    if let status = release.status {
                        Label(status, systemImage: "checkmark.seal")
                    }
                    Label("MBID: \(release.id)", systemImage: "number")
                        .textSelection(.enabled)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 2)

                HStack(spacing: 8) {
                    Toggle("Update Genre", isOn: $applyGenre)
                        .font(.caption)
                        .fixedSize()

                    TextField("Genre", text: $editableGenre)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .frame(maxWidth: .infinity)
                        .disabled(!applyGenre)
                }

                
                
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Update Comment", isOn: $applyComment)
                        .font(.caption)
                    
                    TextField("Comment / cover notes", text: $editableComment, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .lineLimit(2...4)
                        .disabled(!applyComment)
                }
            }
        }
    }
    
    private var trackComparisonTable: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Tracks")
                    .font(.headline)
                Spacer()
                Button("Accept All Changes") {
                    for i in trackProposals.indices where trackProposals[i].hasChange {
                        trackProposals[i].accepted = true
                    }
                }
                .font(.caption)
                
                Button("Clear All") {
                    for i in trackProposals.indices {
                        trackProposals[i].accepted = false
                    }
                }
                .font(.caption)
            }
            
            Table(trackProposals) {
                TableColumn("Accept") { proposal in
                    if proposal.hasChange {
                        Toggle("", isOn: binding(for: proposal.id))
                            .labelsHidden()
                    } else {
                        Image(systemName: "equal")
                            .foregroundStyle(.tertiary)
                    }
                }
                .width(56)
                
                TableColumn("#") { proposal in
                    Text(proposal.trackNumberLabel)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .width(42)
                
                TableColumn("Current Title") { proposal in
                    Text(proposal.currentTitle)
                        .lineLimit(1)
                }
                
                TableColumn("MusicBrainz Title") { proposal in
                    Text(proposal.proposedTitle)
                        .foregroundStyle(proposal.hasChange ? .primary : .secondary)
                        .lineLimit(1)
                }
                
                TableColumn("MediaTag") { proposal in
                    Text(formatDuration(milliseconds: proposal.localDurationMs))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .width(72)
                
                TableColumn("MusicBrainz") { proposal in
                    Text(formatDuration(milliseconds: proposal.mbDurationMs))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .width(84)
                TableColumn("Δ Time") { proposal in
                    if let delta = proposal.durationDeltaMs {
                        let sign = delta >= 0 ? "+" : "-"
                        let seconds = Double(abs(delta)) / 1000.0
                        Text(String(format: "%@%.1fs", sign, seconds))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(abs(delta) <= 3000 ? Color.secondary : Color.orange)
                    } else {
                        Text("—")
                            .foregroundStyle(.tertiary)
                    }
                }
                .width(68)
            }
        }
    }
    
    
    @ViewBuilder
    private var coverArtView: some View {
        Group {
            if let art = coverArt {
                Image(nsImage: art.image)
                    .resizable()
                    .scaledToFit()
            } else if isLoadingCoverArt {
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(.quaternary)
                    ProgressView()
                        .controlSize(.small)
                }
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(.quaternary)
                    Image(systemName: "opticaldisc")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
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
        .onChange(of: coverArt) { _, newImage in
            if newImage == nil {
                updateArtworkHover(false)
            }
        }
        .onDisappear {
            updateArtworkHover(false)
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
    
    private func formatDuration(seconds: TimeInterval?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "–" }
        let totalSeconds = Int(seconds.rounded())
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
    
    private func formatDuration(milliseconds: Int?) -> String {
        guard let ms = milliseconds, ms > 0 else { return "–" }
        return formatDuration(seconds: TimeInterval(ms) / 1000.0)
    }
    
    private var footerBar: some View {
        HStack {
            if isLoading {
                ProgressView()
                    .controlSize(.small)
            }
            Text(statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
            
            Spacer()
            
            Button("Cancel") {
                dismiss()
            }
            
            Button("Apply Selected") {
                guard let candidate = selectedCandidate else { return }
                let acceptedMap = Dictionary(
                    uniqueKeysWithValues: trackProposals
                        .filter { $0.accepted && $0.hasChange }
                        .map { ($0.id, $0.proposedTitle) }
                )
                let selectedArtData = applyCoverArt ? coverArt?.data : nil
                
                let selectedGenre = applyGenre
                    ? editableGenre.trimmingCharacters(in: .whitespacesAndNewlines)
                    : nil
                let selectedComment = applyComment
                    ? editableComment.trimmingCharacters(in: .whitespacesAndNewlines)
                    : nil
                
                
                onApply(
                    AlbumMatchResult(
                        release: candidate.release,
                        acceptedTitles: acceptedMap,
                        coverArtData: selectedArtData,
                        genre: (selectedGenre?.isEmpty == false) ? selectedGenre : nil,
                        comment: (selectedComment?.isEmpty == false) ? selectedComment : nil
                    )
                )
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .disabled(selectedCandidate == nil)
        }
        .padding()
    }
    
    private func binding(for id: TrackItem.ID) -> Binding<Bool> {
        Binding(
            get: { trackProposals.first { $0.id == id }?.accepted ?? false },
            set: { newValue in
                if let idx = trackProposals.firstIndex(where: { $0.id == id }) {
                    trackProposals[idx].accepted = newValue
                }
            }
        )
    }
    
    // MARK: - Search & Detail Loading

    private func loadMissingDurationsIfNeeded() async {
        let missing = workingTracks.filter { $0.durationMs == nil }
        guard !missing.isEmpty else { return }
        
        statusMessage = "Reading durations for \(missing.count) tracks…"
        let loaded = await durationLoader.durationsByID(for: missing)
        for index in workingTracks.indices {
            if let ms = loaded[workingTracks[index].id] {
                workingTracks[index].durationMs = ms
                localDurationsMs[workingTracks[index].id] = ms
            }
        }
    }
    
    private func loadCoverArt(for release: MBRelease) async {
        coverArt = nil
        isLoadingCoverArt = true
        defer { isLoadingCoverArt = false }
        
        guard let data = await musicBrainzService.fetchCoverArt(
            releaseID: release.id,
            releaseGroupID: release.releaseGroup?.id
        ) else { return }
        
        if Task.isCancelled { return }
        
        let check = CoverArtCheck(data: data)
        if Task.isCancelled { return }
        coverArt = check
    }
    
    private func refreshArtworkDefault() {
        let hasArtwork = workingTracks.contains { data in
            guard let bytes = data.artworkData else { return false }
            return !bytes.isEmpty
        }
        shouldUpdateArtwork = !hasArtwork
    }
    
    private func runSearch() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        
        await loadMissingDurationsIfNeeded()
        
        statusMessage = "Searching MusicBrainz…"
        do {
            let rawReleases = try await musicBrainzService.searchReleases(
                album: albumQuery,
                artist: artistQuery.isEmpty ? nil : artistQuery
            )
            
            let inputs = workingTracks.map {
                TrackDurationInput(
                    id: $0.id,
                    currentTitle: $0.title ?? "",
                    durationMs: $0.durationMs,
                    discNumber: $0.discNumber,
                    trackNumber: $0.trackNumber.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                )
            }
            
            // Score all candidates and sort descending
            let rankedMatches = matcher.rankSearchCandidates(
                for: inputs,
                queryAlbum: albumQuery,
                queryArtist: artistQuery,
                queryYear: yearQuery,
                in: rawReleases
            )
            
            var scored: [ScoredReleaseCandidate] = rankedMatches.map { match in
                ScoredReleaseCandidate(
                    id: match.release.id,
                    release: match.release,
                    score: match.score,
                    matchedTitles: match.matchedTitles
                )
            }
            
            scored.sort { $0.score > $1.score }
            candidates = scored
            selectedCandidateID = scored.first?.id
            rebuildProposalsForSelection()
            statusMessage = scored.isEmpty ? "No matches found." : "Found \(scored.count) candidates."
            
            
        } catch {
            errorMessage = error.localizedDescription
            candidates = []
            trackProposals = []
            statusMessage = "Search failed."
        }
    }
    
    
    
    
    private func rebuildProposalsForSelection() {
        detailLoadTask?.cancel()

        guard let candidate = selectedCandidate else {
            trackProposals = []
            return
        }

        if !candidate.matchedTitles.isEmpty || !candidate.extraReleaseTracks.isEmpty {
            applyProposals(from: candidate)
            return
        }

        let candidateID = candidate.id
        isLoadingDetails = true

        detailLoadTask = Task {
            do {
                var fullRelease = try await musicBrainzService.fetchReleaseDetails(releaseID: candidateID)
                try Task.checkCancellation()

                let needsGenres = fullRelease.genres?.isEmpty ?? true

                if let rgID = fullRelease.releaseGroup?.id,
                   let rg = try await releaseGroupIfNeeded(id: rgID) {
                    if needsGenres {
                        fullRelease.genres = rg.genres
                    }
                    if let wiki = try await wikiSummaryIfNeeded(for: rgID, relations: rg.relations),
                       !wiki.isEmpty {
                        fullRelease.annotation = wiki
                    }
                }

                let inputs = makeTrackDurationInputs()
                let matcher = ReleaseMatcher()

                guard let fullMatch = matcher.matchFullRelease(
                    fullRelease,
                    for: inputs,
                    queryAlbum: albumQuery,
                    queryArtist: artistQuery,
                    queryYear: yearQuery
                ) else {
                    await MainActor.run {
                        guard selectedCandidateID == candidateID else { return }
                        isLoadingDetails = false
                        trackProposals = []
                    }
                    return
                }

                let matchedTitleSet = Set(fullMatch.matchedTitles.values.map { $0.title.lowercased() })
                let mediaList = fullMatch.release.media ?? fullRelease.media ?? []

                let extras: [ExtraReleaseTrack] = mediaList.enumerated().flatMap { discIdx, medium in
                    (medium.tracks ?? []).enumerated().compactMap { trackIdx, mbTrack in
                        let rawTitle = mbTrack.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        let title = rawTitle.isEmpty
                            ? (mbTrack.recording?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            : rawTitle
                        guard !title.isEmpty, !matchedTitleSet.contains(title.lowercased()) else {
                            return nil
                        }

                        let num = mbTrack.number ?? "\(trackIdx + 1)"
                        let label = mediaList.count > 1 ? "\(discIdx + 1).\(num)" : num
                        let ms = mbTrack.length ?? mbTrack.recording?.length

                        return ExtraReleaseTrack(
                            trackNumberLabel: label,
                            title: title,
                            durationMs: ms
                        )
                    }
                }

                try Task.checkCancellation()

                await MainActor.run {
                    let updated = ScoredReleaseCandidate(
                        id: candidateID,
                        release: fullMatch.release,
                        score: fullMatch.score,
                        matchedTitles: fullMatch.matchedTitles,
                        extraReleaseTracks: extras
                    )
                    if let idx = candidates.firstIndex(where: { $0.id == candidateID }) {
                        candidates[idx] = updated
                    }
                    candidates.sort { $0.score > $1.score }

                    guard selectedCandidateID == candidateID else { return }

                    isLoadingDetails = false
                    focusCandidateInList(candidateID)
                    applyProposals(from: updated)

                    editableGenre = fullRelease.formattedGenres ?? ""
                    applyGenre = !editableGenre.isEmpty

                    editableComment = fullRelease.cleanedAnnotation ?? ""
                    applyComment = !editableComment.isEmpty
                }

            } catch is CancellationError {
                // Superseded by a newer selection
            } catch {
                await MainActor.run {
                    guard selectedCandidateID == candidateID else { return }
                    isLoadingDetails = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
    
    private func focusCandidateInList(_ id: ScoredReleaseCandidate.ID?) {
        guard let id else { return }
        scrollTargetID = id
        scrollTrigger += 1
    }
    
    private func parseLeadingInt(_ raw: String?) -> Int? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        let digits = raw.prefix { $0.isNumber }
        return Int(digits)
    }
    
    private func makeTrackDurationInputs() -> [TrackDurationInput] {
        workingTracks.map { track in
            TrackDurationInput(
                id: track.id,
                currentTitle: track.title ?? "",
                durationMs: localDurationsMs[track.id],
                discNumber: track.discNumber,
                trackNumber: parseLeadingInt(track.trackNumber)
            )
        }
    }
    
    /// Builds editable title proposals for local tracks and appends unmatched release tracks as read-only rows.
    private func applyProposals(from candidate: ScoredReleaseCandidate) {
        var proposals: [TrackTitleProposal] = workingTracks.enumerated().map { idx, track in
            let matchInfo = candidate.matchedTitles[track.id]
            let current = track.title ?? ""
            let proposed = matchInfo?.title ?? current
            let hasDiff = !proposed.isEmpty && proposed != current
            let numLabel = track.trackNumber.map { "\($0)" } ?? "\(idx + 1)"
            
            let localMs = localDurationsMs[track.id] ?? track.durationMs
            let deltaMs = matchInfo?.durationDeltaMs
            let mbMs: Int? = {
                guard let localMs, let deltaMs else { return nil }
                return max(0, localMs + deltaMs)
            }()
            
            return TrackTitleProposal(
                id: track.id,
                isExtraReleaseTrack: false,
                trackNumberLabel: numLabel,
                currentTitle: current,
                proposedTitle: proposed,
                localDurationMs: localMs,
                mbDurationMs: mbMs,
                durationDeltaMs: deltaMs,
                accepted: hasDiff
            )
        }
        
        // Append extra tracks present on the MusicBrainz release but missing locally
        for extra in candidate.extraReleaseTracks { // or unmatched MB tracks
            proposals.append(
                TrackTitleProposal(
                    id: extra.id,
                    isExtraReleaseTrack: true,
                    trackNumberLabel: extra.trackNumberLabel,
                    currentTitle: "Missing locally",
                    proposedTitle: extra.title,
                    localDurationMs: nil,
                    mbDurationMs: extra.durationMs,
                    durationDeltaMs: nil,
                    accepted: false
                )
            )
        }
        
        trackProposals = proposals
    }
    
    // MARK: - Release Group Cache & Wikipedia Resolution

    /// Caches release-group lookups and Wikipedia summaries per session (including negative nil hits).
    @MainActor
    private final class ReleaseGroupCache {
        private var lookups: [String: MBReleaseGroupLookup?] = [:]
        private var summaries: [String: String?] = [:]

        func lookup(for id: String) -> (hit: Bool, value: MBReleaseGroupLookup?) {
            guard let entry = lookups[id] else { return (false, nil) }
            return (true, entry)
        }

        func storeLookup(_ value: MBReleaseGroupLookup?, for id: String) {
            lookups[id] = value
        }

        func summary(for id: String) -> (hit: Bool, value: String?) {
            guard let entry = summaries[id] else { return (false, nil) }
            return (true, entry)
        }

        func storeSummary(_ value: String?, for id: String) {
            summaries[id] = value
        }

        func removeAll() {
            lookups.removeAll()
            summaries.removeAll()
        }
    }
    
    
    private func releaseGroupIfNeeded(id rgID: String?) async throws -> MBReleaseGroupLookup? {
        guard let rgID, !rgID.isEmpty else { return nil }

        let cached = await MainActor.run { releaseGroupCache.lookup(for: rgID) }
        if cached.hit {
            return cached.value
        }

        try Task.checkCancellation()
        let fetched = try? await musicBrainzService.fetchReleaseGroup(releaseGroupID: rgID)
        try Task.checkCancellation()

        await MainActor.run {
            releaseGroupCache.storeLookup(fetched, for: rgID)
        }
        return fetched
    }

    private func wikiSummaryIfNeeded(for rgID: String?, relations: [MBRelation]?) async throws -> String? {
        guard let rgID, !rgID.isEmpty else { return nil }

        let cached = await MainActor.run { releaseGroupCache.summary(for: rgID) }
        if cached.hit {
            return cached.value
        }

        var resolvedSummary: String?
        if let target = wikiTarget(from: relations) {
            try Task.checkCancellation()
            switch target {
            case .wikipediaTitle(let title):
                resolvedSummary = await musicBrainzService.fetchWikipediaSummary(pageTitle: title)
            case .wikidataID(let qid):
                if let title = await musicBrainzService.fetchWikidataEnglishTitle(qid: qid) {
                    try Task.checkCancellation()
                    resolvedSummary = await musicBrainzService.fetchWikipediaSummary(pageTitle: title)
                }
            }
        }

        try Task.checkCancellation()
        await MainActor.run {
            releaseGroupCache.storeSummary(resolvedSummary, for: rgID)
        }
        return resolvedSummary
    }
    ///*****************
    /// Wikipedia Stuff
    ///****************
    
    struct WikipediaSummary: Decodable {
        let title: String
        let description: String? // e.g., "1973 studio album by Pink Floyd"
        let extract: String?     // Full lead paragraph(s) in plain text
    }
    
    
    
    private func wikiTarget(from relations: [MBRelation]?) -> WikiTarget? {
        guard let relations else { return nil }
        
        var fallbackWikidataID: String?
        
        for relation in relations {
            guard let rawURL = relation.url?.resource,
                  let url = URL(string: rawURL) else {
                continue
            }
            
            let host = url.host()?.lowercased() ?? ""
            
            // Prefer English Wikipedia first
            if relation.type == "wikipedia" || host.hasSuffix("wikipedia.org") {
                if host == "en.wikipedia.org" || host.hasSuffix(".wikipedia.org") {
                    if let title = wikipediaPageTitle(from: url), host == "en.wikipedia.org" {
                        return .wikipediaTitle(title)
                    }
                }
            }
            
            // Keep Wikidata Q-ID as a fallback
            if fallbackWikidataID == nil,
               (relation.type == "wikidata" || host.contains("wikidata.org")) {
                let lastSegment = url.lastPathComponent
                if lastSegment.hasPrefix("Q"), lastSegment.dropFirst().allSatisfy(\.isNumber) {
                    fallbackWikidataID = lastSegment
                }
            }
        }
        
        if let qid = fallbackWikidataID {
            return .wikidataID(qid)
        }
        return nil
    }
    
    private func wikipediaPageTitle(from url: URL) -> String? {
        // Handles URLs like https://en.wikipedia.org/wiki/The_Dark_Side_of_the_Moon
        let parts = url.pathComponents
        guard let wikiIndex = parts.firstIndex(of: "wiki"),
              parts.indices.contains(wikiIndex + 1) else {
            return nil
        }
        return parts[wikiIndex + 1].removingPercentEncoding ?? parts[wikiIndex + 1]
    }

    
}
