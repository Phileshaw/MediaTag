//
//  TagRenamerView.swift
//  MediaTag
//
//  Created by Phil on 03/12/2026.
//
//  Multi-step Tag Formatter sheet and TagRenamer engine for applying token
//  patterns and built-in functions (renumber, trim, replace) across selected tracks.
//

import SwiftUI

// MARK: - Tag Formatter Sheet

struct TagRenamerView: View {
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
        onApply: @escaping ([TagFormatStep]) -> Void,
        sortedOrder: [UUID]
       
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
    
    @FocusState private var focusedStepID: UUID?
    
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
                        steps = match.steps.map { step in
                            var copy = step
                            copy.id = UUID()
                            return copy
                        }
                        activeStepID = steps.first?.id
                        presetName = match.name
                    }
                )) {
                    Text("Load saved or recent pattern…").tag(UUID?.none)
                    ForEach(patternStore.history) { item in
                        Text("\(item.summary)").tag(Optional(item.id))
                        //Text("\(item.name) — \(item.summary)").tag(Optional(item.id))
                    }
                }
            }
            
            // Predefined token palette
            VStack(alignment: .leading, spacing: 6) {
                Text("Insert Token")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                
                let tokenColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)
                
                LazyVGrid(columns: tokenColumns, alignment: .leading, spacing: 6) {
                    ForEach(TagToken.predefined) { item in
                        Button {
                            handleTokenSelection(item)
                        } label: {
                            Text(item.token)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(item.isFunction ? .accentColor : nil)
                        .help(item.isFunction ? "\(item.label) — Function" : item.label)
                    }
                }
            }
            
            // Multi-step rule rows
            VStack(spacing: 8) {
                ForEach(steps.indices, id: \.self) { index in
                    let stepID = steps[index].id
                    let isSelected = activeStepID == stepID

                    HStack(alignment: .top, spacing: 8) {
                        Button {
                            activeStepID = stepID
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isSelected ? "record.circle.fill" : "circle")
                                    .offset(y: 4)
                            }
                        }
                        .buttonStyle(.plain)

                        HStack(spacing: 8) {
                            Picker("", selection: $steps[index].targetField) {
                                ForEach(TagField.allCases) { field in
                                    Text("%\(field.tokenName)").tag(field)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 135, alignment: .leading)
                            .onChange(of: steps[index].targetField) { _, _ in
                                activeStepID = stepID
                            }
                            
                            Text("=")
                                .foregroundStyle(.secondary)
                                .frame(width: 12)

                            if let spec = steps[index].activeFunction,
                               spec.allowedTargets.contains(steps[index].targetField) {
                                HStack(spacing: 10) {
                                    ForEach(spec.parameters) { param in
                                        parameterControl(
                                            for: param,
                                            step: $steps[index],
                                            activeStepID: $activeStepID,
                                            focusedStepID: $focusedStepID
                                        )
                                    }

                                    Spacer(minLength: 4)

                                    Button("Pattern") {
                                        steps[index].activeFunction = nil
                                    }
                                    .buttonStyle(.link)
                                }
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())

                            } else {
                                TextField("", text: $steps[index].pattern)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(maxWidth: .infinity)
                                    .focused($focusedStepID, equals: stepID)
                                    .onChange(of: focusedStepID) { _, newValue in
                                        if let newValue {
                                            activeStepID = newValue
                                        }
                                    }
                            }

                            if steps.count > 1 {
                                Button(role: .destructive) {
                                    let removedID = steps[index].id
                                    let remainingAfterRemoval = steps.filter { $0.id != removedID }
                                    let nextID = remainingAfterRemoval.last?.id

                                    steps = remainingAfterRemoval

                                    if activeStepID == removedID || activeStepID == nil {
                                        activeStepID = nextID
                                        DispatchQueue.main.async {
                                            focusedStepID = nextID
                                        }
                                    }
                                } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.borderless)
                                .frame(width: 20)
                            } else {
                                Color.clear.frame(width: 20)
                            }
                        }
                    }
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
            }
                
            HStack {
                Button {
                    let newStep = TagFormatStep(targetField: .title, pattern: "")
                    steps.append(newStep)
                    activeStepID = newStep.id
                    focusedStepID = newStep.id
                } label: {
                    Label("Add Step", systemImage: "plus.circle")
                }
                .buttonStyle(.borderless)
                .help("Adds another step to the tag rename process")
                
                Spacer()
                
                TextField("Optional label for saved steps", text: $presetName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                    .help("Name the process for reuse")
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
                .help("Applies all the steps in order - does not save the changes to disk")
            }
        }
        .padding(18)
        .frame(width: 620)
        

    }
    


    
    // MARK: - Token Insertion & Preview

    private func handleTokenSelection(_ token: TagToken) {
        let targetID = activeStepID ?? steps.first?.id
        guard let idx = steps.firstIndex(where: { $0.id == targetID }) else { return }

        switch token.kind {
        case .placeholder:
            insertTokenString(token.token, into: &steps[idx].pattern)

        case .function(let spec):
            if !spec.allowedTargets.contains(steps[idx].targetField),
               let firstTarget = spec.allowedTargets.first {
                steps[idx].targetField = firstTarget
            }
            steps[idx].pattern = ""
            steps[idx].activeFunction = spec
            steps[idx].functionIntParams = [:]
            steps[idx].functionBoolParams = [:]
            steps[idx].functionStringParams = [:]
            
            for param in spec.parameters {
                switch param.type {
                case .int:
                    if case .int(let defaultInt) = param.defaultValue {
                        steps[idx].functionIntParams[param.id] = defaultInt
                    } else {
                        steps[idx].functionIntParams[param.id] = 1
                    }
                    
                case .bool:
                    if case .bool(let defaultBool) = param.defaultValue {
                        steps[idx].functionBoolParams[param.id] = defaultBool
                    } else {
                        steps[idx].functionBoolParams[param.id] = true
                    }
                    
                case .string:
                    if case .string(let defaultString) = param.defaultValue {
                        steps[idx].functionStringParams[param.id] = defaultString
                    } else {
                        steps[idx].functionStringParams[param.id] = ""
                    }
                }
            }
        }

        activeStepID = steps[idx].id
    }
    
    
    private func insertTokenString(_ token: String, into pattern: inout String) {
        if let textView = NSApp.keyWindow?.firstResponder as? NSTextView,
           let range = Range(textView.selectedRange(), in: pattern) {
            let isAtEnd = range.upperBound == pattern.endIndex
            let needsLeadingSpace = range.lowerBound != pattern.startIndex &&
                !pattern[pattern.index(before: range.lowerBound)].isWhitespace &&
                !token.hasPrefix(" ")
            let needsTrailingSpace = !isAtEnd &&
                !pattern[range.upperBound].isWhitespace &&
                !token.hasSuffix(" ")

            let insertion = (needsLeadingSpace ? " " : "") + token + (needsTrailingSpace ? " " : "")
            pattern.replaceSubrange(range, with: insertion)

            let utf16Offset = pattern.utf16.distance(from: pattern.startIndex, to: range.lowerBound) + insertion.utf16.count
            DispatchQueue.main.async {
                textView.setSelectedRange(NSRange(location: utf16Offset, length: 0))
            }
            return
        }

        // Fallback when field isn't focused or cursor is at the end
        if pattern.isEmpty || pattern.hasSuffix(" ") {
            pattern += token
        } else {
            pattern += " \(token)"
        }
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
    

@ViewBuilder
private func parameterControl(
    for param: FunctionParamSpec,
    step: Binding<TagFormatStep>,
    activeStepID: Binding<UUID?>,
    focusedStepID: FocusState<UUID?>.Binding
) -> some View {
    let stepID = step.wrappedValue.id

    switch param.type {
    case .int:
        HStack(spacing: 4) {
            Text(param.label)
            TextField(
                "",
                value: bindingForInt(step: step, key: param.id, default: 1),
                format: .number
            )
            .frame(width: 56)
            .textFieldStyle(.roundedBorder)
            .focused(focusedStepID, equals: stepID)
        }
    case .bool:
        Toggle(
            param.label,
            isOn: bindingForBool(step: step, key: param.id, default: true)
        )
        .toggleStyle(.checkbox)
        .onChange(of: step.wrappedValue.functionBoolParams[param.id]) { _, _ in
            activeStepID.wrappedValue = stepID
        }
    case .string:
        TextField(
            param.label,
            text: bindingForString(step: step, key: param.id, default: "")
        )
        .textFieldStyle(.roundedBorder)
        .frame(width: 120)
        .focused(focusedStepID, equals: stepID)
    }
}

private func bindingForInt(step: Binding<TagFormatStep>, key: String, default defaultValue: Int) -> Binding<Int> {
    Binding(
        get: { step.wrappedValue.functionIntParams[key] ?? defaultValue },
        set: { step.wrappedValue.functionIntParams[key] = $0 }
    )
}

private func bindingForBool(step: Binding<TagFormatStep>, key: String, default defaultValue: Bool) -> Binding<Bool> {
    Binding(
        get: { step.wrappedValue.functionBoolParams[key] ?? defaultValue },
        set: { step.wrappedValue.functionBoolParams[key] = $0 }
    )
}

private func bindingForString(step: Binding<TagFormatStep>, key: String, default defaultValue: String) -> Binding<String> {
    Binding(
        get: { step.wrappedValue.functionStringParams[key] ?? defaultValue },
        set: { step.wrappedValue.functionStringParams[key] = $0 }
    )
}


struct TagValidationIssue: Equatable, Sendable {
    let stepIndex: Int
    let target: String
    let token: String?
    let message: String
}


enum TagRenamerError: LocalizedError, Sendable {
    case validationFailed([TagValidationIssue])

    var errorDescription: String? {
        guard case .validationFailed(let issues) = self else { return nil }
        return issues
            .map { "Step \($0.stepIndex + 1) (\($0.target)): \($0.message)" }
            .joined(separator: "\n")
    }
}

struct NumericTokenModifier: Equatable, Sendable {
    let token: String        // "%track" or "%disc"
    let rawToken: String     // e.g. "%track:12"
    let width: Int?          // nil if non-numeric / unparseable
    let range: Range<String.Index>
}
// MARK: - Tag Renamer Engine

enum TagRenamer {

    static func validate(steps: [TagFormatStep]) -> [TagValidationIssue] {
        var issues: [TagValidationIssue] = []

        for (stepIndex, step) in steps.enumerated() {
            // Adjust `step.pattern` to match your TagFormatStep template property.
            let pattern = step.pattern
            let target = String(describing: step.targetField)

            // 1. Padding-width check (%track:N / %disc:N)
            for match in numericTokenModifiers(in: pattern) {
                let width = match.width ?? 0
                if match.width == 0 {
                    issues.append(
                        TagValidationIssue(
                            stepIndex: stepIndex,
                            target: target,
                            token: match.token,
                            message: "Padding width must be between 1 and 9."
                        )
                    )
                } else if width > 9 {
                    issues.append(
                        TagValidationIssue(
                            stepIndex: stepIndex,
                            target: target,
                            token: match.token,
                            message: "Padding width \(width) is too large (max 9)."
                        )
                    )
                }
            }

            // 2. Hook for future step-level rules (e.g. disallowed target/function combos).
        }

        return issues
    }

    private static let numericTokens = ["%disc", "%track"] // longest first

    static func numericTokenModifiers(in pattern: String) -> [NumericTokenModifier] {
        var matches: [NumericTokenModifier] = []
        var index = pattern.startIndex

        while index < pattern.endIndex {
            guard pattern[index] == "%",
                  let token = numericTokens.first(where: { pattern[index...].hasPrefix($0) }) else {
                index = pattern.index(after: index)
                continue
            }

            let afterToken = pattern.index(index, offsetBy: token.count)
            guard afterToken < pattern.endIndex, pattern[afterToken] == ":" else {
                index = afterToken
                continue
            }

            let digitsStart = pattern.index(after: afterToken)
            var cursor = digitsStart
            while cursor < pattern.endIndex, pattern[cursor].isASCII && pattern[cursor].isNumber {
                cursor = pattern.index(after: cursor)
            }

            guard cursor > digitsStart else {
                index = digitsStart
                continue
            }

            let rawToken = String(pattern[index..<cursor])
            let width = Int(pattern[digitsStart..<cursor])
            matches.append(
                NumericTokenModifier(
                    token: token,
                    rawToken: rawToken,
                    width: width,
                    range: index..<cursor
                )
            )
            index = cursor
        }

        return matches
    }

    
    static func apply(
        steps: [TagFormatStep],
        tracks: inout [TrackItem],
        selectedIDs: Set<TrackItem.ID>,
        sortedOrder: [UUID]
    ) throws {
        guard !steps.isEmpty, !selectedIDs.isEmpty else { return }

        let issues = validate(steps: steps)
        guard issues.isEmpty else {
            throw TagRenamerError.validationFailed(issues)
        }

        let selectedIndices = tracks.indices.filter { selectedIDs.contains(tracks[$0].id) }
        guard !selectedIndices.isEmpty else { return }

        let originals: [TrackItem.ID: TrackItem] = Dictionary(
            uniqueKeysWithValues: selectedIndices.map { (tracks[$0].id, tracks[$0]) }
        )

        for step in steps {
            if let spec = step.activeFunction, spec.allowedTargets.contains(step.targetField) {
                if spec.functionName == "renumber" {
                    let startNumber = max(0, step.functionIntParams["startNumber"] ?? 1)
                    let useLeadingZeros = step.functionBoolParams["leadingZeros"] ?? false
                    let _ = TrackRenumberer.apply(
                        tracks: &tracks,
                        selectedIDs: selectedIDs,
                        sortedOrder: sortedOrder,
                        startNumber: startNumber,
                        useLeadingZeros: useLeadingZeros
                    )
                } else {
                    for (matchIndex, trackIdx) in selectedIndices.enumerated() {
                        tracks[trackIdx] = applyStep(step, to: tracks[trackIdx], index: matchIndex)
                    }
                }
            } else {
                for (matchIndex, trackIdx) in selectedIndices.enumerated() {
                    tracks[trackIdx] = applyStep(step, to: tracks[trackIdx], index: matchIndex)
                }
            }
        }

        for trackIdx in selectedIndices {
            if let original = originals[tracks[trackIdx].id], tracks[trackIdx] != original {
                tracks[trackIdx].isDirty = true
            }
        }
    }


    private static func applyStep(
        _ step: TagFormatStep,
        to track: TrackItem,
        index: Int
    ) -> TrackItem {
        var result = track
        if let spec = step.activeFunction, spec.allowedTargets.contains(step.targetField) {
            switch spec.functionName {
            case "trim":
                let sourceText = currentValue(for: step.targetField, on: result)
                let startPosition = step.functionIntParams["startPosition"] ?? 1
                let length = step.functionIntParams["length"] ?? 0

                let trimmedResult = trim1Based(sourceText, startPosition: startPosition, length: length)
                setValue(trimmedResult, for: step.targetField, on: &result)
            case "replace":
                let sourceText = currentValue(for: step.targetField, on: result)
                let replace = step.functionStringParams["replace"] ?? ""
                let with = step.functionStringParams["with"] ?? ""

                let replacedResult = replaceText(sourceText, replace: replace, with: with)
                setValue(replacedResult, for: step.targetField, on: &result)
            default:
                break
            }
        } else {
            let values = TagPatternEvaluator.previewValues(for: result, index: index)
            let resolved = TagPatternEvaluator.resolve(pattern: step.pattern, values: values)
            setValue(resolved, for: step.targetField, on: &result)
        }
        return result
    }

    private static func currentValue(
        for field: TagField,
        on track: TrackItem
    ) -> String {
        switch field {
        case .title:
            return track.title ?? ""
        case .artist:
            return track.artist ?? ""
        case .album:
            return track.album ?? ""
        case .albumArtist:
            return track.albumArtist ?? ""
        case .genre:
            return track.genre ?? ""
        case .year:
            return track.year ?? ""
        case .track:
            return track.trackNumber ?? ""
        case .disc:
            return track.discNumber.map(String.init) ?? ""
        case .comment:
            return track.comment ?? ""
        case .filename:
            // Operate on the filename stem (without the audio extension) so trim/replace match `%filename`.
            let ext = track.url.pathExtension
            let rawName = track.fileName ?? track.url.lastPathComponent
            return strippingExtension(ext, from: rawName)
        }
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
        case .track:
            let cleaned = trimmed?.trimmingCharacters(in: .whitespacesAndNewlines)
            track.trackNumber = (cleaned?.isEmpty == false) ? cleaned : nil
            track.trackNumberWidth = nil
        case .disc:
            if let cleaned = trimmed?.trimmingCharacters(in: .whitespacesAndNewlines) {
                if let parsed = Int(cleaned) {
                    track.discNumber = max(1, parsed)
                }
            } else {
                track.discNumber = nil
            }
        case .comment:
            track.comment = trimmed
        case .filename:
            track.fileName = trimmed
            track.fileName = getFileName(track)
        }
    }
    
    private static func trim1Based(_ value: String, startPosition: Int, length: Int?) -> String {
        guard startPosition >= 1, startPosition <= value.count else {
            return value
        }

        let startIndex = value.index(value.startIndex, offsetBy: startPosition - 1)

        guard let length, length > 0 else {
            return String(value[startIndex...])
        }

        let remainingCount = value.distance(from: startIndex, to: value.endIndex)
        let clampedCount = min(length, remainingCount)
        let endIndex = value.index(startIndex, offsetBy: clampedCount)

        return String(value[startIndex..<endIndex])
    }
    
    
    private static func replaceText(_ original: String, replace: String, with: String) -> String {
        guard replace != ""  else {
            return original
        }

        return original.replacing(replace, with: with)

    }
    
    
    private static func strippingExtension(_ ext: String, from name: String) -> String {
        guard !ext.isEmpty else { return name }
        let suffix = ".\(ext)"
        if name.count > suffix.count, name.lowercased().hasSuffix(suffix.lowercased()) {
            return String(name.dropLast(suffix.count))
        }
        return name
    }

    private static func getFileName(_ track: TrackItem) -> String {
        let baseName = track.url.deletingPathExtension().lastPathComponent
        let ext = track.url.pathExtension.isEmpty ? "mp3" : track.url.pathExtension
        // Strip a matching trailing extension before re-appending so patterns/edits never yield `.mp3.mp3`.
        let stem = strippingExtension(ext, from: track.fileName ?? baseName)
        let sanitized = sanitizeFilename(stem)
        let finalStem = sanitized.isEmpty ? sanitizeFilename(baseName) : sanitized
        return "\(finalStem).\(ext)"
    }
    
    static func sanitizeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?*|\"<>")
            .union(.controlCharacters)
        let cleaned = name.unicodeScalars
            .map { invalid.contains($0) ? "_" : Character($0) }
        return String(cleaned)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
    }
    
    struct RenumberSpec {
        let start: Int
        let leadingZeros: Bool

        /// Parses expressions like `renumber(1, true)` or `renumber(0, false)`
        static func parse(_ expression: String) -> RenumberSpec? {
            let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.lowercased().hasPrefix("renumber("),
                  trimmed.hasSuffix(")") else { return nil }

            let inner = trimmed.dropFirst("renumber(".count).dropLast()
            let parts = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            guard parts.count == 2,
                  let start = Int(parts[0]),
                  let pad = Bool(parts[1]) else { return nil }

            return RenumberSpec(start: start, leadingZeros: pad)
        }

        func formattedNumber(at index: Int, totalCount: Int) -> String {
            let value = start + index
            guard leadingZeros else { return "\(value)" }
            let width = max(2, String(max(value, start + max(0, totalCount - 1))).count)
            return String(format: "%0\(width)d", value)
        }
    }
    
    
    func trimString(
        _ value: String,
        startIndex: Int,
        length: Int?
    ) -> String {
        guard startIndex > 0, startIndex < value.count else {
            return value
        }
        
        let start = value.index(value.startIndex, offsetBy: startIndex - 1)

        guard let length, length > 0 else {
            return String(value[start...])
        }

        let maxLength = value.distance(from: start, to: value.endIndex)
        let clampedLength = min(length, maxLength)
        let end = value.index(start, offsetBy: clampedLength)

        return String(value[start..<end])
    }
}

   
