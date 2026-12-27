//
//  GaplessAudioPreviewPlayer.swift
//  MediaTag
//
//  Created by Phil on 20/12/2026.
//
//  AVAudioEngine-based audio preview player supporting playlist navigation,
//  seeking, live queue re-sorting, and gapless pre-scheduling of the next track
//  when audio formats match.
//
//  All AVAudioEngine / AVAudioPlayerNode / AVAudioFile operations are serialized
//  on a dedicated `.default` QoS dispatch queue (`AudioWorker`) so the main thread
//  (User-interactive QoS) never blocks waiting on AVFAudio's internal queues.
//

import AVFoundation
import Foundation
import Observation

// MARK: - Gapless Audio Preview Player

@MainActor
@Observable
final class GaplessAudioPreviewPlayer {
    private var worker: AudioWorker?

    // Tracks the single next URL currently queued (or being queued) behind the active track.
    private var scheduledNextURL: URL?
    private var activeScheduledToken: UUID?

    private var activeScopes: [URL: Bool] = [:]
    private var playlist: [URL] = []
    private var currentIndex: Int?
    // Monotonic token incremented on stop/seek/reschedule/track-switch so stale callbacks are ignored.
    private var generation: UInt64 = 0
    private var trackOffsetSeconds: TimeInterval = 0

    private(set) var playingURL: URL?
    private(set) var isPlaying = false
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var lastError: String?

    var onTrackChanged: ((URL?) -> Void)?
    var onQueueFinished: (() -> Void)?

    var volume: Float = 0.4 {
        didSet {
            let clamped = max(0, min(1, volume))
            if volume != clamped {
                volume = clamped
                return
            }
            worker?.setVolume(clamped)
        }
    }

    var playingTitle: String {
        playingURL?.deletingPathExtension().lastPathComponent ?? "Nothing playing"
    }

    var canPlayPrevious: Bool {
        guard let idx = resolvedCurrentIndex() else { return false }
        return idx > 0
    }

    var canPlayNext: Bool {
        guard let idx = resolvedCurrentIndex() else { return false }
        return idx + 1 < playlist.count
    }

    init() {
        let weakPlayer = WeakPlayer(self)
        let audioWorker = AudioWorker(initialVolume: volume) { event in
            weakPlayer.player?.handleWorkerEvent(event)
        }
        worker = audioWorker
        audioWorker.configure()
    }

    func setVolume(_ value: Float) {
        volume = value
    }

    // MARK: - Queue & Transport Controls

    /// Updates the playback queue to match the on-screen track order.
    /// Keeps the currently playing track playing and updates the queued next track
    /// to match the new order (or cancels it if the current track moved to the end).
    func setQueue(_ urls: [URL], startingAt url: URL? = nil) {
        playlist = urls

        if let anchor = url ?? playingURL {
            currentIndex = urls.firstIndex(of: anchor)
        } else {
            currentIndex = nil
        }

        // Nothing active — just remember the updated playlist.
        guard let activeURL = playingURL else {
            scheduledNextURL = nil
            return
        }

        let desiredNextURL = nextQueuedURL
        // If the queued next track still matches the new order, leave playback untouched.
        guard desiredNextURL != scheduledNextURL else { return }

        // If nothing was queued yet behind the current track, queue the new next track with zero interruption.
        guard scheduledNextURL != nil else {
            preloadNextTrackIfNeeded()
            return
        }

        // AVAudioPlayerNode cannot un-schedule a single queued track without stopping the node.
        // Re-anchor the current track using its live render position read on the audio queue.
        rescheduleCurrentTrack(
            at: nil,
            expectedPlayingURL: activeURL,
            resumePlayback: isPlaying
        )
    }

    func play(url: URL, in queue: [URL]? = nil) throws {
        if let queue {
            playlist = queue
        } else if playlist.isEmpty {
            playlist = [url]
        }
        currentIndex = playlist.firstIndex(of: url)
        startPlayback(url: url, startFrame: 0)
    }

    func togglePlayPause() {
        guard playingURL != nil else { return }
        if isPlaying {
            isPlaying = false
            worker?.pause(generation: generation)
        } else {
            isPlaying = true
            worker?.resume(volume: volume, generation: generation)
        }
    }

