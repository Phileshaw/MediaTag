//
//  TrackSnapshot.swift
//  MediaTag
//
//  Created by Phil on 05/12/2026.
//

import Foundation

struct TrackSnapshot: Equatable {
    let tracks: [TrackItem]
    let selectedIDs: Set<TrackItem.ID>
    let actionSummary: String
}

struct TrackHistory {
    private(set) var snapshots: [TrackSnapshot] = []
    private(set) var historyIndex: Int = 0
    let maxSnapshots: Int

    init(maxSnapshots: Int = 30) {
        self.maxSnapshots = max(2, maxSnapshots)
    }

    var canUndo: Bool {
        historyIndex > 0 && historyIndex < snapshots.count
    }

    var canRedo: Bool {
        !snapshots.isEmpty && historyIndex + 1 < snapshots.count
    }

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

    mutating func recordEdit(
        summary: String,
        currentTracks: inout [TrackItem],
        selectedIDs: Set<TrackItem.ID>,
        lastActionSummary: inout String,
        mutate: (inout [TrackItem]) -> Void
    ) {
        ensureBaseline(
            tracks: currentTracks,
            selectedIDs: selectedIDs,
            actionSummary: lastActionSummary
        )

        var nextTracks = currentTracks
        mutate(&nextTracks)
        guard nextTracks != currentTracks else { return }

        currentTracks = nextTracks
        lastActionSummary = summary

        if historyIndex + 1 < snapshots.count {
            snapshots.removeSubrange((historyIndex + 1)..<snapshots.count)
        }

        snapshots.append(
            TrackSnapshot(
                tracks: currentTracks,
                selectedIDs: selectedIDs,
                actionSummary: summary
            )
        )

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
