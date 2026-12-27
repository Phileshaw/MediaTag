//
//  TagFormatModels.swift
//  MediaTag
//
//  Created by Phil on 03/12/2026.
//
//  Data models for Tag Formatter tokens, function specs, multi-step rules,
//  saved presets, and UserDefaults persistence via TagPatternStore.
//

import Foundation
import Combine

// MARK: - Fields & Function Specs

enum TagField: String, CaseIterable, Identifiable, Codable {
    case title = "Title"
    case artist = "Artist"
    case album = "Album"
    case albumArtist = "Album Artist"
    case genre = "Genre"
    case year = "Year"
    case track = "Track"
    case disc = "Disc"
    case comment = "Comment"
    case filename = "FileName"

    var id: String { rawValue }
    
    var tokenName: String {
        switch self {
        case .albumArtist: return "albumartist"
        default: return rawValue.lowercased()
        }
    }
}

enum FunctionParamType: String, Codable, Hashable {
    case int
    case bool
    case string
}

enum FunctionParamDefaultValue: Codable, Hashable {
    case string(String)
    case int(Int)
    case bool(Bool)
}

struct FunctionParamSpec: Codable, Hashable, Identifiable {
    let id: String
    let label: String
    let type: FunctionParamType
    let defaultValue: FunctionParamDefaultValue?

    init(
        id: String,
        label: String,
        type: FunctionParamType,
        defaultValue: FunctionParamDefaultValue? = nil
    ) {
        self.id = id
        self.label = label
        self.type = type
        self.defaultValue = defaultValue
    }
}

struct FunctionSpec: Codable, Hashable {
    let functionName: String
    let allowedTargets: Set<TagField>
    let parameters: [FunctionParamSpec]
}

enum TagTokenKind: Hashable {
    case placeholder
    case function(FunctionSpec)

    var functionSpec: FunctionSpec? {
        if case .function(let spec) = self { return spec }
        return nil
    }
}



struct TagToken: Identifiable, Hashable {
    let id = UUID()
    let token: String          // e.g. "%title" or "%renumber"
    let label: String          // e.g. "Title" or "Renumber"
    let category: String       // e.g. "Tags", "Position", "File", "Function"
    let sample: String         // Preview fallback
    let kind: TagTokenKind
    let allowedTargets: Set<String>?
    
    init(
        token: String,
        label: String,
        category: String,
        sample: String,
        kind: TagTokenKind = .placeholder,
        allowedTargets: Set<String>? = nil
    ) {
        self.token = token
        self.label = label
        self.category = category
        self.sample = sample
        self.kind = kind
        self.allowedTargets = allowedTargets
    }
    
    var isFunction: Bool {
        if case .function = kind { return true }
        return false
    }
}

extension TagToken {
    static let predefined: [TagToken] = [
        .init(token: "%title", label: "Title", category: "Tags", sample: "Track 01"),
        .init(token: "%artist", label: "Artist", category: "Tags", sample: "Artist"),
        .init(token: "%album", label: "Album", category: "Tags", sample: "Album"),
        .init(token: "%albumartist", label: "Album Artist", category: "Tags", sample: "Album Artist"),
        .init(token: "%genre", label: "Genre", category: "Tags", sample: "Rock"),
        .init(token: "%year", label: "Year", category: "Tags", sample: "1975"),
        .init(token: "%track", label: "Track Number", category: "Position", sample: "1"),
        .init(token: "%disc", label: "Disc Number", category: "Position", sample: "1"),
        .init(token: "%comment", label: "Comment", category: "Tags", sample: "Note"),
        .init(token: "%filename", label: "File Name", category: "File", sample: "01 - Intro"),
        .init(
            token: "%renumber",
            label: "Renumber tracks",
            category: "Function",
            sample: "01",
            kind: .function(
                FunctionSpec(
                    functionName: "renumber",
                    allowedTargets: [.track],
                    parameters: [
                        .init(id: "startNumber", label: "Start", type: .int, defaultValue:  .int(1)),
                        .init(id: "leadingZeros", label: "Leading zeros", type: .bool, defaultValue: .bool(false))
                    ]
                )
            )
        ),
        .init(
            token: "%trim",
            label: "Trim text",
            category: "Function",
            sample: "Chapter 1",
            kind: .function(
                FunctionSpec(
                    functionName: "trim",
                    allowedTargets: [.title, .artist, .album, .albumArtist, .genre, .comment, .filename], // adjust to match your target enum cases
                    parameters: [
                        .init(id: "startPosition", label: "Start (1-based)", type: .int, defaultValue: .int(1)),
                        .init(id: "length", label: "Length (0 = end)", type: .int, defaultValue: .int(0))
                    ]
                )
            )
        ),
        .init(
            token: "%replace",
            label: "Replace text",
            category: "Function",
            sample: "Chapter 1",
            kind: .function(
                FunctionSpec(
                    functionName: "replace",
                    allowedTargets: [.title, .artist, .album, .albumArtist, .genre, .comment, .filename], // adjust to match your target enum cases
                    parameters: [
                        .init(id: "replace", label: "Text to replace", type: .string),
                        .init(id: "with", label: "New text", type: .string)
                    ]
                )
            )
        )

    ]
}

