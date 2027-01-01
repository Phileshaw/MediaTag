//
//  UserGuide.swift
//  MediaTag
//
//  Created by Phil on 08/12/2026.
//
//  Read-only help view displayed in the standalone "MediaTag User Guide" window.
//


import SwiftUI

// MARK: - User Guide View

struct UserGuideView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("MediaTag User Guide")
                    .font(.largeTitle.bold())

                guideSection(
                    title: "Adding Files (Replace vs. Add)",
                    items: [
                        "Drag audio files or folders onto the table, or use the file picker to load tracks.",
                        "Set the Replace / Add toggle before loading: Replace clears the current list first, while Add appends new files.",
                        "Duplicate file paths are skipped automatically when adding.",
                        "Clear selected or all files to refine the list."
                    ]
                )

                guideSection(
                    title: "Audio Preview & Selection",
                    items: [
                        "Use the built-in preview player to audition tracks and verify ordering before committing edits.",
                        "Sort or reorder the table to establish the sequence used by renumbering and batch matchers."
                    ]
                )

                guideSection(
                    title: "Inspector Edits (Single & Batch)",
                    items: [
                        "Select one or more tracks to view and edit metadata fields in the inspector panel to the right of the file list.",
                        "When multiple tracks are selected, fields with differing values display <varies> so untouched fields are not overwritten.",
                        "Click Apply to commit staged field and artwork edits into memory."
                    ]
                )

                guideSection(
                    title: "Album Matcher (MusicBrainz)",
                    items: [
                        "Look up release metadata, track listings, and credits from MusicBrainz for the selected album batch.",
                        "Review matched titles, track numbers, and disc assignments before applying so compilation or multi-disc releases stay aligned.",
                        "Commit matches in memory first so you can undo or adjust individual tags before saving to disk."
                    ]
                )

                guideSection(
                    title: "Book Matcher (OpenLibrary)",
                    items: [
                        "Fetch audiobook and spoken-word metadata—such as title, author, and publication details—from OpenLibrary.",
                        "Pair matched book details with sequential numbering for multi-part chapters or retail splits.",
                        "Verify fields in the inspector after matching, especially for boxed sets or abridged editions."
                    ]
                )

                guideSection(
                    title: "Tag Renamer & Multi-Step Workflows",
                    items: [
                        "Automate tag updates, token-based filename formatting, and sequential track renumbering (with optional zero-padding) in a single pass.",
                        "Use numeric width modifiers such as %track:2, %track:3, or %disc:2 alongside %track and %disc (widths 1–9; values over 9 are rejected).",
                        "Combine multiple operations into multi-step workflows; all steps are validated up front and only applied if every step passes.",
                        "Previously used workflows are saved automatically so you can recall and reuse them on future batches."
                    ]
                )

                guideSection(
                    title: "Example: Tag Renamer Workflow",
                    items: [
                        "Scenario: You load 12 tracks named like \"part_01_raw.mp3\" that need clean tags, sequential numbers, and uniform filenames.",
                        "Step 1 (Match / Tags): Populate metadata via Book Matcher (or set Artist to \"Jane Smith\", Album to \"Example Title\", and Genre to \"Audiobook\").",
                        "Step 2 (Renumber): Start at 1 with leading zeros in the current list order.",
                        "Step 3 (Rename): Apply a pattern such as %track:2 - %title (or chain steps like %title = Chapter %track:2 before %filename = %title).",
                        "Step 4 (Validate & Apply): Fix any flagged pattern issues, click Apply to update in memory (with Undo/Redo), and click Save to write to disk."
                    ]
                )

                guideSection(
                    title: "Artwork & Saving to Disk",
                    items: [
                        "Drag an image onto the artwork frame, choose an image file, or right-click to Copy or Paste artwork from another track, Finder, or a webpage.",
                        "Staged artwork is normalized to JPEG (up to 500 px wide) and applied to selected tracks when you click Apply.",
                        "Save artwork to a file for later use."
                    ]
                )

                guideSection(
                    title: "Undo, Redo & Save",
                    items: [
                        "Every applied inspector edit, matcher result, artwork change, renumber operation, or Tag Renamer workflow is recorded as an atomic step.",
                        "Use Edit → Undo (Cmd+Z) or Edit → Redo (Shift+Cmd+Z) to step backward or forward through in-memory changes before saving to disk.",
                        "Click Save to write updated tags, artwork, and filenames to disk."
                    ]
                )
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }


    private func guideSection(title: String, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.title2.bold())
            ForEach(items, id: \.self) { item in
                HStack(alignment: .top, spacing: 8) {
                    Text("•")
                    Text(item)
                }
            }
        }
    }
}