    func playNext() throws {
        guard let idx = resolvedCurrentIndex(), idx + 1 < playlist.count else {
            stop()
            onQueueFinished?()
            return
        }
        let nextIndex = idx + 1
        currentIndex = nextIndex
        startPlayback(url: playlist[nextIndex], startFrame: 0)
    }

    func playPrevious() throws {
        guard let idx = resolvedCurrentIndex(), idx > 0 else { return }
        let prevIndex = idx - 1
        currentIndex = prevIndex
        startPlayback(url: playlist[prevIndex], startFrame: 0)
    }

    func seek(to time: TimeInterval) throws {
        rescheduleCurrentTrack(
            at: time,
            expectedPlayingURL: nil,
            resumePlayback: true
        )
    }

    // MARK: - Progress Sync

    /// Asynchronously queries `playerNode.playerTime` on the audio queue to detect gapless
    /// track transitions and update elapsed playback time without blocking the main thread.
    func syncProgress() {
        guard isPlaying, playingURL != nil else { return }
        worker?.pollProgress(generation: generation)
    }

    func stop() {
        generation &+= 1
        let currentGen = generation

        scheduledNextURL = nil
        activeScheduledToken = nil
        playingURL = nil
        currentIndex = nil
        trackOffsetSeconds = 0
        currentTime = 0
        duration = 0
        isPlaying = false

        worker?.stop(generation: currentGen)
        onTrackChanged?(nil)
    }

    // MARK: - Playback Scheduling Helpers

    private func startPlayback(url: URL, startFrame: AVAudioFramePosition) {
        generation &+= 1
        let currentGen = generation

        scheduledNextURL = nil
        activeScheduledToken = nil

        currentIndex = playlist.firstIndex(of: url)
        let nextURL = nextQueuedURL

        acquireScope(for: url)
        if let nextURL {
            acquireScope(for: nextURL)
        }

        playingURL = url
        trackOffsetSeconds = 0
        currentTime = 0
        duration = 0
        lastError = nil
        scheduledNextURL = nextURL
        isPlaying = true
        onTrackChanged?(url)

        worker?.startPlayback(
            url: url,
            nextURL: nextURL,
            startFrame: startFrame,
            volume: volume,
            generation: currentGen
        )
    }

    /// Re-schedules the active track starting at `time` (or at its live render position when `time` is `nil`)
    /// and queues the current next track once. Used by both `seek(to:)` and `setQueue(_:startingAt:)`.
    private func rescheduleCurrentTrack(
        at time: TimeInterval?,
        expectedPlayingURL: URL?,
        resumePlayback: Bool
    ) {
        guard playingURL != nil else { return }

        generation &+= 1
        let currentGen = generation

        let nextURL = nextQueuedURL
        if let nextURL {
            acquireScope(for: nextURL)
        }

        scheduledNextURL = nextURL
        activeScheduledToken = nil

        if let time {
            let clampedTime = max(0, min(time, duration))
            trackOffsetSeconds = clampedTime
            currentTime = clampedTime
        }
        isPlaying = resumePlayback

        worker?.rescheduleCurrentTrack(
            at: time,
            expectedPlayingURL: expectedPlayingURL,
            nextURL: nextURL,
            fallbackTime: currentTime,
            resumePlayback: resumePlayback,
            volume: volume,
            generation: currentGen
        )
    }

    private func resolvedCurrentIndex() -> Int? {
        if let playingURL, let idx = playlist.firstIndex(of: playingURL) {
            return idx
        }
        if let currentIndex, playlist.indices.contains(currentIndex) {
            return currentIndex
        }
        return nil
    }

    private var nextQueuedURL: URL? {
        guard let idx = resolvedCurrentIndex(), idx + 1 < playlist.count else { return nil }
        return playlist[idx + 1]
    }

    private func preloadNextTrackIfNeeded() {
        guard playingURL != nil, let nextURL = nextQueuedURL else {
            scheduledNextURL = nil
            return
        }

        // Prevent stacking duplicate copies when called from setQueue / syncProgress / completion.
        guard scheduledNextURL != nextURL else { return }

        acquireScope(for: nextURL)
        scheduledNextURL = nextURL
        worker?.preloadNextTrack(url: nextURL, generation: generation)
    }

