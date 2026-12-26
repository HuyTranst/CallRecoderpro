import Foundation

/// Nguồn phát sinh bản ghi âm (cuộc gọi thường, Zalo, FaceTime, Micro...)
enum CallSource: String, Codable, CaseIterable, Identifiable {
    case phone = "Phone"
    case zalo = "Zalo"
    case facetime = "FaceTime"
    case messenger = "Messenger"
    case microphone = "Mic"
    case other = "Khác"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .phone: return "Cuộc gọi"
        case .zalo: return "Zalo"
        case .facetime: return "FaceTime"
        case .messenger: return "Messenger"
        case .microphone: return "Ghi âm"
        case .other: return "Khác"
        }
    }

    var iconName: String {
        switch self {
        case .phone: return "phone.fill"
        case .zalo: return "bubble.left.and.bubble.right.fill"
        case .facetime: return "video.fill"
        case .messenger: return "message.fill"
        case .microphone: return "mic.fill"
        case .other: return "waveform"
        }
    }
}

/// Hướng cuộc gọi
enum CallDirection: String, Codable {
    case incoming = "incoming"
    case outgoing = "outgoing"
    case local = "local"

    var displayName: String {
        switch self {
        case .incoming: return "Gọi đến"
        case .outgoing: return "Gọi đi"
        case .local: return "Ghi trực tiếp"
        }
    }
}

/// Bộ lọc tìm kiếm toàn bộ thư mục
enum SearchFilterMode: String, CaseIterable, Identifiable {
    case all = "Tất cả"
    case byName = "Theo tên"
    case zalo = "Zalo"
    case phoneNumber = "Số ĐT"
    case uncategorized = "Khác"

    var id: String { rawValue }
}

/// Metadata lưu kèm mỗi file âm thanh (.json sidecar)
struct RecordingMetadata: Codable, Equatable {
    var id: UUID
    var createdAt: Date
    var duration: TimeInterval
    var phoneNumber: String?
    var contactName: String?
    var source: CallSource
    var direction: CallDirection
    var note: String?
    var transcript: String?
    var isFavorite: Bool
}

/// Bản ghi hiển thị trong danh sách
struct RecordingItem: Identifiable, Equatable {
    let id: UUID
    let fileURL: URL
    let metadataURL: URL
    let monthYearFolder: String
    let fileSize: Int64
    var metadata: RecordingMetadata

    /// Tên hiển thị ưu tiên: Tên danh bạ -> Số ĐT -> Tên file
    var displayTitle: String {
        if let name = metadata.contactName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        if let phone = metadata.phoneNumber?.trimmingCharacters(in: .whitespacesAndNewlines), !phone.isEmpty {
            return phone
        }
        return fileURL.deletingPathExtension().lastPathComponent
    }

    /// Tên nhóm phân loại theo danh bạ; nếu không có tên thì vào mục "Khác"
    var contactGroupName: String {
        if let name = metadata.contactName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return "Khác"
    }

    var formattedDuration: String {
        let total = Int(metadata.duration)
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }
}
