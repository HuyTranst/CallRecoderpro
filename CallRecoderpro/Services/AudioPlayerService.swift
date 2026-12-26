import Foundation
import AVFoundation

/// Trình phát lại file ghi âm với điều khiển tua và tốc độ phát.
@MainActor
final class AudioPlayerService: NSObject, ObservableObject {
    static let shared = AudioPlayerService()

    @Published private(set) var currentItem: RecordingItem?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published var playbackRate: Float = 1.0 {
        didSet {
            player?.rate = playbackRate
        }
    }

    private var player: AVAudioPlayer?
    private var timer: Timer?

    private override init() {
        super.init()
    }

    func togglePlay(_ item: RecordingItem) {
        if currentItem?.id == item.id {
            if isPlaying {
                pause()
            } else {
                resume()
            }
            return
        }
        play(item)
    }

    func play(_ item: RecordingItem) {
        stop()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)

            let audioPlayer = try AVAudioPlayer(contentsOf: item.fileURL)
            audioPlayer.enableRate = true
            audioPlayer.rate = playbackRate
            audioPlayer.delegate = self
            audioPlayer.prepareToPlay()
            audioPlayer.play()

            self.player = audioPlayer
            self.currentItem = item
            self.duration = audioPlayer.duration
            self.currentTime = 0
            self.isPlaying = true
            startTimer()
        } catch {
            stop()
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        stopTimer()
    }

    func resume() {
        guard let player = player else { return }
        player.play()
        isPlaying = true
        startTimer()
    }

    func seek(to time: TimeInterval) {
        guard let player = player else { return }
        player.currentTime = max(0, min(time, player.duration))
        currentTime = player.currentTime
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        currentItem = nil
        stopTimer()
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, let p = self.player else { return }
                self.currentTime = p.currentTime
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

extension AudioPlayerService: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.isPlaying = false
            self.currentTime = 0
            self.stopTimer()
        }
    }
}
