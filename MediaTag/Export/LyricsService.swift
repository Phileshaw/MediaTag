//
//  LyricsService.swift
//  MediaTag
//
//  Created by Phil on 17/12/2026.
//
//  In-memory cached LRCLIB client that tries an exact `/api/get` lookup first
//  and falls back to `/api/search` ranked by closest track duration.
//

import Foundation

// MARK: - LRCLIB Models

nonisolated struct LRCLibTrack: Decodable, Sendable {
    let id: Int?
    let name: String?
    let artistName: String?
    let albumName: String?
    let duration: Double?
    let instrumental: Bool?
    let plainLyrics: String?
    let syncedLyrics: String?
}

enum LyricsLookupOutcome: Sendable {
    case found(String)
    case instrumental
    case notFound
}

// MARK: - Lyrics Service Client

actor LyricsService {
    private var cache: [String: LyricsLookupOutcome] = [:]
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 12
            config.timeoutIntervalForResource = 20
            self.session = URLSession(configuration: config)
        }
    }

    func fetchLyrics(
        title: String?,
        artist: String?,
        album: String?,
        durationSeconds: Int?,
        preferSynced: Bool = false
    ) async -> LyricsLookupOutcome {
        let cleanTitle = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = (artist ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !cleanArtist.isEmpty else {
            return .notFound
        }

        let cleanAlbum = (album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cacheKey = [
            cleanArtist.lowercased(),
            cleanTitle.lowercased(),
            cleanAlbum.lowercased(),
            durationSeconds.map(String.init) ?? "",
            preferSynced ? "synced" : "plain"
        ].joined(separator: "|")

        if let cached = cache[cacheKey] {
            return cached
        }

        // 1. Exact/best match via /api/get
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "track_name", value: cleanTitle),
            URLQueryItem(name: "artist_name", value: cleanArtist)
        ]
        if !cleanAlbum.isEmpty {
            queryItems.append(URLQueryItem(name: "album_name", value: cleanAlbum))
        }
        if let durationSeconds, durationSeconds > 0 {
            queryItems.append(URLQueryItem(name: "duration", value: String(durationSeconds)))
        }
        components.queryItems = queryItems

        if let url = components.url,
           let outcome = await requestGet(url: url, preferSynced: preferSynced) {
            if case .found = outcome {
                cache[cacheKey] = outcome
                return outcome
            }
            if case .instrumental = outcome {
                cache[cacheKey] = outcome
                return outcome
            }
        }

        // 2. Fallback search via /api/search if /api/get returned 404 or no lyrics text
        let searchOutcome = await searchFallback(
            title: cleanTitle,
            artist: cleanArtist,
            durationSeconds: durationSeconds,
            preferSynced: preferSynced
        )
        cache[cacheKey] = searchOutcome
        return searchOutcome
    }

    private func makeRequest(url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("MediaTag/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func requestGet(url: URL, preferSynced: Bool) async -> LyricsLookupOutcome? {
        do {
            let (data, response) = try await session.data(for: makeRequest(url: url))
            
            //logResponse(label: "requestGet", data: data, response: response)
            
            guard let http = response as? HTTPURLResponse else { return nil }
            if http.statusCode == 404 {
                return .notFound
            }
            guard (200...299).contains(http.statusCode) else {
                return nil
            }
            let record = try JSONDecoder().decode(LRCLibTrack.self, from: data)
            return extractText(from: record, preferSynced: preferSynced)
        } catch {
            return nil
        }
    }

    private func searchFallback(
        title: String,
        artist: String,
        durationSeconds: Int?,
        preferSynced: Bool
    ) async -> LyricsLookupOutcome {
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        components.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist)
        ]
        guard let url = components.url else { return .notFound }

        do {
            let (data, response) = try await session.data(for: makeRequest(url: url))
            
            //logResponse(label: "searchFallback", data: data, response: response)
            
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode) else {
                return .notFound
            }
            let candidates = try JSONDecoder().decode([LRCLibTrack].self, from: data)
            guard !candidates.isEmpty else { return .notFound }

            // Prefer candidates with actual lyrics text, closest to target duration
            let ranked = candidates.sorted { lhs, rhs in
                let lhsDiff = durationDiff(lhs.duration, target: durationSeconds)
                let rhsDiff = durationDiff(rhs.duration, target: durationSeconds)
                return lhsDiff < rhsDiff
            }

            for candidate in ranked {
                if case .found(let text) = extractText(from: candidate, preferSynced: preferSynced) {
                    return .found(text)
                }
            }

            if ranked.first?.instrumental == true {
                return .instrumental
            }
            return .notFound
        } catch {
            return .notFound
        }
    }

    private func durationDiff(_ candidateSeconds: Double?, target: Int?) -> Double {
        guard let target, target > 0, let candidateSeconds else { return 9999 }
        return abs(candidateSeconds - Double(target))
    }

    private func extractText(from record: LRCLibTrack, preferSynced: Bool) -> LyricsLookupOutcome {
        if record.instrumental == true {
            return .instrumental
        }

        let primary = preferSynced ? record.syncedLyrics : record.plainLyrics
        let secondary = preferSynced ? record.plainLyrics : record.syncedLyrics

        let chosen = [primary, secondary]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })

        if let chosen {
            return .found(chosen)
        }
        return .notFound
    }
    
    private func logResponse(label: String, data: Data, response: URLResponse) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        let preview = String(data: data.prefix(400), encoding: .utf8) ?? "<non-utf8>"
        print("[LRCLIB \(label)] HTTP \(status) | body prefix: \(preview)")
    }
    
}
