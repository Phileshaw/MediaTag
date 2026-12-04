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

    @State private var steps: [TagFormatStep] = [
        TagFormatStep(targetField: .title, pattern: "Chapter %track")
    ]
    @State private var activeStepID: UUID?
    @State private var presetName: String = ""

    init(
        tracks: [TrackItem],
        patternStore: TagPatternStore,
        onApply: @escaping ([TagFormatStep]) -> Void
    ) {
        self.tracks = tracks
        self.patternStore = patternStore
        self.onApply = onApply
        _activeStepID = State(initialValue: steps.first?.id)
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
                                steps.removeAll { $0.id == step.id }
                                if activeStepID == step.id {
                                    activeStepID = steps.first?.id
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
