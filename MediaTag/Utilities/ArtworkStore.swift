//
//  ArtworkStore.swift
//  MediaTag
//
//  Created by Phil on 29/12/2026.
//

import AppKit
import CryptoKit
import Foundation

final class ArtworkStore: @unchecked Sendable {
    static let shared = ArtworkStore()

    private let lock = NSLock()
    private var blobsByID: [String: Data] = [:]
    private let decodedCache = NSCache<NSString, NSImage>()

    private init() {
        decodedCache.countLimit = 64
        decodedCache.totalCostLimit = 64 * 1024 * 1024
    }

    static func digest(for data: Data) -> String {
        let hash = SHA256.hash(data: data)
        return hash.compactMap { String(format: "%02x", $0) }.joined()
    }

    /// Returns the canonical ID for `data`, storing the blob only if unseen.
    @discardableResult
    func intern(_ data: Data?) -> String? {
        guard let data, !data.isEmpty else { return nil }
        let id = Self.digest(for: data)

        lock.lock()
        defer { lock.unlock() }
        if blobsByID[id] == nil {
            blobsByID[id] = data
        }
        return id
    }

    func data(for id: String?) -> Data? {
        guard let id else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return blobsByID[id]
    }

    func image(for id: String?) -> NSImage? {
        guard let id else { return nil }
        let key = id as NSString
        if let cached = decodedCache.object(forKey: key) {
            return cached
        }
        guard let bytes = data(for: id), let image = NSImage(data: bytes) else { return nil }
        let cost = bytes.count
        decodedCache.setObject(image, forKey: key, cost: cost)
        return image
    }

    /// Drops blobs no longer referenced by any live or undoable `TrackItem`.
    func prune(keeping referencedIDs: Set<String>) {
        lock.lock()
        defer { lock.unlock() }
        blobsByID = blobsByID.filter { referencedIDs.contains($0.key) }
    }
}
