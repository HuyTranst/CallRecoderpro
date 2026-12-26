import Foundation
import AVFoundation
import Combine

/// Dịch vụ ghi âm lưu trực tiếp vào thư mục Tháng-Năm (MM-yyyy).
/// Ưu tiên dùng AudioTapRecorder (ATAudioTap) khi ghi âm cuộc gọi trên TrollStore, tự động fallback sang AVAudioRecorder nếu cần.
@MainActor
final class AudioRecorderService: NSObject, ObservableObject {
    static let shared = AudioRecorderService()

    @Published private(set) var isRecording = false
    @Published private(set) var elapsedTime: TimeInterval = 0
    @Published private(set) var normalizedPower: Float = 0
    @Published var lastError: String?

    private var recorder: AVAudioRecorder?
    private let tapRecorder = AudioTapRecorder()
    private var usingTapRecorder = false
    private var timer: Timer?
    private var currentURL: URL?
    private var currentMeta: RecordingMetadata?
    private var recordingStartDate: Date?

    var onRecordingSaved: ((RecordingItem) -> Void)?

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )
    }

    @objc private func handleAudioInterruption(_ notification: Notification) {
        guard !usingTapRecorder else { return }
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }
        if type == .began && isRecording {
            stopRecording()
        }
    }

    func startRecording(
        source: CallSource = .microphone,
        direction: CallDirection = .local,
        phoneNumber: String? = nil,
        contactName: String? = nil
    ) {
        guard !isRecording else { return }
        lastError = nil

        let now = Date()
        let resolvedName = contactName ?? ContactClassifier.shared.contactName(for: phoneNumber)
        let url = RecordingStorageManager.shared.makeNewRecordingURL(date: now, source: source, phoneNumber: phoneNumber)

        let meta = RecordingMetadata(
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

        // Khi ghi âm cuộc gọi (.phone, .zalo, .facetime, .messenger), ưu tiên dùng ATAudioTap (TrollStore)
        if source != .microphone {
            do {
                try tapRecorder.startRecording(to: url)
                self.usingTapRecorder = true
                self.currentURL = url
                self.recordingStartDate = now
                self.currentMeta = meta
                self.isRecording = true
                self.elapsedTime = 0
                startMeterTimer()
                return
            } catch {
                self.lastError = "AudioTap: \(error.localizedDescription) — chuyển sang Mic."
                try? FileManager.default.removeItem(at: url)
            }
        }

        // Fallback / Ghi âm micro trực tiếp bằng AVAudioRecorder
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .default,
                options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers]
            )
            try session.setActive(true)
        } catch {
            lastError = "Không thể cấu hình AudioSession: \(error.localizedDescription)"
            return
        }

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
            rec.prepareToRecord()
            guard rec.record() else {
                lastError = "AVAudioRecorder.record() trả về false (iOS đang khóa mic cho tiến trình khác)."
                return
            }
            self.usingTapRecorder = false
            self.recorder = rec
            self.currentURL = url
            self.recordingStartDate = now
            self.currentMeta = meta
            self.isRecording = true
            self.elapsedTime = 0
            startMeterTimer()
        } catch {
            lastError = "Lỗi khởi tạo ghi âm: \(error.localizedDescription)"
        }
    }

    func stopRecording() {
        guard isRecording || recorder != nil || tapRecorder.isRecording else { return }
        var recorderTime: TimeInterval = 0
        if usingTapRecorder {
            recorderTime = tapRecorder.currentTime
            tapRecorder.stopRecording()
        } else {
            recorderTime = recorder?.currentTime ?? 0
            recorder?.stop()
        }

        stopMeterTimer()
        isRecording = false
        normalizedPower = 0
        usingTapRecorder = false

        let elapsed = recordingStartDate.map { Date().timeIntervalSince($0) } ?? 0
        let finalDuration = max(recorderTime, elapsed)
        finalizeCurrentRecording(duration: finalDuration)
    }

    private func finalizeCurrentRecording(duration: TimeInterval) {
        if let url = currentURL, var meta = currentMeta {
            let exists = FileManager.default.fileExists(atPath: url.path)
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let fileSize = (attrs?[.size] as? Int64) ?? 0

            if exists && fileSize > 0 {
                meta.duration = duration
                RecordingStorageManager.shared.saveMetadata(meta, for: url)
                let item = RecordingItem(
                    id: meta.id,
                    fileURL: url,
                    metadataURL: url.deletingPathExtension().appendingPathExtension("json"),
                    monthYearFolder: RecordingStorageManager.shared.monthYearFolderName(for: meta.createdAt),
                    fileSize: fileSize,
                    metadata: meta
                )
                onRecordingSaved?(item)
            } else {
                try? FileManager.default.removeItem(at: url)
                if lastError == nil {
                    lastError = "File ghi âm rỗng (0 byte). Hãy chắc chắn cài trực tiếp qua TrollStore (không ký lại bằng ESign)."
                }
            }
        }

        recorder = nil
        currentURL = nil
        currentMeta = nil
        recordingStartDate = nil
    }

    private func startMeterTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isRecording else { return }
                if self.usingTapRecorder {
                    self.elapsedTime = self.tapRecorder.currentTime
                    self.normalizedPower = 0.5
                } else if let rec = self.recorder, rec.isRecording {
                    rec.updateMeters()
                    self.elapsedTime = rec.currentTime
                    let db = rec.averagePower(forChannel: 0)
                    let linear = max(0, min(1, (db + 50) / 50))
                    self.normalizedPower = linear
                }
            }
        }
    }

    private func stopMeterTimer() {
        timer?.invalidate()
        timer = nil
    }
}

extension AudioRecorderService: AVAudioRecorderDelegate {
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in
            guard self.isRecording, !self.usingTapRecorder else { return }
            self.stopMeterTimer()
            self.isRecording = false
            self.normalizedPower = 0
            let elapsed = self.recordingStartDate.map { Date().timeIntervalSince($0) } ?? 0
            self.finalizeCurrentRecording(duration: max(recorder.currentTime, elapsed))
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor in
            self.lastError = error?.localizedDescription ?? "Lỗi mã hóa âm thanh."
            self.stopRecording()
        }
    }
}
