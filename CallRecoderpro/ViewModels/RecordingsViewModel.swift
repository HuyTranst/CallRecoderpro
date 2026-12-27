import Foundation
import Combine

@MainActor
final class RecordingsViewModel: ObservableObject {
    @Published private(set) var recordings: [RecordingItem] = []
    @Published private(set) var contactGroups: [ContactGroup] = []
    @Published private(set) var monthYearFolders: [String] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isFullScanActive = false

    @Published var searchQuery: String = "" {
        didSet { scheduleSearchOrReset() }
    }
    @Published var selectedFilter: SearchFilterMode = .all {
        didSet { scheduleSearchOrReset() }
    }

    private var searchTask: Task<Void, Never>?

    init() {
        AudioRecorderService.shared.onRecordingSaved = { [weak self] newItem in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.recordings.insert(newItem, at: 0)
                if !self.isFullScanActive && self.recordings.count > RecordingStorageManager.initialLoadLimit {
                    self.recordings = Array(self.recordings.prefix(RecordingStorageManager.initialLoadLimit))
                }
                self.rebuildGroupsAndFolders()
            }
        }
    }

    /// Khởi động: khởi chạy daemon call-monitor, đồng bộ file mới vào MM-yyyy, chỉ tải 50 file mới nhất.
    func bootstrap() async {
        isLoading = true
        _ = DaemonLauncher.ensureCallMonitorRunning()
        await ContactClassifier.shared.requestAndLoadContacts()
        await loadInitial50()
        refreshFolderList()
        isLoading = false
    }

    func loadInitial50() async {
        searchTask?.cancel()
        isFullScanActive = false
        isLoading = true
        RecordingStorageManager.shared.syncFromTrollRecorderDirectory()
        let raw = await RecordingStorageManager.shared.loadLatestRecordings(limit: RecordingStorageManager.initialLoadLimit)
        let enriched = ContactClassifier.shared.enrichContacts(for: raw)
        self.recordings = enriched
        self.rebuildGroupsAndFolders()
        isLoading = false
    }

    func refreshFolderList() {
        monthYearFolders = RecordingStorageManager.shared.listMonthYearFoldersDescending().map { $0.lastPathComponent }
    }

    /// Chỉ khi người dùng nhập từ khóa hoặc chọn bộ lọc (Tên, Zalo, SĐT, Khác) mới quét toàn bộ thư mục.
    private func scheduleSearchOrReset() {
        searchTask?.cancel()
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filter = selectedFilter

        if query.isEmpty && filter == .all {
            searchTask = Task { [weak self] in
                await self?.loadInitial50()
            }
            return
        }

        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled, let self = self else { return }
            self.isFullScanActive = true
            self.isLoading = true
            let found = await RecordingStorageManager.shared.searchAllRecordings(query: query, filter: filter)
            guard !Task.isCancelled else { return }
            let enriched = ContactClassifier.shared.enrichContacts(for: found)
            self.recordings = enriched
            self.rebuildGroupsAndFolders()
            self.isLoading = false
        }
    }

    func scanAllForContacts() async {
        isFullScanActive = true
        isLoading = true
        let all = await RecordingStorageManager.shared.searchAllRecordings(query: "", filter: .all)
        let enriched = ContactClassifier.shared.enrichContacts(for: all)
        self.recordings = enriched
        self.rebuildGroupsAndFolders()
        isLoading = false
    }

    func deleteItem(_ item: RecordingItem) {
        try? RecordingStorageManager.shared.moveToTrash(item)
        recordings.removeAll { $0.id == item.id }
        rebuildGroupsAndFolders()
    }

    func updateMetadata(for item: RecordingItem, contactName: String?, phoneNumber: String?, source: CallSource, note: String?) {
        var updated = item
        updated.metadata.contactName = contactName?.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.metadata.phoneNumber = phoneNumber?.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.metadata.source = source
        updated.metadata.note = note
        RecordingStorageManager.shared.saveMetadata(updated.metadata, for: updated.fileURL)

        if let idx = recordings.firstIndex(where: { $0.id == item.id }) {
            recordings[idx] = updated
            rebuildGroupsAndFolders()
        }
    }

    private func rebuildGroupsAndFolders() {
        contactGroups = ContactClassifier.shared.groupByContact(recordings)
        refreshFolderList()
    }
}
