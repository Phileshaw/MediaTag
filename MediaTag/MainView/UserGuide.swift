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
                        "Clear selectd or all files to refine the list"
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
                    title: "Tag Renamer & Multi-Step Workflows",
                    items: [
                        "Automate tag updates, token-based filename formatting, and sequential track renumbering (with optional zero-padding) in a single pass. See below for details on the tag rename function",
                        "Combine multiple operations into multi-step workflows to clean up and renumber entire albums or audiobooks consistently.",
                        "Previously used workflows are saved automatically so you can recall and reuse them on future batches."
                    ]
                )
                
                guideSection(
                    title: "Example: Tag Renamer Workflow",
                    items: [
                        "Scenario: You load 12 tracks named like \"part_01_raw.mp3\" that need clean tags, sequential numbers, and uniform filenames.",
                        "Step 1 (Tags): Set Artist to \"Jane Smith\", Album to \"Example Title\", and Genre to \"Audiobook\" for the selected batch.",
                        "Step 2 (Renumber): Start at 1 with 2-digit padding (01, 02, …) in the current list order.",
                        "Step 3 (Rename): Apply a filename pattern such as <Track> - <Title> so files rename cleanly to \"01 - Introduction.mp3\".",
                        "Step 4 (Reuse & Save): Save the multi-step workflow for next time, click Apply to update in memory (with Undo/Redo), and click Save to write to disk."
                    ]
                )
                
                guideSection(
                    title: "Artwork & Saving to Disk",
                    items: [
                        "Drag an image onto the artwork frame, choose an image file, or right-click to Copy or Paste artwork from another track, Finder, or a webpage.",
                        "Staged artwork is normalized to JPEG (up to 500 px wide) and applied to selected tracks when you click Apply.",
                        "Save artwork to a file for later use"
                        
                    ]
                )
                
                guideSection(
                    title: "Undo, Redo & Save",
                    items: [
                        "Every applied inspector edit, artwork change, renumber operation, or Tag Renamer workflow is recorded as an atomic step.",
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
