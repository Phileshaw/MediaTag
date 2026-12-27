//
//  AudioPreviewPlayer.swift
//  MediaTag
//
//  Created by Phil on 18/12/2026.
//
//  Simpler AVAudioPlayer-based preview player with playlist navigation,
//  volume clamping, seek, and security-scoped URL management.
//  (Superseded in ContentView by GaplessAudioPreviewPlayer.)
//

import AVFoundation
import Foundation
import Observation

// MARK: - Audio Preview Player

@MainActor
@Observable
final class AudioPreviewPlayer: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private(set) var playingURL: URL?
    private(set) var isPlaying = false
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0

    private var scopedURL: URL?
    private(set) var lastError: String?

    private var playlist: [URL] = []
    private var currentIndex: Int?
    // Distinguishes user/switch-initiated stops from natural end-of-track callbacks.
    private var manualStop = false

    var onTrackChanged: ((URL?) -> Void)?
    var onQueueFinished: (() -> Void)?

    //private var volumeStorage: Float = 0.4

    var volume: Float = 0.4 {
        didSet {
            let clamped = max(0, min(1, volume))
            if volume != clamped {
                volume = clamped
                return
            }
            player?.volume = clamped
        }
    }

    func setVolume(_ value: Float) {
        volume = value
    }
    
    var playingTitle: String {
        playingURL?.deletingPathExtension().lastPathComponent ?? "Nothing playing"
    }


    var canPlayPrevious: Bool {
        guard let idx = currentIndex else { return false }
        return idx > 0
    }

    var canPlayNext: Bool {
        guard let idx = currentIndex else { return false }
        return idx + 1 < playlist.count
    }

    // MARK: - Playback & Queue Controls

    func seek(to time: TimeInterval) {
        guard let player else { return }
        let clamped = max(0, min(time, player.duration))
        player.currentTime = clamped
        currentTime = clamped
    }

    func syncProgress() {
        guard let player else {
            currentTime = 0
            duration = 0
            isPlaying = false
            return
        }
        currentTime = player.currentTime
        duration = player.duration
        isPlaying = player.isPlaying
    }

    func setQueue(_ urls: [URL], startingAt url: URL? = nil) {
        playlist = urls
        if let url, let idx = urls.firstIndex(of: url) {
            currentIndex = idx
        } else if let playingURL, let idx = urls.firstIndex(of: playingURL) {
            currentIndex = idx
        } else {
            currentIndex = nil
        }
    }

    func play(url: URL, in queue: [URL]? = nil) {
        if let queue {
            playlist = queue
        } else if playlist.isEmpty {
            playlist = [url]
        }

        currentIndex = playlist.firstIndex(of: url)
        startPlayback(url: url)
    }

    func togglePlayPause() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    func playNext() {
        guard let idx = currentIndex, idx + 1 < playlist.count else {
            stop()
            onQueueFinished?()
            return
        }
        let nextIndex = idx + 1
        currentIndex = nextIndex
        startPlayback(url: playlist[nextIndex])
    }

    func playPrevious() {
        guard let idx = currentIndex, idx > 0 else { return }
        let prevIndex = idx - 1
        currentIndex = prevIndex
        startPlayback(url: playlist[prevIndex])
    }

    func stop() {
        manualStop = true
        player?.stop()
        player = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        playingURL = nil
        releaseScopedAccess()
        onTrackChanged?(nil)
    }

    // MARK: - Delegate & Internals

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            isPlaying = false
            currentTime = 0

            if manualStop {
                manualStop = false
                return
            }

            if flag {
                playNext()
            } else {
                stop()
            }
        }
    }

    private func startPlayback(url: URL) {
        manualStop = true
        player?.stop()
        releaseScopedAccess()

        if url.startAccessingSecurityScopedResource() {
            scopedURL = url
        }

        do {
            let audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer.delegate = self
            audioPlayer.volume = volume
            audioPlayer.prepareToPlay()
            audioPlayer.play()

            player = audioPlayer
            playingURL = url
            duration = audioPlayer.duration
            currentTime = 0
            isPlaying = true
            manualStop = false
            lastError = nil
            onTrackChanged?(url)
        } catch {
            lastError = error.localizedDescription
            stop()
        }
    }

    private func releaseScopedAccess() {
        if let scopedURL {
            scopedURL.stopAccessingSecurityScopedResource()
            self.scopedURL = nil
        }
    }
}