    private func activateScheduledTrack(
        token: UUID,
        url: URL,
        duration: TimeInterval,
        startOffsetSeconds: TimeInterval,
        currentTime: TimeInterval
    ) {
        guard token != activeScheduledToken else { return }
        activeScheduledToken = token
        currentIndex = playlist.firstIndex(of: url)
        playingURL = url
        self.duration = duration
        trackOffsetSeconds = startOffsetSeconds
        self.currentTime = min(duration, max(0, currentTime))
        // This track is now active, so nothing is queued after it yet.
        scheduledNextURL = nil
        onTrackChanged?(url)
        preloadNextTrackIfNeeded()
        releaseUnusedScopes(keeping: [url, scheduledNextURL].compactMap { $0 })
    }

    // MARK: - Worker Event Handling

    private func handleWorkerEvent(_ event: AudioWorker.Event) {
        switch event {
        case let .configured(errorMessage):
            if let errorMessage {
                lastError = errorMessage
            }

        case let .started(url, token, duration, startOffsetSeconds, nextURL, didScheduleNext, eventGen):
            guard generation == eventGen else { return }
            self.duration = duration
            trackOffsetSeconds = startOffsetSeconds
            currentTime = startOffsetSeconds
            activeScheduledToken = token
            scheduledNextURL = didScheduleNext ? nextURL : nil
            isPlaying = true
            releaseUnusedScopes(keeping: [url, scheduledNextURL].compactMap { $0 })

        case let .rescheduled(token, currentTime, nextURL, didScheduleNext, resumePlayback, eventGen):
            guard generation == eventGen else { return }
            activeScheduledToken = token
            trackOffsetSeconds = currentTime
            self.currentTime = min(duration, max(0, currentTime))
            scheduledNextURL = didScheduleNext ? nextURL : nil
            isPlaying = resumePlayback
            releaseUnusedScopes(keeping: [playingURL, scheduledNextURL].compactMap { $0 })

        case let .preloaded(url, didSchedule, eventGen):
            guard generation == eventGen else { return }
            if didSchedule {
                scheduledNextURL = url
            } else if scheduledNextURL == url {
                scheduledNextURL = nil
            }
            releaseUnusedScopes(keeping: [playingURL, scheduledNextURL].compactMap { $0 })

        case let .progress(elapsedTime, eventGen):
            guard generation == eventGen, isPlaying else { return }
            currentTime = min(duration, max(0, elapsedTime))

        case let .trackTransition(token, url, duration, startOffsetSeconds, elapsedTime, eventGen):
            guard generation == eventGen else { return }
            activateScheduledTrack(
                token: token,
                url: url,
                duration: duration,
                startOffsetSeconds: startOffsetSeconds,
                currentTime: elapsedTime
            )

        case let .unscheduledTrackFinished(url, eventGen):
            guard generation == eventGen else { return }
            let finishedIndex = playlist.firstIndex(of: url) ?? currentIndex
            if let finishedIndex, finishedIndex + 1 < playlist.count {
                currentIndex = finishedIndex + 1
                startPlayback(url: playlist[finishedIndex + 1], startFrame: 0)
            } else {
                stop()
                onQueueFinished?()
            }

        case let .reachedEnd(resumePlayback, eventGen):
            guard generation == eventGen else { return }
            if resumePlayback {
                try? playNext()
            } else {
                stop()
            }

        case let .stopped(eventGen):
            guard generation == eventGen else { return }
            releaseAllScopes()

        case let .failure(message, eventGen):
            guard generation == eventGen else { return }
            lastError = message
            stop()
        }
    }

    // MARK: - Security-Scoped File Access

