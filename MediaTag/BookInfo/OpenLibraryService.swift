//
//  OpenLibraryService.swift
//  MediaTag
//
//  Created by Phil on 14/12/2026.
//
//  HTTP client and DTOs for searching Open Library books, fetching work
//  synopses/subjects, and picking a usable genre from subject tags.
//

import Foundation
import SwiftUI

// MARK: - Open Library Models

struct BookCandidate: Identifiable, Hashable {
    let id: String
    let workKey: String
    let title: String
    let authorName: String
    let firstPublishYear: Int?
    let coverID: Int?
    var synopsis: String?
    var subjects: [String] = []
    var genre: String?
    var squareCoverData: Data?
    
    var coverURL: URL? {
        guard let coverID else { return nil }
        return URL(string: "https://covers.openlibrary.org/b/id/\(coverID)-M.jpg")
    }
}

struct BookFieldSelection {
    var applyAuthor = true
    var applyAlbumArtist = true
    var applyAlbum = true
    var applyYear = true
    var applyGenre = true
    var applyComments = false
    var applyArtwork = false
    var synopsisOverride: String? = nil
}

struct WorkDetails: Sendable {
    let synopsis: String?
    let subjects: [String]
}

enum OpenLibraryError: LocalizedError {
    case invalidURL
    case badResponse(Int)
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Could not construct a valid Open Library request URL."
        case .badResponse(let code):
            return "Open Library returned HTTP \(code)."
        case .decodingFailed:
            return "Could not decode the Open Library response."
        }
    }
}

// MARK: - Open Library Client

actor OpenLibraryService {
    private let session: URLSession
    private let userAgent = "MediaTag/1.0 (macOS SwiftUI client)"

    init(session: URLSession = .shared) {
        self.session = session
    }

    func searchBooks(title: String, author: String) async throws -> [BookCandidate] {
        var components = URLComponents(string: "https://openlibrary.org/search.json")
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "limit", value: "20"),
            URLQueryItem(name: "fields", value: "key,title,author_name,first_publish_year,cover_i")
        ]

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)

        if !trimmedTitle.isEmpty {
            queryItems.append(URLQueryItem(name: "title", value: trimmedTitle))
        }
        if !trimmedAuthor.isEmpty {
            queryItems.append(URLQueryItem(name: "author", value: trimmedAuthor))
        }
        if trimmedTitle.isEmpty && trimmedAuthor.isEmpty {
            return []
        }

        components?.queryItems = queryItems
        guard let url = components?.url else {
            throw OpenLibraryError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenLibraryError.decodingFailed
        }
        guard (200...299).contains(http.statusCode) else {
            throw OpenLibraryError.badResponse(http.statusCode)
        }

        let decoded = try JSONDecoder().decode(SearchResponse.self, from: data)
        return decoded.docs.enumerated().map { index, doc in
            BookCandidate(
                id: "\(doc.key)#\(index)",
                workKey: doc.key,
                title: doc.title,
                authorName: doc.authorName?.joined(separator: ", ") ?? "",
                firstPublishYear: doc.firstPublishYear,
                coverID: doc.coverID,
                synopsis: nil
            )
        }
    }

    func fetchSynopsis(forWorkKey workKey: String) async throws -> String? {
        let normalizedKey = workKey.hasPrefix("/") ? workKey : "/\(workKey)"
        guard let url = URL(string: "https://openlibrary.org\(normalizedKey).json") else {
            throw OpenLibraryError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenLibraryError.decodingFailed
        }
        guard (200...299).contains(http.statusCode) else {
            throw OpenLibraryError.badResponse(http.statusCode)
        }

        let work = try JSONDecoder().decode(WorkDetailsResponse.self, from: data)
        return work.description?.text
    }

    private struct SearchResponse: Decodable {
        let docs: [SearchDoc]
    }

    private struct SearchDoc: Decodable {
        let key: String
        let title: String
        let authorName: [String]?
        let firstPublishYear: Int?
        let coverID: Int?

        enum CodingKeys: String, CodingKey {
            case key
            case title
            case authorName = "author_name"
            case firstPublishYear = "first_publish_year"
            case coverID = "cover_i"
        }
    }

    private struct WorkDetailsResponse: Decodable {
        let description: FlexibleText?
        let subjects: [String]?
    }

    func fetchWorkDetails(forWorkKey workKey: String) async throws -> WorkDetails {
        let normalizedKey = workKey.hasPrefix("/") ? workKey : "/\(workKey)"
        guard let url = URL(string: "https://openlibrary.org\(normalizedKey).json") else {
            throw OpenLibraryError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenLibraryError.decodingFailed
        }
        guard (200...299).contains(http.statusCode) else {
            throw OpenLibraryError.badResponse(http.statusCode)
        }

        let work = try JSONDecoder().decode(WorkDetailsResponse.self, from: data)
        return WorkDetails(
            synopsis: work.description?.text,
            subjects: work.subjects ?? []
        )
    }
    
    /// Picks the first non-boilerplate Open Library subject (skipping `"--"` subheadings and library tags).
    nonisolated static func bestGenre(from subjects: [String]?) -> String? {
        guard let subjects else { return nil }
        let ignoredTerms = ["accessible book", "protected daisy", "in library", "bestseller", "large type", "reading level"]
        return subjects
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { subject in
                let lower = subject.lowercased()
                return !subject.isEmpty
                && !subject.contains("--")
                && !ignoredTerms.contains(where: lower.contains)
            }
    }
    
    
    /// Open Library's `description` field may be either a plain JSON string or `{ "value": "..." }`.
    private enum FlexibleText: Decodable {
        case string(String)
        case object(TextValue)

        struct TextValue: Decodable {
            let value: String
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let str = try? container.decode(String.self) {
                self = .string(str)
            } else if let obj = try? container.decode(TextValue.self) {
                self = .object(obj)
            } else {
                throw DecodingError.typeMismatch(
                    FlexibleText.self,
                    DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Expected String or {value: String}")
                )
            }
        }

        var text: String {
            switch self {
            case .string(let s): return s
            case .object(let o): return o.value
            }
        }
    }
}
