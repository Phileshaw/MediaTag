//
//  TrackSnapshot.swift
//  MediaTag
//
//  Created by Phil on 05/12/2026.
//
//  Snapshot-based undo/redo history for in-memory track list edits.
//

import Foundation

// MARK: - Snapshot

struct TrackSnapshot: Equatable {
    let tracks: [TrackItem]
    let selectedIDs: Set<TrackItem.ID>
    let actionSummary: String
}

// MARK: - Undo / Redo Stack

struct TrackHistory {
    private(set) var snapshots: [TrackSnapshot] = []
    private(set) var historyIndex: Int = 0
    let maxSnapshots: Int

    /// Clamp to at least 2 so undo always has a baseline plus one edit.
    init(maxSnapshots: Int = 30) {
        self.maxSnapshots = max(2, maxSnapshots)
    }

    var canUndo: Bool {
        historyIndex > 0 && historyIndex < snapshots.count
    }

    var canRedo: Bool {
        !snapshots.isEmpty && historyIndex + 1 < snapshots.count
    }

    /// Lazily records the initial state before the first edit so undo has a baseline to restore.
    mutating func ensureBaseline(
        tracks: [TrackItem],
        selectedIDs: Set<TrackItem.ID>,
        actionSummary: String
    ) {
        guard snapshots.isEmpty else { return }
        snapshots = [
            TrackSnapshot(
                tracks: tracks,
                selectedIDs: selectedIDs,
                actionSummary: actionSummary
            )
        ]
        historyIndex = 0
    }

    /// Applies `mutate` to a copy of `currentTracks` and appends a snapshot only if something actually changed.
    mutating func recordEdit(
        summary: String,
        currentTracks: inout [TrackItem],
        selectedIDs: Set<TrackItem.ID>,
        lastActionSummary: inout String,
        mutate: (inout [TrackItem]) -> Void
    ) {
        recordEdit(
            summary: summary,
            currentTracks: &currentTracks,
            selectedIDs: selectedIDs,
            lastActionSummary: &lastActionSummary
        ) { nextTracks, _ in
            mutate(&nextTracks)
        }
    }

    /// Variant that lets `mutate` refine `summary` (e.g. with the count of affected tracks)
    /// before storing it in both `lastActionSummary` and the recorded snapshot.
    mutating func recordEdit(
        summary: String,
        currentTracks: inout [TrackItem],
        selectedIDs: Set<TrackItem.ID>,
        lastActionSummary: inout String,
        mutate: (inout [TrackItem], inout String) -> Void
    ) {
        ensureBaseline(
            tracks: currentTracks,
            selectedIDs: selectedIDs,
            actionSummary: lastActionSummary
        )

        var nextTracks = currentTracks
        var resolvedSummary = summary
        mutate(&nextTracks, &resolvedSummary)
        guard nextTracks != currentTracks else { return }

        currentTracks = nextTracks
        lastActionSummary = resolvedSummary

        // Discard any redo states ahead of the current pointer before branching with a new edit.
        if historyIndex + 1 < snapshots.count {
            snapshots.removeSubrange((historyIndex + 1)..<snapshots.count)
        }

        snapshots.append(
            TrackSnapshot(
                tracks: currentTracks,
                selectedIDs: selectedIDs,
                actionSummary: resolvedSummary
            )
        )

        // Trim oldest snapshots once the ring exceeds `maxSnapshots`.
        if snapshots.count > maxSnapshots {
            let overflow = snapshots.count - maxSnapshots
            snapshots.removeFirst(overflow)
        }

        historyIndex = snapshots.count - 1
    }

    mutating func undo(
        tracks: inout [TrackItem],
        selectedIDs: inout Set<TrackItem.ID>,
        lastActionSummary: inout String
    ) {
        guard canUndo else { return }
        historyIndex -= 1
        let target = snapshots[historyIndex]
        tracks = target.tracks
        selectedIDs = target.selectedIDs
        lastActionSummary = "Undid: \(target.actionSummary)"
    }

    mutating func redo(
        tracks: inout [TrackItem],
        selectedIDs: inout Set<TrackItem.ID>,
        lastActionSummary: inout String
    ) {
        guard canRedo else { return }
        historyIndex += 1
        let target = snapshots[historyIndex]
        tracks = target.tracks
        selectedIDs = target.selectedIDs
        lastActionSummary = target.actionSummary
    }

    /// Collapses history to the saved state because writes to disk cannot be undone.
    mutating func resetAfterSave(
        tracks: [TrackItem],
        selectedIDs: Set<TrackItem.ID>,
        actionSummary: String
    ) {
        snapshots = [
            TrackSnapshot(
                tracks: tracks,
                selectedIDs: selectedIDs,
                actionSummary: actionSummary
            )
        ]
        historyIndex = 0
    }
}