    private func acquireScope(for url: URL) {
        if activeScopes[url] == nil {
            activeScopes[url] = url.startAccessingSecurityScopedResource()
        }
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

    // Lightweight @unchecked Sendable wrapper for passing a weak player reference into AudioWorker's callbacks.
    nonisolated private final class WeakPlayer: @unchecked Sendable {
        weak var player: GaplessAudioPreviewPlayer?
        init(_ player: GaplessAudioPreviewPlayer) { self.player = player }
    }
}

// MARK: - Audio Engine Worker

/// Owns the `AVAudioEngine`, `AVAudioPlayerNode`, and scheduled `AVAudioFile` timeline on a
/// dedicated serial `.default` QoS queue so blocking AVFAudio operations (notably `playerNode.stop()`)
/// never run on the `.userInteractive` main thread and trigger priority inversions.
nonisolated private final class AudioWorker: @unchecked Sendable {
    enum Event: Sendable {
        case configured(errorMessage: String?)
        case started(
            url: URL,
            token: UUID?,
            duration: TimeInterval,
            startOffsetSeconds: TimeInterval,
            nextURL: URL?,
            didScheduleNext: Bool,
            generation: UInt64
        )
        case rescheduled(
            token: UUID,
            currentTime: TimeInterval,
            nextURL: URL?,
            didScheduleNext: Bool,
            resumePlayback: Bool,
            generation: UInt64
        )
        case preloaded(url: URL, didSchedule: Bool, generation: UInt64)
        case progress(elapsedTime: TimeInterval, generation: UInt64)
        case trackTransition(
            token: UUID,
            url: URL,
            duration: TimeInterval,
            startOffsetSeconds: TimeInterval,
            elapsedTime: TimeInterval,
            generation: UInt64
        )
        case unscheduledTrackFinished(url: URL, generation: UInt64)
        case reachedEnd(resumePlayback: Bool, generation: UInt64)
        case stopped(generation: UInt64)
        case failure(message: String, generation: UInt64)
    }

    // Maps contiguous frame ranges on the playerNode timeline back to track metadata during progress polling.
    private struct ScheduledTrack {
        let token: UUID
        let url: URL
        let file: AVAudioFile
        let startFrameInStream: AVAudioFramePosition
        let frameCount: AVAudioFrameCount
        let sampleRate: Double
        let startOffsetSeconds: TimeInterval
    }

    private let queue = DispatchQueue(label: "com.mediatag.gapless-audio-engine", qos: .default)
    private let onEvent: @MainActor @Sendable (Event) -> Void

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()

    private var volume: Float
    private var isEngineConfigured = false
    private var currentGeneration: UInt64 = 0

    private var currentFile: AVAudioFile?
    private var scheduledNextURL: URL?
    private var activeScheduledToken: UUID?
    private var scheduledTracks: [ScheduledTrack] = []
    private var nextScheduleStartFrame: AVAudioFramePosition = 0
    private var baseStreamFrame: AVAudioFramePosition = 0

    init(initialVolume: Float, onEvent: @escaping @MainActor @Sendable (Event) -> Void) {
        self.volume = initialVolume
        self.onEvent = onEvent
    }

    deinit {
        let engine = self.engine
        let playerNode = self.playerNode
        queue.async(qos: .default, flags: .detached) {
            playerNode.stop()
            engine.stop()
        }
    }

    // MARK: - Dispatch Helpers

    /// Runs `block` on the serial `.default` QoS queue detached from the caller's QoS context
    /// so UI-thread submissions don't elevate or invert against AVFAudio's internal queues.
    private func enqueue(_ block: @escaping @Sendable () -> Void) {
        queue.async(qos: .default, flags: .detached, execute: block)
    }

    private func emit(_ event: Event) {
        let handler = onEvent
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                handler(event)
            }
        }
    }

    // MARK: - Public Worker Commands

    func configure() {
        enqueue { [weak self] in
            guard let self else { return }
            do {
                try self.configureEngineIfNeeded()
                self.emit(.configured(errorMessage: nil))
            } catch {
                self.emit(.configured(errorMessage: error.localizedDescription))
            }
        }
    }

    func setVolume(_ value: Float) {
        enqueue { [weak self] in
            guard let self else { return }
            self.volume = value
            self.engine.mainMixerNode.outputVolume = value
        }
    }

    func pause(generation: UInt64) {
        enqueue { [weak self] in
            guard let self, self.currentGeneration == generation else { return }
            self.playerNode.pause()
        }
    }

    func resume(volume: Float, generation: UInt64) {
        enqueue { [weak self] in
            guard let self, self.currentGeneration == generation, self.currentFile != nil else { return }
            self.volume = volume
            do {
                try self.ensureEngineRunning()
                try self.playerNode.playAudio()
            } catch {
                self.emit(.failure(message: error.localizedDescription, generation: generation))
            }
        }
    }

    func stop(generation: UInt64) {
        enqueue { [weak self] in
            guard let self else { return }
            self.currentGeneration = generation
            self.playerNode.stop()
            self.resetScheduledTimeline(startingAtFrame: 0)
            self.currentFile = nil
            self.scheduledNextURL = nil
            self.activeScheduledToken = nil
            self.emit(.stopped(generation: generation))
        }
    }

    func startPlayback(
        url: URL,
        nextURL: URL?,
        startFrame: AVAudioFramePosition,
        volume: Float,
        generation: UInt64
    ) {
        enqueue { [weak self] in
            guard let self else { return }
            self.currentGeneration = generation
            self.volume = volume

            self.playerNode.stop()
            self.resetScheduledTimeline(startingAtFrame: 0)
            self.scheduledNextURL = nil
            self.activeScheduledToken = nil
            self.currentFile = nil

            do {
                try self.configureEngineIfNeeded()

                let file = try AVAudioFile(forReading: url)
                let sampleRate = file.processingFormat.sampleRate
                let totalDuration = sampleRate > 0 ? Double(file.length) / sampleRate : 0

                // Reconnect mixer to match the active file's channel/sample format cleanly.
                self.engine.disconnectNodeOutput(self.playerNode)
                try self.engine.connectNode(
                    self.playerNode,
                    to: self.engine.mainMixerNode,
                    format: file.processingFormat
                )
                self.engine.mainMixerNode.outputVolume = volume

                self.currentFile = file
                let startOffsetSeconds = sampleRate > 0 ? Double(startFrame) / sampleRate : 0
                let remaining = max(0, file.length - startFrame)
                var activeToken: UUID?

                if remaining > 0 {
                    let frameCount = AVAudioFrameCount(min(remaining, AVAudioFramePosition(UInt32.max)))
                    let token = self.recordScheduledTrack(
                        url: url,
                        file: file,
                        frameCountOverride: frameCount,
                        startOffsetSeconds: startOffsetSeconds
                    )
                    activeToken = token
                    self.activeScheduledToken = token
                    try self.scheduleFileSegment(
                        file,
                        from: startFrame,
                        frameCount: frameCount,
                        token: token,
                        generation: generation
                    )
                }

                let didScheduleNext = self.preloadNextTrackIfPossible(nextURL, generation: generation)

                try self.ensureEngineRunning()
                try self.playerNode.playAudio()

                self.emit(.started(
                    url: url,
                    token: activeToken,
                    duration: totalDuration,
                    startOffsetSeconds: startOffsetSeconds,
                    nextURL: nextURL,
                    didScheduleNext: didScheduleNext,
                    generation: generation
                ))
            } catch {
                self.playerNode.stop()
                self.resetScheduledTimeline(startingAtFrame: 0)
                self.currentFile = nil
                self.scheduledNextURL = nil
                self.activeScheduledToken = nil
                self.emit(.failure(message: error.localizedDescription, generation: generation))
            }
        }
    }

    func rescheduleCurrentTrack(
        at requestedTime: TimeInterval?,
        expectedPlayingURL: URL?,
        nextURL: URL?,
        fallbackTime: TimeInterval,
        resumePlayback: Bool,
        volume: Float,
        generation: UInt64
    ) {
        enqueue { [weak self] in
            guard let self else { return }
            self.currentGeneration = generation
            self.volume = volume

            // When re-sorting the queue (`requestedTime == nil`), inspect the live render timeline
            // right before stopping so we don't interrupt a gapless transition that just occurred.
            var resolvedTime = requestedTime ?? fallbackTime
            if requestedTime == nil, let live = self.currentScheduledProgress() {
                if let expectedPlayingURL, live.track.url != expectedPlayingURL {
                    if live.track.token != self.activeScheduledToken {
                        self.promoteScheduledTrackOnQueue(live.track)
                    }
                    let duration = live.track.sampleRate > 0
                        ? Double(live.track.file.length) / live.track.sampleRate
                        : 0
                    self.emit(.trackTransition(
                        token: live.track.token,
                        url: live.track.url,
                        duration: duration,
                        startOffsetSeconds: live.track.startOffsetSeconds,
                        elapsedTime: live.elapsedTime,
                        generation: generation
                    ))
                    return
                }
                resolvedTime = live.elapsedTime
            }

            guard let file = self.currentFile else { return }
            let sampleRate = file.processingFormat.sampleRate
            guard sampleRate > 0 else { return }

            let totalDuration = Double(file.length) / sampleRate
            let clampedTime = max(0, min(resolvedTime, totalDuration))
            let startFrame = AVAudioFramePosition(clampedTime * sampleRate)
            let remaining = file.length - startFrame

            guard remaining > 0 else {
                self.emit(.reachedEnd(resumePlayback: resumePlayback, generation: generation))
                return
            }

            let frameCount = AVAudioFrameCount(min(remaining, AVAudioFramePosition(UInt32.max)))

            self.playerNode.stop()
            self.resetScheduledTimeline(startingAtFrame: 0)
            self.scheduledNextURL = nil
            self.activeScheduledToken = nil

            let token = self.recordScheduledTrack(
                url: file.url,
                file: file,
                frameCountOverride: frameCount,
                startOffsetSeconds: clampedTime
            )
            self.activeScheduledToken = token

            do {
                try self.scheduleFileSegment(
                    file,
                    from: startFrame,
                    frameCount: frameCount,
                    token: token,
                    generation: generation
                )

                // Schedule the next track once *after* the current segment so node order matches `scheduledTracks`.
                let didScheduleNext = self.preloadNextTrackIfPossible(nextURL, generation: generation)

                if resumePlayback {
                    try self.ensureEngineRunning()
                    try self.playerNode.playAudio()
                }

                self.emit(.rescheduled(
                    token: token,
                    currentTime: clampedTime,
                    nextURL: nextURL,
                    didScheduleNext: didScheduleNext,
                    resumePlayback: resumePlayback,
                    generation: generation
                ))
            } catch {
                self.playerNode.stop()
                self.resetScheduledTimeline(startingAtFrame: 0)
                self.currentFile = nil
                self.scheduledNextURL = nil
                self.activeScheduledToken = nil
                self.emit(.failure(message: error.localizedDescription, generation: generation))
            }
        }
    }

    func preloadNextTrack(url: URL, generation: UInt64) {
        enqueue { [weak self] in
            guard let self, self.currentGeneration == generation else { return }
            let didSchedule = self.preloadNextTrackIfPossible(url, generation: generation)
            self.emit(.preloaded(url: url, didSchedule: didSchedule, generation: generation))
        }
    }

    func pollProgress(generation: UInt64) {
        enqueue { [weak self] in
            guard let self, self.currentGeneration == generation else { return }
            guard let live = self.currentScheduledProgress() else { return }

            if live.track.token != self.activeScheduledToken {
                self.promoteScheduledTrackOnQueue(live.track)
                let duration = live.track.sampleRate > 0
                    ? Double(live.track.file.length) / live.track.sampleRate
                    : 0
                self.emit(.trackTransition(
                    token: live.track.token,
                    url: live.track.url,
                    duration: duration,
                    startOffsetSeconds: live.track.startOffsetSeconds,
                    elapsedTime: live.elapsedTime,
                    generation: generation
                ))
            } else {
                self.emit(.progress(elapsedTime: live.elapsedTime, generation: generation))
            }
        }
    }

    // MARK: - Queue-Isolated Engine Helpers

    private func configureEngineIfNeeded() throws {
        guard !isEngineConfigured else { return }
        engine.attach(playerNode)
        try engine.connectNode(playerNode, to: engine.mainMixerNode, format: nil)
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

    private func currentScheduledProgress() -> (track: ScheduledTrack, elapsedTime: TimeInterval)? {
        guard engine.isRunning,
              let nodeTime = playerNode.lastRenderTime,
              let playerTime = playerNode.playerTime(forNodeTime: nodeTime),
              playerTime.sampleRate > 0 else { return nil }

        let streamFrame = baseStreamFrame + playerTime.sampleTime

        guard let active = scheduledTracks.first(where: {
            streamFrame >= $0.startFrameInStream &&
            streamFrame < $0.startFrameInStream + AVAudioFramePosition($0.frameCount)
        }) else { return nil }

        let localFrames = max(0, streamFrame - active.startFrameInStream)
        let elapsedTime = active.startOffsetSeconds + Double(localFrames) / active.sampleRate
        return (active, elapsedTime)
    }

    private func promoteScheduledTrackOnQueue(_ entry: ScheduledTrack) {
        activeScheduledToken = entry.token
        currentFile = entry.file
        scheduledNextURL = nil
    }

    @discardableResult
    private func preloadNextTrackIfPossible(_ nextURL: URL?, generation: UInt64) -> Bool {
        guard let activeFile = currentFile, let nextURL else {
            scheduledNextURL = nil
            return false
        }

        // Prevent stacking duplicate copies when called from setQueue / syncProgress / completion.
        guard scheduledNextURL != nextURL else { return true }

        do {
            let file = try AVAudioFile(forReading: nextURL)
            return schedulePreloadedFile(file, activeFile: activeFile, url: nextURL, generation: generation)
        } catch {
            scheduledNextURL = nil
            return false
        }
    }

    private func schedulePreloadedFile(
        _ file: AVAudioFile,
        activeFile: AVAudioFile,
        url: URL,
        generation: UInt64
    ) -> Bool {
        // AVAudioPlayerNode cannot mix formats gaplessly; clear scheduledNextURL so
        // completion falls back to startPlayback and reconnects the mixer cleanly.
        guard file.processingFormat == activeFile.processingFormat else {
            scheduledNextURL = nil
            return false
        }

        let frames = AVAudioFrameCount(min(file.length, AVAudioFramePosition(UInt32.max)))
        guard frames > 0 else {
            scheduledNextURL = nil
            return false
        }

        let token = recordScheduledTrack(url: url, file: file)
        scheduledNextURL = url

        // `.dataPlayedBack` fires when this track *finishes* playing, not when it starts.
        playerNode.scheduleFile(file, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard let self else { return }
            self.enqueue { [weak self] in
                self?.handleTrackFinishedOnQueue(token: token, url: url, generation: generation)
            }
        }
        return true
    }

    private func scheduleFileSegment(
        _ file: AVAudioFile,
        from startFrame: AVAudioFramePosition,
        frameCount: AVAudioFrameCount,
        token: UUID,
        generation: UInt64
    ) throws {
        // Reopen a dedicated AVAudioFile so segment reads always start cleanly at `startFrame`.
        let segment = try AVAudioFile(forReading: file.url)

        playerNode.scheduleSegment(
            segment,
            startingFrame: startFrame,
            frameCount: frameCount,
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            guard let self else { return }
            self.enqueue { [weak self] in
                self?.handleTrackFinishedOnQueue(token: token, url: file.url, generation: generation)
            }
        }
    }

    private func handleTrackFinishedOnQueue(token: UUID, url: URL, generation targetGen: UInt64) {
        guard currentGeneration == targetGen else { return }

        // If another track was gaplessly pre-scheduled after this one, promote it (if pollProgress didn't already).
        if let idx = scheduledTracks.firstIndex(where: { $0.token == token }),
           idx + 1 < scheduledTracks.count {
            let next = scheduledTracks[idx + 1]
            if next.token != activeScheduledToken {
                promoteScheduledTrackOnQueue(next)
                let duration = next.sampleRate > 0 ? Double(next.file.length) / next.sampleRate : 0
                emit(.trackTransition(
                    token: next.token,
                    url: next.url,
                    duration: duration,
                    startOffsetSeconds: next.startOffsetSeconds,
                    elapsedTime: next.startOffsetSeconds,
                    generation: targetGen
                ))
            }
            return
        }

        // Otherwise nothing was pre-scheduled (end of queue or format mismatch).
        emit(.unscheduledTrackFinished(url: url, generation: targetGen))
    }

    private func resetScheduledTimeline(startingAtFrame frame: AVAudioFramePosition = 0) {
        scheduledTracks.removeAll()
        nextScheduleStartFrame = frame
        baseStreamFrame = frame
    }

    @discardableResult
    private func recordScheduledTrack(
        url: URL,
        file: AVAudioFile,
        frameCountOverride: AVAudioFrameCount? = nil,
        startOffsetSeconds: TimeInterval = 0
    ) -> UUID {
        let token = UUID()
        let frames = frameCountOverride ?? AVAudioFrameCount(min(file.length, AVAudioFramePosition(UInt32.max)))
        let sr = file.processingFormat.sampleRate
        scheduledTracks.append(ScheduledTrack(
            token: token,
            url: url,
            file: file,
            startFrameInStream: nextScheduleStartFrame,
            frameCount: frames,
            sampleRate: sr,
            startOffsetSeconds: startOffsetSeconds
        ))
        nextScheduleStartFrame += AVAudioFramePosition(frames)
        return token
    }
}
