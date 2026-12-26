import Foundation
import AVFoundation

/// Ghép hoặc trộn nhiều file ghi âm thành 1 file M4A mới trong thư mục Tháng-Năm hiện tại.
enum AudioMixerService {
    static func combineRecordings(_ items: [RecordingItem], title: String = "Combined") async throws -> RecordingItem {
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw NSError(domain: "AudioMixer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Không thể tạo track âm thanh."])
        }

        var cursor = CMTime.zero
        for item in items {
            let asset = AVURLAsset(url: item.fileURL)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            guard let sourceTrack = audioTracks.first else { continue }
            let duration = try await asset.load(.duration)
            let range = CMTimeRange(start: .zero, duration: duration)
            try track.insertTimeRange(range, of: sourceTrack, at: cursor)
            cursor = CMTimeAdd(cursor, duration)
        }

        let now = Date()
        let outURL = RecordingStorageManager.shared.makeNewRecordingURL(date: now, source: .other, phoneNumber: title)
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw NSError(domain: "AudioMixer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Không thể khởi tạo trình xuất M4A."])
        }
        exporter.outputURL = outURL
        exporter.outputFileType = .m4a
        await exporter.export()

        if let err = exporter.error {
            throw err
        }

        let meta = RecordingMetadata(
            id: UUID(),
            createdAt: now,
            duration: CMTimeGetSeconds(cursor),
            phoneNumber: nil,
            contactName: title,
            source: .other,
            direction: .local,
            note: "Ghép từ \(items.count) bản ghi",
            transcript: nil,
            isFavorite: false
        )
        RecordingStorageManager.shared.saveMetadata(meta, for: outURL)
        let attrs = try? FileManager.default.attributesOfItem(atPath: outURL.path)
        let fileSize = (attrs?[.size] as? Int64) ?? 0

        return RecordingItem(
            id: meta.id,
            fileURL: outURL,
            metadataURL: outURL.deletingPathExtension().appendingPathExtension("json"),
            monthYearFolder: RecordingStorageManager.shared.monthYearFolderName(for: now),
            fileSize: fileSize,
            metadata: meta
        )
    }
}
