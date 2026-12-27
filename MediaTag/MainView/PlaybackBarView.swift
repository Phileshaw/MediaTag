//
//  PlaybackBarView.swift
//  MediaTag
//
//  Created by Phil on 18/12/2026.
//
//  Persistent bottom transport bar displaying the active track, scrubbable
//  playback progress, transport buttons, and volume control.
//

import SwiftUI

// MARK: - Playback Bar View

struct PlaybackBarView: View {
    @Bindable var player: GaplessAudioPreviewPlayer
    var onPrevious: () -> Void
    var onTogglePlayPause: () -> Void
    var onStop: () -> Void
    var onNext: () -> Void
    var canPlayPrevious: Bool? = nil
    var canPlayNext: Bool? = nil

    @State private var isScrubbing = false
    @State private var scrubPosition: Double = 0
    
    /// Optional closures and availability flags let callers override default player behavior.
    init(
        player: GaplessAudioPreviewPlayer,
        onPrevious: (() -> Void)? = nil,
        onTogglePlayPause: (() -> Void)? = nil,
        onStop: (() -> Void)? = nil,
        onNext: (() -> Void)? = nil,
        canPlayPrevious: Bool? = nil,
        canPlayNext: Bool? = nil
    ) {
        self.player = player
        self.onPrevious = onPrevious ?? {
            do{
                try player.playPrevious()
            } catch {}
        }
        self.onTogglePlayPause = onTogglePlayPause ?? {
            player.togglePlayPause()
        }
        self.onStop = onStop ?? { player.stop() }
        self.onNext = onNext ?? {
            do{
                try player.playNext()
            } catch {}
        }
        self.canPlayPrevious = canPlayPrevious
        self.canPlayNext = canPlayNext
    }
    
    var body: some View {
        HStack(spacing: 12) {
            transportButtons

            VStack(alignment: .leading, spacing: 2) {
                Text(player.playingTitle)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)

                HStack(spacing: 8) {
                    Text(formatTime(player.currentTime))
                    Slider(
                        // While dragging, show local scrubPosition instead of player.currentTime so the
                        // polling timer doesn't fight the thumb; commit seek only on release.
                        value: Binding(
                            get: { isScrubbing ? scrubPosition : player.currentTime },
                            set: { scrubPosition = $0 }
                        ),
                        // Clamp upper bound above zero to avoid an invalid 0...0 Slider range when idle.
                        in: 0...max(player.duration, 0.01),
                        onEditingChanged: { editing in
                            isScrubbing = editing
                            if !editing {
                                try? player.seek(to: scrubPosition)
                            }
                        }
                    )
                    Text(formatTime(player.duration))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            volumeControl
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
        // Poll playback time every 200 ms only while playing; task cancels automatically on pause/stop.
        .task(id: player.isPlaying) {
            guard player.isPlaying else { return }
            while !Task.isCancelled {
                player.syncProgress()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    // MARK: - Subviews & Helpers

    private var transportButtons: some View {
        HStack(spacing: 6) {
            Button(action: onPrevious) {
                Image(systemName: "backward.end.fill")
            }
            .disabled(!(canPlayPrevious ?? player.canPlayPrevious))

            Button(action: onTogglePlayPause) {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
            }

            Button(action: onStop) {
                Image(systemName: "stop.fill")
            }

            Button(action: onNext) {
                Image(systemName: "forward.end.fill")
            }
            .disabled(!(canPlayNext ?? player.canPlayNext))
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
    }

    private var volumeControl: some View {
        HStack(spacing: 6) {
            Image(systemName: volumeIcon)
                .foregroundStyle(.secondary)
                .frame(width: 14)
            Slider(value: volumeBinding, in: 0...1)
                .frame(width: 90)
        }
    }
    
    private var volumeBinding: Binding<Float> {
        Binding(get: { player.volume }, set: { player.setVolume($0) })
    }

    private var seekBinding: Binding<Double> {
        Binding(get: { player.currentTime }, set: {
            do{
                try player.seek(to: $0)
            } catch {}
        })
    }



    private var volumeIcon: String {
        if player.volume == 0 { return "speaker.slash.fill" }
        if player.volume < 0.35 { return "speaker.wave.1.fill" }
        if player.volume < 0.7 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
