//
//  MusicBrainzService.swift
//  MediaTag
//
//  Created by Phil on 15/12/2026.
//
//  Rate-limited HTTP client and Decodable DTOs for MusicBrainz release/group
//  lookups, Cover Art Archive downloads, and Wikipedia/Wikidata summary fetches.
//

import Foundation

// MARK: - MusicBrainz Response Models

struct MBArtistCredit: Decodable, Sendable {
    let name: String
}

struct MBRecording: Decodable, Sendable {
    let id: String
    let title: String
    let length: Int?
}

struct MBGenre: Decodable {
    let name: String
    let count: Int?
}

struct MBTrack: Decodable, Sendable {
    let id: String
    let number: String?
    let position: Int?
    let title: String
    let length: Int?
    let recording: MBRecording?

    var durationMs: Int? {
        length ?? recording?.length
    }
}

struct MBMedia: Decodable, Sendable {
    let position: Int?
    let format: String?
    let trackCount: Int?
    let tracks: [MBTrack]?

    enum CodingKeys: String, CodingKey {
        case position
        case format
        case trackCount = "track-count"
        case tracks
    }
}

struct MBReleaseGroup: Decodable, Sendable {
    let id: String
    let title: String?
    let primaryType: String?

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case primaryType = "primary-type"
    }
}

struct MBRelation: nonisolated Decodable, Sendable {
    let type: String?
    let url: MBRelationURL?
}

struct MBRelationURL: nonisolated Decodable, Sendable {
    let resource: String?
}

struct MBReleaseGroupLookup: nonisolated Decodable, Sendable {
    let id: String
    let genres: [MBGenre]?
    let annotation: String?
    let relations: [MBRelation]?
}

struct MBRelease: nonisolated Decodable, Sendable {
    let id: String
    let title: String
    let date: String?
    let country: String?
    let status: String?
    let score: Int?
    let artistCredit: [MBArtistCredit]?
    let releaseGroup: MBReleaseGroup?
    let media: [MBMedia]?

    var genres: [MBGenre]?
    var annotation: String?

    var primaryGenre: String? {
        genres?
            .sorted { ($0.count ?? 0) > ($1.count ?? 0) }
            .first?
            .name
            .capitalized
    }

    var formattedGenres: String? {
        guard let genres, !genres.isEmpty else { return nil }
        let names = genres
            .sorted { ($0.count ?? 0) > ($1.count ?? 0) }
            .prefix(3) // optional: cap at top 3 so noisy releases don't become a wall of text
            .map { $0.name.capitalized }
        return names.joined(separator: ", ")
    }
    
    var cleanedAnnotation: String? {
        guard let annotation, !annotation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        // Strip basic MusicBrainz wiki markup like '''bold''', ''italics'', and [[links]]
        return annotation
            .replacingOccurrences(of: #"'{2,3}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[\[([^\]]+\|)?([^\]]+)\]\]"#, with: "$2", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    enum CodingKeys: String, CodingKey {
        case id
        case title
        case date
        case country
        case status
        case score
        case artistCredit = "artist-credit"
        case releaseGroup = "release-group"
        case media
        case genres
        case annotation
    }

    var releaseYear: String {
        guard let date, date.count >= 4 else { return "" }
        return String(date.prefix(4))
    }

    var artistSummary: String {
        artistCredit?.map(\.name).joined(separator: ", ") ?? ""
    }

    var totalTrackCount: Int {
        guard let media else { return 0 }
        return media.reduce(0) { sum, disc in
            sum + (disc.tracks?.count ?? disc.trackCount ?? 0)
        }
    }
}

private struct MBReleaseSearchResponse: nonisolated Decodable, Sendable {
    let releases: [MBRelease]
}


// MARK: - Errors & Wiki Target

enum MusicBrainzError: Error, LocalizedError {
    case invalidURL
    case httpStatus(Int)
    case decodingFailed
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Could not construct a valid MusicBrainz request URL."
        case .httpStatus(let code):
            return "MusicBrainz returned HTTP status \(code)."
        case .decodingFailed:
            return "Failed to decode the MusicBrainz response."
        case .invalidResponse:
            return "Invalid response received for MusicBrainz."
        }
    }
}

enum WikiTarget: Sendable {
    case wikipediaTitle(String)
    case wikidataID(String)
}

// MARK: - MusicBrainz API Client