// MARK: - Steps & Presets

struct TagFormatStep: Identifiable, Codable, Equatable {
    var id = UUID()
    var targetField: TagField = .title
    var pattern: String = "Chapter %track"
    var activeFunction: FunctionSpec? = nil
    var functionIntParams: [String: Int] = [:]
    var functionBoolParams: [String: Bool] = [:]
    var functionStringParams: [String: String] = [:]


    mutating func applyDefaults(from spec: FunctionSpec?) {
        activeFunction = spec
        functionIntParams = [:]
        functionBoolParams = [:]
        functionStringParams = [:]

        guard let spec else { return }

        for param in spec.parameters {
            let resolved = param.defaultValue ?? fallbackDefault(for: param.type)
            switch resolved {
            case .int(let value):
                functionIntParams[param.id] = value
            case .bool(let value):
                functionBoolParams[param.id] = value
            case .string(let value):
                functionStringParams[param.id] = value

            }
        }
    }

    private func fallbackDefault(for type: FunctionParamType) -> FunctionParamDefaultValue {
        switch type {
        case .int: return .int(0)
        case .bool: return .bool(false)
        case .string: return .string("")

        }
    }
}

struct TagFormatPreset: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var steps: [TagFormatStep]
    var lastUsed: Date = .now

    var summary: String {
        steps.map { step in
            if let spec = step.activeFunction, spec.allowedTargets.contains(step.targetField) {
                let paramsSummary = spec.parameters.map { param in
                    switch param.type {
                    case .int:
                        let val = step.functionIntParams[param.id] ?? 1
                        return "\(param.label): \(val)"
                    case .bool:
                        let val = step.functionBoolParams[param.id] ?? true
                        return "\(param.label): \(val ? "On" : "Off")"
                    case .string:
                        let val = step.functionStringParams[param.id] ?? ""
                        return "\(param.label): \"\(val)\""
                    }
                }.joined(separator: ", ")

                return "%\(step.targetField.tokenName) = %\(spec.functionName)(\(paramsSummary))"
            }
            return "%\(step.targetField.tokenName) = \(step.pattern)"
        }.joined(separator: "  •  ")
    }
}

// MARK: - Preset Persistence

/// Stores up to 12 deduplicated recent/saved Tag Formatter workflows in UserDefaults.
final class TagPatternStore: ObservableObject {
    @Published var history: [TagFormatPreset] = [] {
        didSet { save() }
    }

    private let storageKey = "MediaTag.SavedTagFormatPatterns.v1"
    private let maxHistory = 12

    init() {
        load()
    }

    func recordUsage(steps: [TagFormatStep], customName: String? = nil) {
        let cleanedSteps = steps.filter { step in
            if let spec = step.activeFunction, spec.allowedTargets.contains(step.targetField) {
                return true
            }
            return !step.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !cleanedSteps.isEmpty else { return }

        let signature = cleanedSteps.map(stepSignature).joined(separator: "|")
        history.removeAll { existing in
            existing.steps.map(stepSignature).joined(separator: "|") == signature
        }

        let trimmedCustom = customName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = !trimmedCustom.isEmpty
            ? trimmedCustom
            : ""

        let entry = TagFormatPreset(name: name, steps: cleanedSteps, lastUsed: .now)
        history.insert(entry, at: 0)
        if history.count > maxHistory {
            history = Array(history.prefix(maxHistory))
        }
    }

    
    
    
    
    private func stepSignature(_ step: TagFormatStep) -> String {
        if let spec = step.activeFunction, spec.allowedTargets.contains(step.targetField) {
            let ints = step.functionIntParams.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            let bools = step.functionBoolParams.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            let strings = step.functionStringParams.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            return "\(step.targetField.rawValue):fn(\(spec.functionName))[\(ints)|\(bools)|\(strings)]"
        }
        return "\(step.targetField.rawValue):pat(\(step.pattern))"
    }

    private func stepDisplaySummary(_ step: TagFormatStep) -> String {
        if let spec = step.activeFunction, spec.allowedTargets.contains(step.targetField) {
            let paramsSummary = spec.parameters.map { param in
                switch param.type {
                case .int:
                    let val = step.functionIntParams[param.id] ?? 1
                    return "\(param.label): \(val)"
                case .bool:
                    let val = step.functionBoolParams[param.id] ?? true
                    return "\(param.label): \(val ? "On" : "Off")"
                case .string:
                    let val = step.functionStringParams[param.id] ?? ""
                    return "\(param.label): \"\(val)\""
                }
            }.joined(separator: ", ")

            return "%\(step.targetField.tokenName) = %\(spec.functionName)(\(paramsSummary))"
        }
        return "%\(step.targetField.tokenName) = \(step.pattern)"
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([TagFormatPreset].self, from: data) else {
            history = [
                TagFormatPreset(
                    name: "Chapter Title from Track",
                    steps: [TagFormatStep(targetField: .title, pattern: "Chapter %track")]
                )
            ]
            return
        }
        history = decoded
    }

    private func save() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}
