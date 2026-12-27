import SwiftUI
import LocalAuthentication

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var viewModel = RecordingsViewModel()
    @StateObject private var recorder = AudioRecorderService.shared
    @StateObject private var player = AudioPlayerService.shared
    @StateObject private var callMonitor = CallMonitorService.shared

    @State private var selectedItem: RecordingItem?
    @State private var selectedTab = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                recentListTab
                    .tabItem {
                        Label("Gần đây", systemImage: "waveform.circle.fill")
                    }
                    .tag(0)

                contactsTab
                    .tabItem {
                        Label("Danh bạ", systemImage: "person.2.fill")
                    }
                    .tag(1)

                foldersTab
                    .tabItem {
                        Label("Tháng-Năm", systemImage: "folder.fill")
                    }
                    .tag(2)

                settingsTab
                    .tabItem {
                        Label("Cài đặt", systemImage: "gearshape.fill")
                    }
                    .tag(3)
            }

            if player.currentItem != nil || recorder.isRecording {
                VStack(spacing: 6) {
                    if recorder.isRecording {
                        recordingBanner
                    }
                    if let current = player.currentItem {
                        miniPlayerBar(item: current)
                    }
                }
                .padding(.bottom, 52)
                .padding(.horizontal, 12)
            }
        }
        .task {
            await viewModel.bootstrap()
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active && !viewModel.isFullScanActive {
                Task { await viewModel.loadInitial50() }
            }
        }
        .sheet(item: $selectedItem) { item in
            RecordingDetailSheet(item: item, viewModel: viewModel)
        }
    }

    // MARK: - Tab 1: 50 file mới nhất + Tìm kiếm & Lọc toàn bộ

    private var recentListTab: some View {
        NavigationView {
            VStack(spacing: 0) {
                filterBar
                statusBanner
                if let err = recorder.lastError {
                    Text(err)
                        .font(.caption)
                        .foregroundColor(.orange)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if viewModel.isLoading && viewModel.recordings.isEmpty {
                    Spacer()
                    ProgressView("Đang tải...")
                    Spacer()
                } else if viewModel.recordings.isEmpty {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "mic.slash")
                            .font(.system(size: 40))
                            .foregroundColor(.secondary)
                        Text(viewModel.isFullScanActive ? "Không tìm thấy bản ghi phù hợp" : "Chưa có bản ghi nào")
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(viewModel.recordings) { item in
                            RecordingRow(
                                item: item,
                                isPlaying: player.currentItem?.id == item.id && player.isPlaying,
                                onPlayToggle: { player.togglePlay(item) },
                                onTapDetail: { selectedItem = item }
                            )
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    viewModel.deleteItem(item)
                                } label: {
                                    Label("Xóa", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .refreshable {
                        if viewModel.isFullScanActive {
                            await viewModel.scanAllForContacts()
                        } else {
                            await viewModel.loadInitial50()
                        }
                    }
                }
            }
            .navigationTitle("CallRecoderpro")
            .searchable(text: $viewModel.searchQuery, prompt: "Tìm tên, Zalo, số ĐT...")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        if recorder.isRecording {
                            recorder.stopRecording()
                        } else {
                            recorder.startRecording(source: .microphone, direction: .local)
                        }
                    } label: {
                        Image(systemName: recorder.isRecording ? "stop.circle.fill" : "record.circle")
                            .foregroundColor(recorder.isRecording ? .red : .accentColor)
                            .font(.title3)
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SearchFilterMode.allCases) { mode in
                    Button {
                        viewModel.selectedFilter = mode
                    } label: {
                        Text(mode.rawValue)
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(viewModel.selectedFilter == mode ? Color.accentColor : Color(.secondarySystemBackground))
                            .foregroundColor(viewModel.selectedFilter == mode ? .white : .primary)
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private var statusBanner: some View {
        HStack {
            if viewModel.isFullScanActive {
                Image(systemName: "magnifyingglass")
                Text("Đang quét toàn bộ thư mục: \(viewModel.recordings.count) kết quả")
            } else {
                Image(systemName: "bolt.fill")
                Text("Tải nhanh \(viewModel.recordings.count)/50 file mới nhất")
            }
            Spacer()
        }
        .font(.caption)
        .foregroundColor(.secondary)
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }

    // MARK: - Tab 2: Phân loại theo Danh bạ & Khác

    private var contactsTab: some View {
        NavigationView {
            List {
                ForEach(viewModel.contactGroups) { group in
                    Section {
                        ForEach(group.items) { item in
                            RecordingRow(
                                item: item,
                                isPlaying: player.currentItem?.id == item.id && player.isPlaying,
                                onPlayToggle: { player.togglePlay(item) },
                                onTapDetail: { selectedItem = item }
                            )
                        }
                    } header: {
                        HStack {
                            Image(systemName: group.isOther ? "questionmark.folder.fill" : "person.crop.circle.fill")
                            Text("\(group.name) (\(group.items.count))")
                        }
                    }
                }
            }
            .navigationTitle("Phân loại Danh bạ")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Quét hết") {
                        Task { await viewModel.scanAllForContacts() }
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - Tab 3: Thư mục Tháng-Năm (MM-yyyy)

    private var foldersTab: some View {
        NavigationView {
            List(viewModel.monthYearFolders, id: \.self) { folder in
                NavigationLink(destination: MonthFolderDetailView(folderName: folder, onSelect: { selectedItem = $0 })) {
                    HStack {
                        Image(systemName: "folder.fill")
                            .foregroundColor(.accentColor)
                        Text(folder)
                            .font(.headline)
                    }
                }
            }
            .navigationTitle("Thư mục Tháng-Năm")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        viewModel.refreshFolderList()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - Tab 4: Cài đặt TrollStore

    private var settingsTab: some View {
        NavigationView {
            Form {
                Section("Ghi âm tự động (TrollStore)") {
                    Toggle("Tự động ghi âm cuộc gọi", isOn: $callMonitor.isAutoRecordEnabled)
                    HStack {
                        Text("Trạng thái cuộc gọi")
                        Spacer()
                        Text(callMonitor.isCallActive ? "Đang có cuộc gọi" : "Chờ cuộc gọi")
                            .foregroundColor(.secondary)
                    }
                }

                Section("Lưu trữ & Hiệu năng") {
                    HStack {
                        Text("Giới hạn tải khi mở app")
                        Spacer()
                        Text("50 file mới nhất")
                            .foregroundColor(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Thư mục lưu trữ")
                        Text(RecordingStorageManager.shared.rootDirectory.path)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Section("Thông tin") {
                    HStack {
                        Text("Phiên bản")
                        Spacer()
                        Text("2.0.0 (TrollStore Unsigned)")
                            .foregroundColor(.secondary)
                    }
                    if let err = recorder.lastError {
                        Text("Trạng thái ghi âm: \(err)")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                }
            }
            .navigationTitle("Cài đặt")
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - Floating Banners

    private var recordingBanner: some View {
        HStack {
            Circle()
                .fill(Color.red)
                .frame(width: 10, height: 10)
            Text("Đang ghi âm • \(Int(recorder.elapsedTime))s")
                .font(.subheadline.bold())
            Spacer()
            Button("Dừng") {
                recorder.stopRecording()
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        }
        .padding(10)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func miniPlayerBar(item: RecordingItem) -> some View {
        HStack(spacing: 12) {
            Button {
                player.togglePlay(item)
            } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.title2)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayTitle)
                    .font(.subheadline.bold())
                    .lineLimit(1)
                Text("\(Int(player.currentTime))s / \(Int(player.duration))s")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button {
                player.stop()
            } label: {
                Image(systemName: "xmark.circle")
                    .foregroundColor(.secondary)
            }
        }
        .padding(10)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct RecordingRow: View {
    let item: RecordingItem
    let isPlaying: Bool
    let onPlayToggle: () -> Void
    let onTapDetail: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPlayToggle) {
                Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.title2)
                    .foregroundColor(.accentColor)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(item.displayTitle)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    Text(item.formattedDuration)
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                }
                HStack(spacing: 6) {
                    Label(item.metadata.source.displayName, systemImage: item.metadata.source.iconName)
                        .font(.caption)
                        .foregroundColor(.accentColor)
                    Text("• \(item.monthYearFolder)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    if let phone = item.metadata.phoneNumber, !phone.isEmpty {
                        Text("• \(phone)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onTapDetail)
        }
        .padding(.vertical, 4)
    }
}

struct MonthFolderDetailView: View {
    let folderName: String
    let onSelect: (RecordingItem) -> Void

    @StateObject private var player = AudioPlayerService.shared
    @State private var items: [RecordingItem] = []
    @State private var isLoading = true

    var body: some View {
        Group {
            if isLoading {
                ProgressView("Đang đọc thư mục \(folderName)...")
            } else if items.isEmpty {
                Text("Thư mục trống")
                    .foregroundColor(.secondary)
            } else {
                List(items) { item in
                    RecordingRow(
                        item: item,
                        isPlaying: player.currentItem?.id == item.id && player.isPlaying,
                        onPlayToggle: { player.togglePlay(item) },
                        onTapDetail: { onSelect(item) }
                    )
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(folderName)
        .task {
            let loaded = await RecordingStorageManager.shared.loadRecordings(inFolder: folderName)
            items = ContactClassifier.shared.enrichContacts(for: loaded)
            isLoading = false
        }
    }
}

struct RecordingDetailSheet: View {
    let item: RecordingItem
    @ObservedObject var viewModel: RecordingsViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var contactName: String
    @State private var phoneNumber: String
    @State private var source: CallSource
    @State private var note: String

    init(item: RecordingItem, viewModel: RecordingsViewModel) {
        self.item = item
        self.viewModel = viewModel
        _contactName = State(initialValue: item.metadata.contactName ?? "")
        _phoneNumber = State(initialValue: item.metadata.phoneNumber ?? "")
        _source = State(initialValue: item.metadata.source)
        _note = State(initialValue: item.metadata.note ?? "")
    }

    var body: some View {
        NavigationView {
            Form {
                Section("Thông tin phân loại") {
                    TextField("Tên liên hệ (để trống sẽ vào mục Khác)", text: $contactName)
                    TextField("Số điện thoại", text: $phoneNumber)
                        .keyboardType(.phonePad)
                    Picker("Nguồn", selection: $source) {
                        ForEach(CallSource.allCases) { s in
                            Text(s.displayName).tag(s)
                        }
                    }
                    TextField("Ghi chú", text: $note)
                }

                Section("Chi tiết file") {
                    detailRow("Thư mục", value: item.monthYearFolder)
                    detailRow("Thời lượng", value: item.formattedDuration)
                    detailRow("Dung lượng", value: item.formattedSize)
                    detailRow("Tên file", value: item.fileURL.lastPathComponent)
                }
            }
            .navigationTitle("Chi tiết bản ghi")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lưu") {
                        viewModel.updateMetadata(
                            for: item,
                            contactName: contactName,
                            phoneNumber: phoneNumber,
                            source: source,
                            note: note
                        )
                        dismiss()
                    }
                }
            }
        }
    }

    private func detailRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}
