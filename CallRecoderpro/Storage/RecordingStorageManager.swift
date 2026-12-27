import Foundation
import AVFoundation

/// Quản lý lưu trữ bản ghi theo cấu trúc thư mục Tháng-Năm (MM-yyyy).
/// - Khi khởi động: chỉ đọc từ thư mục mới nhất trở về trước và dừng ngay khi đủ 50 file mới nhất.
/// - Khi tìm kiếm hoặc lọc (tên, Zalo, SĐT): mới thực hiện quét toàn bộ các thư mục Tháng-Năm.
final class RecordingStorageManager {
    static let shared = RecordingStorageManager()

    static let initialLoadLimit = 50
    private let audioExtensions: Set<String> = ["m4a", "wav", "mp3", "caf", "aac"]

    private let fileManager = FileManager.default
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// Thư mục gốc lưu trữ bản ghi
    var rootDirectory: URL {
        // Khi chạy qua TrollStore (unsandboxed), có thể dùng /var/mobile/Media/CallRecoderpro
        let trollStorePath = URL(fileURLWithPath: "/var/mobile/Media/CallRecoderpro/Recordings", isDirectory: true)
        if ensureDirectoryExists(trollStorePath) {
            return trollStorePath
        }
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let localPath = docs.appendingPathComponent("Recordings", isDirectory: true)
        _ = ensureDirectoryExists(localPath)
        return localPath
    }

    /// Thư mục thùng rác
    var trashDirectory: URL {
        let dir = rootDirectory.deletingLastPathComponent().appendingPathComponent("Trash", isDirectory: true)
        _ = ensureDirectoryExists(dir)
        return dir
    }

    private init() {}

    // MARK: - Đồng bộ file từ thư mục TrollRecorder (/var/mobile/Media/TrollRecorder) vào thư mục MM-yyyy