/// Serializes API calls inside an actor to enforce MusicBrainz's ~1 req/sec rate limit.
actor MusicBrainzService {
    private let session: URLSession
    private let userAgent: String
    private let minimumRequestInterval: Duration
    private var lastRequestClock: ContinuousClock.Instant?
    private let clock = ContinuousClock()
    
    init(
        userAgent: String = "MediaTag/1.0 (local-desktop-client)",
        minimumRequestInterval: Duration = .milliseconds(1100),
        session: URLSession = .shared
    ) {
        self.userAgent = userAgent
        self.minimumRequestInterval = minimumRequestInterval
        self.session = session
    }
    
    func searchReleases(album: String, artist: String? = nil, limit: Int = 15) async throws -> [MBRelease] {
        var luceneParts: [String] = []
        
        let cleanAlbum = album.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanAlbum.isEmpty {
            luceneParts.append("release:\"\(escapeLucene(cleanAlbum))\"")
        }
        
        if let artist {
            let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanArtist.isEmpty, cleanArtist.caseInsensitiveCompare("Unknown Artist") != .orderedSame {
                luceneParts.append("artist:\"\(escapeLucene(cleanArtist))\"")
            }
        }
        
        guard !luceneParts.isEmpty else { return [] }
        
        var components = URLComponents(string: "https://musicbrainz.org/ws/2/release/")
        components?.queryItems = [
            URLQueryItem(name: "query", value: luceneParts.joined(separator: " AND ")),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "fmt", value: "json")
        ]
        
        guard let url = components?.url else {
            throw MusicBrainzError.invalidURL
        }
        
        let data = try await performRequest(url: url)
        
        do {
            return try JSONDecoder().decode(MBReleaseSearchResponse.self, from: data).releases
        } catch {
#if DEBUG
            print("searchReleases decode error:", error)
#endif
            throw MusicBrainzError.decodingFailed
        }
    }
    
    
    
    func fetchReleaseDetails(releaseID: String) async throws -> MBRelease {
        var components = URLComponents(string: "https://musicbrainz.org/ws/2/release/\(releaseID)")
        components?.queryItems = [
            URLQueryItem(name: "inc", value: "recordings+artist-credits+release-groups+genres+annotation"),
            URLQueryItem(name: "fmt", value: "json")
        ]
        
        guard let url = components?.url else { throw MusicBrainzError.invalidURL }
        let data = try await performRequest(url: url)
        
        
        //if let rawJSON = String(data: data, encoding: .utf8) {
        //    print("MB Lookup Raw JSON:\n\(rawJSON)")
        //}
        
        do {
            return try JSONDecoder().decode(MBRelease.self, from: data)
        } catch {
            throw MusicBrainzError.decodingFailed
        }
    }
    
    func fetchReleaseGroup(releaseGroupID: String) async throws -> MBReleaseGroupLookup {
        var components = URLComponents(string: "https://musicbrainz.org/ws/2/release-group/\(releaseGroupID)")
        components?.queryItems = [
            URLQueryItem(name: "inc", value: "genres+annotation+url-rels"),
            URLQueryItem(name: "fmt", value: "json")
        ]
        
        guard let url = components?.url else { throw MusicBrainzError.invalidURL }
        let data = try await performRequest(url: url)
        
        
        //if let rawJSON = String(data: data, encoding: .utf8) {
        //    print("MB Lookup Raw JSON:\n\(rawJSON)")
        //}
        
        do {
            return try JSONDecoder().decode(MBReleaseGroupLookup.self, from: data)
        } catch {
            throw MusicBrainzError.decodingFailed
        }
    }
    
    
    func fetchCoverArt(releaseID: String, releaseGroupID: String? = nil) async -> Data? {
        let candidateURLs: [URL] = [
            URL(string: "https://coverartarchive.org/release/\(releaseID)/front"),
            releaseGroupID.flatMap { URL(string: "https://coverartarchive.org/release-group/\($0)/front") }
        ].compactMap { $0 }
        
        for url in candidateURLs {
            var request = URLRequest(url: url)
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("application/json, image/*", forHTTPHeaderField: "Accept")
            
            do {
                let (data, response) = try await session.data(for: request)
                if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty {
                    return data
                }
            } catch {
                continue
            }
        }
        return nil
    }
    
    // MARK: - Rate Limiting & Retry

    /// Enforces `minimumRequestInterval` between consecutive MusicBrainz calls and retries 503 responses.
    private func performRequest(url: URL) async throws -> Data {
        let retryDelays: [Duration?] = [.milliseconds(100), .milliseconds(100), .milliseconds(300), .milliseconds(300), .milliseconds(500), nil]
        
        for delay in retryDelays {
            if let last = lastRequestClock {
                let elapsed = last.duration(to: clock.now)
                if elapsed < minimumRequestInterval {
                    let remaining = minimumRequestInterval - elapsed
                    lastRequestClock = clock.now + remaining
                    try await Task.sleep(for: remaining)
                } else {
                    lastRequestClock = clock.now
                }
            } else {
                lastRequestClock = clock.now
            }
            
            var request = URLRequest(url: url)
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw MusicBrainzError.httpStatus(-1)
            }
            
            if (200...299).contains(http.statusCode) {
                return data
            }
            
            if http.statusCode == 503, let wait = delay {
                try await Task.sleep(for: max(wait, minimumRequestInterval))
                continue
            }
            
            throw MusicBrainzError.httpStatus(http.statusCode)
        }
        
        throw MusicBrainzError.httpStatus(503)
    }
    
    private func escapeLucene(_ value: String) -> String {
        value.replacingOccurrences(of: "\"", with: "\\\"")
    }
    
    
    // MARK: - Wikipedia / Wikidata Summaries

    struct WikipediaSummary: Decodable {
        let title: String
        let description: String? // e.g., "1973 studio album by Pink Floyd"
        let extract: String?     // Full lead paragraph(s) in plain text
    }
    

    
    private struct WikidataSitelink: nonisolated Decodable {
        let title: String
    }
    
    
    private struct WikidataEntity: nonisolated Decodable {
        let sitelinks: [String: WikidataSitelink]?
    }
    
    private struct WikidataEntityResponse: nonisolated Decodable {
        let entities: [String: WikidataEntity]
    }
    
    func fetchWikipediaSummary(pageTitle: String) async -> String? {
        let encoded = pageTitle
            .replacingOccurrences(of: " ", with: "_")
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? pageTitle

        guard let url = URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\(encoded)") else {
            return nil
        }

        var request = URLRequest(url: url, timeoutInterval: 6)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let summary = try? JSONDecoder().decode(WikipediaSummary.self, from: data) else {
            return nil
        }

        return summary.extract
    }

    func fetchWikidataEnglishTitle(qid: String) async -> String? {
        guard let url = URL(string: "https://www.wikidata.org/wiki/Special:EntityData/\(qid).json") else {
            return nil
        }

        var request = URLRequest(url: url, timeoutInterval: 6)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(WikidataEntityResponse.self, from: data),
              let title = decoded.entities[qid]?.sitelinks?["enwiki"]?.title else {
            return nil
        }

        return title
    }
    
}
