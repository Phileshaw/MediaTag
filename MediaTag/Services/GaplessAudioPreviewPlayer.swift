//
//  GaplessAudioPreviewPlayer.swift
//  MediaTag
//
//  Created by Phil on 20/12/2026.
//

import AVFoundation
import Foundation
import Observation

@MainActor
@Observable
final class GaplessAudioPreviewPlayer {
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()

    private var currentFile: AVAudioFile?
    private var preloadedFile: AVAudioFile?
    private var preloadedURL: URL?

    private var activeScopes: [URL: Bool] = [:]
    private var playlist: [URL] = []
    private var currentIndex: Int?
    private var generation: UInt64 = 0
    private var trackOffsetSeconds: TimeInterval = 0
    private var isEngineConfigured = false

    private(set) var playingURL: URL?
    private(set) var isPlaying = false
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var lastError: String?

    var onTrackChanged: ((URL?) -> Void)?
    var onQueueFinished: (() -> Void)?

    
    
    private struct ScheduledTrack {
        let index: Int
        let url: URL
        let file: AVAudioFile
        let startFrameInStream: AVAudioFramePosition
        let frameCount: AVAudioFrameCount
        let sampleRate: Double
        let startOffsetSeconds: TimeInterval
    }
    
    private var scheduledTracks: [ScheduledTrack] = []
    private var nextScheduleStartFrame: AVAudioFramePosition = 0
    private var baseStreamFrame: AVAudioFramePosition = 0
    
    private func connectPlayerNode(format: AVAudioFormat?) throws {
        try engine.connectNode(playerNode, to: engine.mainMixerNode, format: format)
    }
    