    func syncFromTrollRecorderDirectory() {
        let legacyRoots = [
            URL(fileURLWithPath: "/var/mobile/Media/TrollRecorder", isDirectory: true),
            URL(fileURLWithPath: "/var/mobile/Media/TrollRecorder/Recordings", isDirectory: true)
        ]

        for sourceDir in legacyRoots {
            guard fileManager.fileExists(atPath: sourceDir.path),
                  let entries = try? fileManager.contentsOfDirectory(
                    at: sourceDir,
                    includingPropertiesForKeys: [.creationDateKey, .isDirectoryKey],
                    options: [.skipsHiddenFiles]
                  ) else { continue }

            for entry in entries {
                let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    // Hỗ trợ thư mục con của TrollRecorder (mỗi cuộc gọi có thể nằm trong 1 thư mục hoặc trực tiếp)
                    if let subEntries = try? fileManager.contentsOfDirectory(
                        at: entry,
                        includingPropertiesForKeys: [.creationDateKey],
                        options: [.skipsHiddenFiles]
                    ) {
                        for sub in subEntries where audioExtensions.contains(sub.pathExtension.lowercased()) {
                            importLegacyAudioFile(sub, containerFolder: entry)
                        }
                    }
                } else if audioExtensions.contains(entry.pathExtension.lowercased()) {
                    importLegacyAudioFile(entry, containerFolder: nil)
                }
            }
        }
    }

    private func importLegacyAudioFile(_ audioURL: URL, containerFolder: URL?) {
        let createdAt = (try? audioURL.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
        let targetFolder = folderURL(for: createdAt)
        let destAudio = targetFolder.appendingPathComponent(audioURL.lastPathComponent)

        if fileManager.fileExists(atPath: destAudio.path) {
            return
        }

        do {
            try fileManager.moveItem(at: audioURL, to: destAudio)
            // Nếu có metadata JSON hoặc plist cùng thư mục, cố gắng đọc phoneNumber/source
            let rawName = audioURL.deletingPathExtension().lastPathComponent
            let lower = rawName.lowercased()
            let source: CallSource = lower.contains("zalo") ? .zalo
                : lower.contains("facetime") ? .facetime
                : lower.contains("messenger") ? .messenger
                : .phone

            let asset = AVURLAsset(url: destAudio)
            let duration = CMTimeGetSeconds(asset.duration)
            let safeDuration = duration.isFinite && duration > 0 ? duration : 0

            let meta = RecordingMetadata(
                id: UUID(),
                createdAt: createdAt,
                duration: safeDuration,
                phoneNumber: extractPhoneNumber(from: rawName),
                contactName: nil,
                source: source,
                direction: .incoming,
                note: nil,
                transcript: nil,
                isFavorite: false
            )
            saveMetadata(meta, for: destAudio)

            if let container = containerFolder,
               let remaining = try? fileManager.contentsOfDirectory(atPath: container.path),
               remaining.isEmpty {
                try? fileManager.removeItem(at: container)
            }
        } catch {
            // Bỏ qua nếu file đang được call-recorder ghi dở
        }
    }

    private func extractPhoneNumber(from text: String) -> String? {
        let pattern = #"(\+?\d{3,15})"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[range])
    }

    // MARK: - Thư mục theo Tháng-Năm (MM-yyyy)

    /// Trả về tên thư mục dạng `MM-yyyy`, ví dụ `12-2026`
    func monthYearFolderName(for date: Date) -> String {
        let cal = Calendar.current
        let comps = cal.dateComponents([.month, .year], from: date)
        let month = comps.month ?? 1
        let year = comps.year ?? 2026
        return String(format: "%02d-%04d", month, year)
    }

    /// Tạo và trả về URL thư mục của tháng-năm chứa ngày `date`
    func folderURL(for date: Date) -> URL {
        let folderName = monthYearFolderName(for: date)
        let url = rootDirectory.appendingPathComponent(folderName, isDirectory: true)
        _ = ensureDirectoryExists(url)
        return url
    }

    /// Liệt kê toàn bộ thư mục Tháng-Năm, sắp xếp từ mới nhất đến cũ nhất
    func listMonthYearFoldersDescending() -> [URL] {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: rootDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let folders = urls.filter { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }

        return folders.sorted { lhs, rhs in
            parseMonthYear(lhs.lastPathComponent) > parseMonthYear(rhs.lastPathComponent)
        }
    }

    /// Chuyển `MM-yyyy` thành `(year, month)` để sắp xếp chính xác theo thời gian
    private func parseMonthYear(_ name: String) -> (Int, Int) {
        let parts = name.split(separator: "-")
        if parts.count == 2, let m = Int(parts[0]), let y = Int(parts[1]) {
            return (y, m)
        }
        return (0, 0)
    }

    // MARK: - Tải 50 file mới nhất khi mở app (tránh treo máy khi có 1000+ file)

    func loadLatestRecordings(limit: Int = RecordingStorageManager.initialLoadLimit) async -> [RecordingItem] {
        await Task.detached(priority: .userInitiated) { [weak self] in
            guard let self = self else { return [] }
            let folders = self.listMonthYearFoldersDescending()
            var collected: [RecordingItem] = []
            collected.reserveCapacity(limit)

            for folder in folders {
                let items = self.readItems(in: folder)
                for item in items {
                    collected.append(item)
                    if collected.count >= limit {
                        return collected
                    }
                }
            }
            return collected
        }.value
    }

    // MARK: - Quét toàn bộ khi tìm kiếm hoặc lọc (Tên, Zalo, SĐT, Khác)

    func searchAllRecordings(query: String, filter: SearchFilterMode) async -> [RecordingItem] {
        await Task.detached(priority: .userInitiated) { [weak self] in
            guard let self = self else { return [] }
            let folders = self.listMonthYearFoldersDescending()
            let normalizedQuery = Self.normalizeText(query)
            let digitsQuery = Self.normalizePhone(query)
            var results: [RecordingItem] = []

            for folder in folders {
                if Task.isCancelled { return [] }
                let items = self.readItems(in: folder)
                for item in items {
                    if Task.isCancelled { return [] }
                    if self.matches(item: item, normalizedQuery: normalizedQuery, digitsQuery: digitsQuery, filter: filter) {
                        results.append(item)
                    }
                }
            }
            return results
        }.value
    }

    /// Đọc toàn bộ bản ghi trong một thư mục Tháng-Năm cụ thể
    func loadRecordings(inFolder folderName: String) async -> [RecordingItem] {
        await Task.detached(priority: .userInitiated) { [weak self] in
            guard let self = self else { return [] }
            let folderURL = self.rootDirectory.appendingPathComponent(folderName, isDirectory: true)
            return self.readItems(in: folderURL)
        }.value
    }

    // MARK: - Tạo file & lưu metadata

    func makeNewRecordingURL(date: Date = Date(), source: CallSource, phoneNumber: String?) -> URL {
        let folder = folderURL(for: date)
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd_HHmmss"
        let ts = fmt.string(from: date)
        let rawTarget = (phoneNumber?.isEmpty == false ? phoneNumber! : source.rawValue)
            .replacingOccurrences(of: "[^a-zA-Z0-9+_-]", with: "", options: .regularExpression)
        let fileName = "\(ts)_\(source.rawValue)_\(rawTarget).m4a"
        return folder.appendingPathComponent(fileName)
    }

    func saveMetadata(_ metadata: RecordingMetadata, for audioURL: URL) {
        let metaURL = metadataURL(for: audioURL)
        if let data = try? encoder.encode(metadata) {
            try? data.write(to: metaURL, options: .atomic)
        }
    }

    func moveToTrash(_ item: RecordingItem) throws {
        let destAudio = trashDirectory.appendingPathComponent(item.fileURL.lastPathComponent)
        let destMeta = trashDirectory.appendingPathComponent(item.metadataURL.lastPathComponent)
        if fileManager.fileExists(atPath: destAudio.path) {
            try? fileManager.removeItem(at: destAudio)
        }
        try fileManager.moveItem(at: item.fileURL, to: destAudio)
        if fileManager.fileExists(atPath: item.metadataURL.path) {
            try? fileManager.moveItem(at: item.metadataURL, to: destMeta)
        }
    }

    func deletePermanently(_ item: RecordingItem) throws {
        try fileManager.removeItem(at: item.fileURL)
        if fileManager.fileExists(atPath: item.metadataURL.path) {
            try? fileManager.removeItem(at: item.metadataURL)
        }
    }

    // MARK: - Private Helpers

    private func readItems(in folder: URL) -> [RecordingItem] {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let audioFiles = urls.filter { audioExtensions.contains($0.pathExtension.lowercased()) }
        // Sắp xếp file trong thư mục theo ngày tạo giảm dần (mới nhất trước)
        let sorted = audioFiles.sorted { a, b in
            let dateA = (try? a.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let dateB = (try? b.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return dateA > dateB
        }

        let folderName = folder.lastPathComponent
        return sorted.map { url in
            let values = try? url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey])
            let createdAt = values?.creationDate ?? Date()
            let fileSize = Int64(values?.fileSize ?? 0)
            let metaURL = metadataURL(for: url)
            let meta = loadOrInferMetadata(metaURL: metaURL, audioURL: url, fallbackDate: createdAt)
            return RecordingItem(
                id: meta.id,
                fileURL: url,
                metadataURL: metaURL,
                monthYearFolder: folderName,
                fileSize: fileSize,
                metadata: meta
            )
        }
    }

    private func metadataURL(for audioURL: URL) -> URL {
        audioURL.deletingPathExtension().appendingPathExtension("json")
    }

    private func loadOrInferMetadata(metaURL: URL, audioURL: URL, fallbackDate: Date) -> RecordingMetadata {
        if let data = try? Data(contentsOf: metaURL),
           let decoded = try? decoder.decode(RecordingMetadata.self, from: data) {
            return decoded
        }

        // Suy luận nhanh từ tên file nếu chưa có file .json đi kèm
        let name = audioURL.deletingPathExtension().lastPathComponent
        let lower = name.lowercased()
        let inferredSource: CallSource = lower.contains("zalo") ? .zalo
            : lower.contains("facetime") ? .facetime
            : lower.contains("messenger") ? .messenger
            : lower.contains("phone") ? .phone
            : .microphone

        let asset = AVURLAsset(url: audioURL)
        let duration = CMTimeGetSeconds(asset.duration)
        let safeDuration = duration.isFinite && duration > 0 ? duration : 0

        let meta = RecordingMetadata(
            id: UUID(),
            createdAt: fallbackDate,
            duration: safeDuration,
            phoneNumber: nil,
            contactName: nil,
            source: inferredSource,
            direction: inferredSource == .microphone ? .local : .incoming,
            note: nil,
            transcript: nil,
            isFavorite: false
        )
        return meta
    }

    private func matches(
        item: RecordingItem,
        normalizedQuery: String,
        digitsQuery: String,
        filter: SearchFilterMode
    ) -> Bool {
        // Kiểm tra bộ lọc trước
        switch filter {
        case .all:
            break
        case .zalo:
            let isZalo = item.metadata.source == .zalo ||
                item.fileURL.lastPathComponent.lowercased().contains("zalo")
            if !isZalo { return false }
        case .byName:
            guard let name = item.metadata.contactName, !name.trimmingCharacters(in: .whitespaces).isEmpty else {
                return false
            }
        case .phoneNumber:
            guard let phone = item.metadata.phoneNumber, !phone.trimmingCharacters(in: .whitespaces).isEmpty else {
                return false
            }
        case .uncategorized:
            if item.contactGroupName != "Khác" { return false }
        }

        if normalizedQuery.isEmpty && digitsQuery.isEmpty {
            return true
        }

        let titleNorm = Self.normalizeText(item.displayTitle)
        let nameNorm = Self.normalizeText(item.metadata.contactName ?? "")
        let sourceNorm = Self.normalizeText(item.metadata.source.displayName)
        let fileNorm = Self.normalizeText(item.fileURL.lastPathComponent)
        let folderNorm = Self.normalizeText(item.monthYearFolder)
        let noteNorm = Self.normalizeText(item.metadata.note ?? "")
        let phoneDigits = Self.normalizePhone(item.metadata.phoneNumber ?? "")

        if !normalizedQuery.isEmpty {
            if titleNorm.contains(normalizedQuery) ||
                nameNorm.contains(normalizedQuery) ||
                sourceNorm.contains(normalizedQuery) ||
                fileNorm.contains(normalizedQuery) ||
                folderNorm.contains(normalizedQuery) ||
                noteNorm.contains(normalizedQuery) {
                return true
            }
        }

        if !digitsQuery.isEmpty && phoneDigits.contains(digitsQuery) {
            return true
        }

        return false
    }

    private func ensureDirectoryExists(_ url: URL) -> Bool {
        if fileManager.fileExists(atPath: url.path) { return true }
        do {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            return true
        } catch {
            return false
        }
    }

    static func normalizeText(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalizePhone(_ phone: String) -> String {
        var digits = phone.filter { $0.isNumber }
        if digits.hasPrefix("84") && digits.count >= 10 {
            digits = "0" + digits.dropFirst(2)
        }
        return digits
    }
}
