import Foundation
import AVFoundation
import Combine

/// Dịch vụ ghi âm lưu trực tiếp vào thư mục Tháng-Năm (MM-yyyy).
@MainActor
final class AudioRecorderService: NSObject, ObservableObject {
    static let shared = AudioRecorderService()

    @Published private(set) var isRecording = false
    @Published private(set) var elapsedTime: TimeInterval = 0
    @Published private(set) var normalizedPower: Float = 0
    @Published var lastError: String?

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var currentURL: URL?
    private var currentMeta: RecordingMetadata?

    var onRecordingSaved: ((RecordingItem) -> Void)?

    private override init() {
        super.init()
    }

    func startRecording(
        source: CallSource = .microphone,
        direction: CallDirection = .local,
        phoneNumber: String? = nil,
        contactName: String? = nil
    ) {
        guard !isRecording else { return }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers])
            try session.setActive(true)
        } catch {
            lastError = "Không thể cấu hình AudioSession: \(error.localizedDescription)"
            return
        }

        let now = Date()
        let resolvedName = contactName ?? ContactClassifier.shared.contactName(for: phoneNumber)
        let url = RecordingStorageManager.shared.makeNewRecordingURL(date: now, source: source, phoneNumber: phoneNumber)

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]

        do {
            let rec = try AVAudioRecorder(url: url, settings: settings)
            rec.isMeteringEnabled = true
            rec.delegate = self
            guard rec.record() else {
                lastError = "Không thể bắt đầu ghi âm."
                return
            }
            self.recorder = rec
            self.currentURL = url
            self.currentMeta = RecordingMetadata(
                id: UUID(),
                createdAt: now,
                duration: 0,
                phoneNumber: phoneNumber,
                contactName: resolvedName,
                source: source,
                direction: direction,
                note: nil,
                transcript: nil,
                isFavorite: false
            )
            self.isRecording = true
            self.elapsedTime = 0
            startMeterTimer()
        } catch {
            lastError = "Lỗi khởi tạo ghi âm: \(error.localizedDescription)"
        }
    }

    func stopRecording() {
        guard isRecording, let rec = recorder else { return }
        let finalDuration = rec.currentTime
        rec.stop()
        stopMeterTimer()
        isRecording = false
        normalizedPower = 0

        if let url = currentURL, var meta = currentMeta {
            meta.duration = finalDuration
            RecordingStorageManager.shared.saveMetadata(meta, for: url)
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let fileSize = (attrs?[.size] as? Int64) ?? 0
            let item = RecordingItem(
                id: meta.id,
                fileURL: url,
                metadataURL: url.deletingPathExtension().appendingPathExtension("json"),
                monthYearFolder: RecordingStorageManager.shared.monthYearFolderName(for: meta.createdAt),
                fileSize: fileSize,
                metadata: meta
            )
            onRecordingSaved?(item)
        }

        recorder = nil
        currentURL = nil
        currentMeta = nil
    }

    private func startMeterTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, let rec = self.recorder, rec.isRecording else { return }
                rec.updateMeters()
                self.elapsedTime = rec.currentTime
                let db = rec.averagePower(forChannel: 0)
                let linear = max(0, min(1, (db + 50) / 50))
                self.normalizedPower = linear
            }
        }
    }

    private func stopMeterTimer() {
        timer?.invalidate()
        timer = nil
    }
}

extension AudioRecorderService: AVAudioRecorderDelegate {
    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor in
            self.lastError = error?.localizedDescription ?? "Lỗi mã hóa âm thanh."
            self.stopRecording()
        }
    }
}