    var volume: Float = 0.4 {
        didSet {
            let clamped = max(0, min(1, volume))
            if volume != clamped {
                volume = clamped
                return
            }
            engine.mainMixerNode.outputVolume = clamped
        }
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

    
    init() {
        do {
            try configureEngineIfNeeded()
        } catch {
            lastError = error.localizedDescription
        }
    }
    func setVolume(_ value: Float) {
        volume = value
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
        preloadNextTrackIfNeeded()
    }

    
    
    func play(url: URL, in queue: [URL]? = nil) throws {
        if let queue {
            playlist = queue
        } else if playlist.isEmpty {
            playlist = [url]
        }
        currentIndex = playlist.firstIndex(of: url)
        try startPlayback(url: url, startFrame: 0)
    }

    func togglePlayPause() {
        guard currentFile != nil else { return }
        if isPlaying {
            playerNode.pause()
            isPlaying = false
        } else {
            do {
                try ensureEngineRunning()
                try playerNode.playAudio()
                isPlaying = true
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func playNext() throws {
        guard let idx = currentIndex, idx + 1 < playlist.count else {
            stop()
            onQueueFinished?()
            return
        }
        let nextIndex = idx + 1
        currentIndex = nextIndex
        try startPlayback(url: playlist[nextIndex], startFrame: 0)
    }

    func playPrevious() throws {
        guard let idx = currentIndex, idx > 0 else { return }
        let prevIndex = idx - 1
        currentIndex = prevIndex
        try startPlayback(url: playlist[prevIndex], startFrame: 0)
    }

    func seek(to time: TimeInterval) throws {
        guard let file = currentFile else { return }
        let sampleRate = file.processingFormat.sampleRate
        guard sampleRate > 0 else { return }

        let clampedTime = max(0, min(time, duration))
        let startFrame = AVAudioFramePosition(clampedTime * sampleRate)
        let remaining = file.length - startFrame
        guard remaining > 0 else {
            try playNext()
            return
        }
        
        let frameCount = AVAudioFrameCount(min(remaining, AVAudioFramePosition(UInt32.max)))
        
        generation &+= 1
        let currentGen = generation

        playerNode.stop()
        preloadedFile = nil
        
        preloadNextTrackIfNeeded()
        resetScheduledTimeline(startingAtFrame: 0)
        
        recordScheduledTrack(
            index: currentIndex ?? 0,
            url: file.url,
            file: file,
            frameCountOverride: frameCount,
            startOffsetSeconds: clampedTime
        )
        
        
        trackOffsetSeconds = clampedTime
        currentTime = clampedTime

        try scheduleFileSegment(
            file,
            from: startFrame,
            frameCount: frameCount,
            generation: currentGen,
            isCurrentTrack: true
        )
        
        preloadNextTrackIfNeeded()

        do {
            try ensureEngineRunning()
            try playerNode.playAudio()
            
            isPlaying = true
        } catch {
            lastError = error.localizedDescription
            stop()
        }
    }

    func syncProgress() {
        guard engine.isRunning,
              let nodeTime = playerNode.lastRenderTime,
              let playerTime = playerNode.playerTime(forNodeTime: nodeTime),
              playerTime.sampleRate > 0 else { return }

        let streamFrame = baseStreamFrame + playerTime.sampleTime

        if let active = scheduledTracks.first(where: {
            streamFrame >= $0.startFrameInStream &&
            streamFrame < $0.startFrameInStream + AVAudioFramePosition($0.frameCount)
        }) {
            if active.url != playingURL {
                currentIndex = active.index
                currentFile = active.file
                playingURL = active.url
                duration = active.sampleRate > 0 ? Double(active.file.length) / active.sampleRate : 0
                trackOffsetSeconds = 0
                onTrackChanged?(active.url)
                preloadNextTrackIfNeeded()
            }
            trackOffsetSeconds = active.startOffsetSeconds
            let localFrames = max(0, streamFrame - active.startFrameInStream)
            currentTime = min(duration, active.startOffsetSeconds + Double(localFrames) / active.sampleRate)
            
        }
    }

    func stop() {
        generation &+= 1
        playerNode.stop()
        currentFile = nil
        preloadedFile = nil
        preloadedURL = nil
        playingURL = nil
        currentIndex = nil
        trackOffsetSeconds = 0
        currentTime = 0
        duration = 0
        isPlaying = false
        releaseAllScopes()
        onTrackChanged?(nil)
    }

    // MARK: - Private

    private func configureEngineIfNeeded() throws {
        guard !isEngineConfigured else { return }
        engine.attach(playerNode)
        try engine.connectNode(playerNode, to: engine.mainMixerNode, format: nil)
        //engine.connect(playerNode, to: engine.mainMixerNode, format: nil)
        engine.mainMixerNode.outputVolume = volume
        engine.prepare()
        isEngineConfigured = true
    }

    private func ensureEngineRunning() throws {
        try configureEngineIfNeeded()
        engine.mainMixerNode.outputVolume = volume
        if !engine.isRunning {
            try engine.start()
        }
    }

    private func startPlayback(url: URL, startFrame: AVAudioFramePosition) throws {
        generation &+= 1
        let currentGen = generation

        playerNode.stop()
        resetScheduledTimeline(startingAtFrame: 0)
        releaseUnusedScopes(keeping: [url, nextQueuedURL].compactMap { $0 })

        do {
            let file = try openAudioFile(url: url)
            let sampleRate = file.processingFormat.sampleRate
            let totalDuration = sampleRate > 0 ? Double(file.length) / sampleRate : 0
            //let startOffsetSeconds = sampleRate > 0 ? Double(startFrame) / sampleRate : 0
            // Reconnect mixer to match the active file's channel/sample format cleanly.
            engine.disconnectNodeOutput(playerNode)
            
            try engine.connectNode(playerNode, to: engine.mainMixerNode, format: file.processingFormat)
            //engine.connect(playerNode, to: engine.mainMixerNode, format: file.processingFormat)
            engine.mainMixerNode.outputVolume = volume

            currentFile = file
            playingURL = url
            duration = totalDuration
            trackOffsetSeconds = sampleRate > 0 ? Double(startFrame) / sampleRate : 0
            currentTime = trackOffsetSeconds
            lastError = nil

            let remaining = max(0, file.length - startFrame)
            if remaining > 0 {
                let frameCount = AVAudioFrameCount(min(remaining, AVAudioFramePosition(UInt32.max)))
                try scheduleFileSegment(
                    file,
                    from: startFrame,
                    frameCount: frameCount,
                    generation: currentGen,
                    isCurrentTrack: true
                )
                recordScheduledTrack(
                    index: currentIndex ?? 0,
                    url: url,
                    file: file,
                    frameCountOverride: frameCount,
                    startOffsetSeconds: trackOffsetSeconds
                )
            }

            preloadNextTrackIfNeeded()

            try ensureEngineRunning()
            try playerNode.playAudio()
            isPlaying = true
            onTrackChanged?(url)
        } catch {
            lastError = error.localizedDescription
            stop()
        }
    }

    private var nextQueuedURL: URL? {
        guard let idx = currentIndex, idx + 1 < playlist.count else { return nil }
        return playlist[idx + 1]
    }

    private func preloadNextTrackIfNeeded() {
        guard let nextURL = nextQueuedURL else {
            preloadedFile = nil
            preloadedURL = nil
            return
        }

        if preloadedURL == nextURL, let file = preloadedFile {
            schedulePreloadedFile(file, url: nextURL, generation: generation)
            return
        }

        do {
            let file = try openAudioFile(url: nextURL)
            preloadedFile = file
            preloadedURL = nextURL
            schedulePreloadedFile(file, url: nextURL, generation: generation)
        } catch {
            preloadedFile = nil
            preloadedURL = nil
        }
    }
    
    private final class SendableBox<Value>: @unchecked Sendable {
        let value: Value
        init(_ value: Value) { self.value = value }
    }
    
    private final class WeakPlayer: @unchecked Sendable {
        weak var player: GaplessAudioPreviewPlayer?
        init(_ player: GaplessAudioPreviewPlayer) { self.player = player }
    }

    private func schedulePreloadedFile(_ file: AVAudioFile, url: URL, generation: UInt64) {
        guard let activeFile = currentFile,
              file.processingFormat == activeFile.processingFormat else { return }

        let frames = AVAudioFrameCount(min(file.length, AVAudioFramePosition(UInt32.max)))
        guard frames > 0 else { return }

        let weakPlayer = WeakPlayer(self)
        let targetGen = generation
        let targetURL = url
        let sampleRate = file.processingFormat.sampleRate
        let frameLength = file.length
        let boxedFile = SendableBox(file)
        
        let nextIndex = (currentIndex ?? 0) + 1
        guard playlist.indices.contains(nextIndex) else { return }
        recordScheduledTrack(index: nextIndex, url: url, file: file)
        
        playerNode.scheduleFile(file, at: nil, completionCallbackType: .dataPlayedBack) { _ in
            Task { @MainActor in
                guard let player = weakPlayer.player, player.generation == targetGen else { return }
                let file = boxedFile.value
                player.currentIndex = (player.currentIndex ?? 0) + 1
                player.currentFile = file
                player.playingURL = targetURL
                player.preloadedFile = nil
                player.preloadedURL = nil
                player.trackOffsetSeconds = 0
                player.currentTime = 0
                player.duration = sampleRate > 0 ? Double(frameLength) / sampleRate : 0
                player.onTrackChanged?(targetURL)
                player.preloadNextTrackIfNeeded()
            }
        }
    }

    private func resetScheduledTimeline(startingAtFrame frame: AVAudioFramePosition = 0) {
        scheduledTracks.removeAll()
        nextScheduleStartFrame = frame
        baseStreamFrame = frame
    }
    
    private func recordScheduledTrack(
        index: Int,
        url: URL,
        file: AVAudioFile,
        frameCountOverride: AVAudioFrameCount? = nil,
        startOffsetSeconds: TimeInterval = 0
    ) {
        let frames = frameCountOverride ?? AVAudioFrameCount(min(file.length, AVAudioFramePosition(UInt32.max)))
        let sr = file.processingFormat.sampleRate
        scheduledTracks.append(ScheduledTrack(
            index: index,
            url: url,
            file: file,
            startFrameInStream: nextScheduleStartFrame,
            frameCount: frames,
            sampleRate: sr,
            startOffsetSeconds: startOffsetSeconds
        ))
        nextScheduleStartFrame += AVAudioFramePosition(frames)
    }
    
    private func scheduleFileSegment(
        _ file: AVAudioFile,
        from startFrame: AVAudioFramePosition,
        frameCount: AVAudioFrameCount,
        generation: UInt64,
        isCurrentTrack: Bool
    ) throws {
        guard let segment = try? AVAudioFile(forReading: file.url) else { return }
        
        let weakPlayer = WeakPlayer(self)
        let targetGen = generation
        let trackFlag = isCurrentTrack
        
        playerNode.scheduleSegment(
            segment,
            startingFrame: startFrame,
            frameCount: frameCount,
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { _ in
            Task { @MainActor in
                guard let player = weakPlayer.player, player.generation == targetGen, trackFlag else { return }
                if player.preloadedFile == nil {
                    if let idx = player.currentIndex, idx + 1 < player.playlist.count {
                        do {
                            try player.playNext()
                        } catch {
                            player.lastError = error.localizedDescription
                            player.stop()
                        }
                    } else {
                        player.stop()
                        player.onQueueFinished?()
                    }
                }
            }
        }
    }
    

    
    private func openAudioFile(url: URL) throws -> AVAudioFile {
        if activeScopes[url] == nil {
            activeScopes[url] = url.startAccessingSecurityScopedResource()
        }
        return try AVAudioFile(forReading: url)
    }

    private func releaseUnusedScopes(keeping urls: [URL]) {
        let keepSet = Set(urls)
        for (url, started) in activeScopes where !keepSet.contains(url) {
            if started { url.stopAccessingSecurityScopedResource() }
            activeScopes.removeValue(forKey: url)
        }
    }

    private func releaseAllScopes() {
        for (url, started) in activeScopes where started {
            url.stopAccessingSecurityScopedResource()
        }
        activeScopes.removeAll()
    }
}
