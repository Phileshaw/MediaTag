//
//  TagFormatModels.swift
//  MediaTag
//
//  Created by Phil on 03/12/2026.
//

import Foundation
import Combine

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
    case filename = "File Name"

    var id: String { rawValue }
    var tokenName: String {
        switch self {
        case .albumArtist: return "albumartist"
        default: return rawValue.lowercased()
        }
    }
}

struct TagToken: Identifiable, Hashable {
    let id = UUID()
    let token: String      // e.g. "%title"
    let label: String      // e.g. "Title"
    let category: String   // e.g. "Tags", "Position", "File"
    let sample: String     // Preview fallback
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
        .init(token: "%filename", label: "File Name", category: "File", sample: "01 - Intro")
    ]
}

struct TagFormatStep: Identifiable, Codable, Equatable {
    var id = UUID()
    var targetField: TagField = .title
    var pattern: String = "Chapter %track"
}

struct TagFormatPreset: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var steps: [TagFormatStep]
    var lastUsed: Date = .now

    var summary: String {
        steps.map { "%\($0.targetField.tokenName) = \($0.pattern)" }.joined(separator: "  •  ")
    }
}

final class TagPatternStore: ObservableObject {
    @Published var history: [TagFormatPreset] = [] {
        didSet { save() }
    }

    private let storageKey = "MediaTag.SavedTagFormatPatterns.v1"
    private let maxHistory = 20

    init() {
        load()
    }

    func recordUsage(steps: [TagFormatStep], customName: String? = nil) {
        let cleanedSteps = steps.filter { !$0.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !cleanedSteps.isEmpty else { return }

        let signature = cleanedSteps.map { "\($0.targetField.rawValue):\($0.pattern)" }.joined(separator: "|")
        history.removeAll { existing in
            existing.steps.map { "\($0.targetField.rawValue):\($0.pattern)" }.joined(separator: "|") == signature
        }

        let name = customName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? customName!
            : cleanedSteps.map { "%\($0.targetField.tokenName) = \($0.pattern)" }.joined(separator: "; ")

        let entry = TagFormatPreset(name: name, steps: cleanedSteps, lastUsed: .now)
        history.insert(entry, at: 0)
        if history.count > maxHistory {
            history = Array(history.prefix(maxHistory))
        }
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
