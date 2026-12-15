//
//  MusicBrainzService.swift
//  MediaTag
//
//  Created by Phil on 15/12/2026.
//

import Foundation

struct MBArtistCredit: Decodable, Sendable {
    let name: String
}

struct MBRecording: Decodable, Sendable {
    let id: String
    let title: String
    let length: Int?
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


enum MusicBrainzError: Error, LocalizedError {
    case invalidURL
    case httpStatus(Int)
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Could not construct a valid MusicBrainz request URL."
        case .httpStatus(let code):
            return "MusicBrainz returned HTTP status \(code)."
        case .decodingFailed:
            return "Failed to decode the MusicBrainz response."
        }
    }
}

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
            URLQueryItem(name: "inc", value: "recordings+artist-credits+release-groups"),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "fmt", value: "json")
        ]

        guard let url = components?.url else { throw MusicBrainzError.invalidURL }
        let data = try await performRequest(url: url)

        do {
            return try JSONDecoder().decode(MBReleaseSearchResponse.self, from: data).releases
        } catch {
            throw MusicBrainzError.decodingFailed
        }
    }

    func fetchReleaseDetails(releaseID: String) async throws -> MBRelease {
        var components = URLComponents(string: "https://musicbrainz.org/ws/2/release/\(releaseID)")
        components?.queryItems = [
            URLQueryItem(name: "inc", value: "recordings+artist-credits+release-groups"),
            URLQueryItem(name: "fmt", value: "json")
        ]

        guard let url = components?.url else { throw MusicBrainzError.invalidURL }
        let data = try await performRequest(url: url)

        do {
            return try JSONDecoder().decode(MBRelease.self, from: data)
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

    private func performRequest(url: URL) async throws -> Data {
        if let last = lastRequestClock {
            let elapsed = last.duration(to: clock.now)
            if elapsed < minimumRequestInterval {
                try await Task.sleep(for: minimumRequestInterval - elapsed)
            }
        }
        lastRequestClock = clock.now

        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MusicBrainzError.httpStatus(-1)
        }
        guard (200...299).contains(http.statusCode) else {
            throw MusicBrainzError.httpStatus(http.statusCode)
        }
        //print("Status:", (response as? HTTPURLResponse)?.statusCode ?? -1)
        //print("Body:", String(data: data, encoding: .utf8) ?? "<non-utf8>")
        
        return data
    }

    private func escapeLucene(_ value: String) -> String {
        value.replacingOccurrences(of: "\"", with: "\\\"")
    }
}
