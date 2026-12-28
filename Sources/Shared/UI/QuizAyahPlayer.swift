import AVFoundation
import Foundation

/// Plays one quiz ayah on its own `AVPlayer`, completely separate from the
/// main `PlaybackEngine`.
///
/// Deliberately not wired to Now Playing, the lock screen, the mini-player or
/// the widget: the quiz's Listen row is play-only, so there is no pause,
/// scrubber or track title anywhere that could give the surah away. The player
/// stops itself just before the ayah's timing range ends.
@MainActor
final class QuizAyahPlayer: ObservableObject {
    @Published private(set) var isPlaying = false

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var endMs = 0
    private var generation = 0

    /// Stop this many milliseconds before the ayah range ends so the next
    /// ayah's opening does not leak into the quiz clip.
    private static let endMarginMs = 120

    func play(url: URL, startMs: Int, endMs: Int) {
        stop()
        guard endMs > startMs else { return }
        generation &+= 1
        let activeGeneration = generation
        self.endMs = endMs

        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)

        let item = AVPlayerItem(url: url)
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == activeGeneration else { return }
                self.stop()
            }
        }

        player.replaceCurrentItem(with: item)
        let start = CMTime(seconds: Double(startMs) / 1000, preferredTimescale: 600)
        player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == activeGeneration else { return }
                self.player.play()
                self.isPlaying = true
            }
        }

        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: interval, queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self, self.generation == activeGeneration else { return }
                let seconds = time.seconds
                guard seconds.isFinite else { return }
                let positionMs = Int((seconds * 1000).rounded())
                if positionMs >= self.endMs - Self.endMarginMs {
                    self.stop()
                }
            }
        }
    }

    func stop() {
        generation &+= 1
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
        isPlaying = false
    }
}
