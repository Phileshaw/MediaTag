//
//  TagRenamerSheet.swift
//  MediaTag
//
//  Created by Phil on 03/12/2026.
//

import SwiftUI

struct TagRenamerSheet: View {
    let tracks: [TrackItem]
    @ObservedObject var patternStore: TagPatternStore
    let onApply: ([TagFormatStep]) -> Void
    
    @Environment(\.dismiss) private var dismiss
    @State private var presetName: String = ""

    @State private var steps: [TagFormatStep]
    @State private var activeStepID: TagFormatStep.ID?

    init(
        tracks: [TrackItem],
        patternStore: TagPatternStore,
        onApply: @escaping ([TagFormatStep]) -> Void
    ) {
        self.tracks = tracks
        self.patternStore = patternStore
        self.onApply = onApply

        let initialSteps = [
            TagFormatStep(targetField: .title, pattern: "Chapter %track")
        ]
        _steps = State(initialValue: initialSteps)
        _activeStepID = State(initialValue: initialSteps.first?.id)
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Tag Formatter")
                    .font(.headline)
                Spacer()
                Text("\(tracks.count) track(s)")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            }
            
            // Saved / Recent multi-step patterns
            if !patternStore.history.isEmpty {
                Picker("Recent Patterns", selection: Binding<UUID?>(
                    get: { nil },
                    set: { id in
                        guard let id, let match = patternStore.history.first(where: { $0.id == id }) else { return }
                        steps = match.steps.map { TagFormatStep(targetField: $0.targetField, pattern: $0.pattern) }
                        activeStepID = steps.first?.id
                        presetName = match.name
                    }
                )) {
                    Text("Load saved or recent pattern…").tag(UUID?.none)
                    ForEach(patternStore.history) { item in
                        Text("\(item.name) — \(item.summary)").tag(Optional(item.id))
                    }
                }
            }
            
            // Predefined token palette
            VStack(alignment: .leading, spacing: 6) {
                Text("Insert Token")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(TagToken.predefined) { item in
                            Button("\(item.token) (\(item.label))") {
                                insertToken(item.token)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
            
            // Multi-step rule rows
            VStack(spacing: 8) {
                ForEach($steps) { $step in
                    HStack(spacing: 8) {
                        Picker("", selection: $step.targetField) {
                            ForEach(TagField.allCases) { field in
                                Text("%\(field.tokenName)").tag(field)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 135)
                        
                        Text("=")
                            .foregroundStyle(.secondary)
                        
                        TextField("Pattern (e.g. Chapter %track)", text: $step.pattern)
                            .textFieldStyle(.roundedBorder)
                            .onTapGesture {
                                activeStepID = step.id
                            }
                        
                        if steps.count > 1 {
                            Button(role: .destructive) {
                                let removedID = step.id
                                if activeStepID == removedID {
                                    activeStepID = steps.first(where: { $0.id != removedID })?.id
                                }
                                DispatchQueue.main.async {
                                    steps.removeAll { $0.id == removedID }
                                }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                
                HStack {
                    Button {
                        let newStep = TagFormatStep(targetField: .title, pattern: "")
                        steps.append(newStep)
                        activeStepID = newStep.id
                    } label: {
                        Label("Add Step", systemImage: "plus.circle")
                    }
                    .buttonStyle(.borderless)
                    
                    Spacer()
                    
                    TextField("Optional preset label", text: $presetName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                }
            }
            
            Divider()
            
            // Live preview for first few tracks
            VStack(alignment: .leading, spacing: 6) {
                Text("Preview")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                
                List(Array(tracks.prefix(6).enumerated()), id: \.element.id) { idx, track in
                    let preview = previewSummary(for: track, index: idx)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.url.lastPathComponent)
                            .font(.caption.weight(.medium))
                        Text(preview)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(height: 140)
            }
            
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                
                Button("Apply") {
                    patternStore.recordUsage(steps: steps, customName: presetName)
                    onApply(steps)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(tracks.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 620)
    }
    
    private func insertToken(_ token: String) {
        let targetID = activeStepID ?? steps.first?.id
        guard let idx = steps.firstIndex(where: { $0.id == targetID }) else { return }
        if steps[idx].pattern.isEmpty || steps[idx].pattern.hasSuffix(" ") {
            steps[idx].pattern += token
        } else {
            steps[idx].pattern += " \(token)"
        }
        activeStepID = steps[idx].id
    }
    
    private func previewSummary(for track: TrackItem, index: Int) -> String {
        var vars = TagPatternEvaluator.previewValues(for: track, index: index)
        var changes: [String] = []
        for step in steps where !step.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let output = TagPatternEvaluator.resolve(pattern: step.pattern, values: vars)
            vars["%\(step.targetField.tokenName)"] = output
            changes.append("%\(step.targetField.tokenName) → \"\(output)\"")
        }
        return changes.isEmpty ? "No active steps" : changes.joined(separator: " | ")
    }
}
    
enum TagRenamer {
    static func apply(
        steps: [TagFormatStep],
        tracks: inout [TrackItem],
        selectedIDs: Set<TrackItem.ID>
    ) {
        guard !steps.isEmpty, !selectedIDs.isEmpty else { return }

        var matchIndex = 0
        for index in tracks.indices where selectedIDs.contains(tracks[index].id) {
            let original = tracks[index]
            var updated = original

            for step in steps {
                updated = applyStep(step, to: updated, index: matchIndex)
            }

            if updated != original {
                updated.isDirty = true
                tracks[index] = updated
            }
            matchIndex += 1
        }
    }

    private static func applyStep(
        _ step: TagFormatStep,
        to track: TrackItem,
        index: Int
    ) -> TrackItem {
        var result = track
        let values = TagPatternEvaluator.previewValues(for: result, index: index)
        let resolved = TagPatternEvaluator.resolve(pattern: step.pattern, values: values)
        setValue(resolved, for: step.targetField, on: &result)
        return result
    }

    private static func setValue(
        _ value: String,
        for field: TagField, // or your step target property type
        on track: inout TrackItem
    ) {
        let trimmed = value.isEmpty ? nil : value
        switch field {
        case .title:
            track.title = trimmed
        case .artist:
            track.artist = trimmed
        case .album:
            track.album = trimmed
        case .albumArtist:
            track.albumArtist = trimmed
        case .genre:
            track.genre = trimmed
        case .year:
            track.year = trimmed
        case .comment:
            track.comment = trimmed
        case .filename:
            track.fileName = trimmed
            track.fileName = getFileName(track)
        default:
            break
        }
    }
    
    
    private static func getFileName(_ track: TrackItem) -> String {
        let baseName = track.url.deletingPathExtension().lastPathComponent
        let ext = track.url.pathExtension.isEmpty ? "mp3" : track.url.pathExtension
        let sanitized = sanitizeFilename(track.fileName ?? baseName)
        return "\(sanitized).\(ext)"
    }
    
    private static func sanitizeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?*|\"<>")
            .union(.controlCharacters)
        let cleaned = name.unicodeScalars
            .map { invalid.contains($0) ? "_" : Character($0) }
        return String(cleaned)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
    }
    
    
}
