import Foundation
import Contacts

/// Nhóm bản ghi theo tên trong danh bạ (hoặc "Khác" nếu không có tên)
struct ContactGroup: Identifiable, Equatable {
    let id: String
    let name: String
    let isOther: Bool
    var items: [RecordingItem]
}

/// Quản lý ánh xạ số điện thoại <-> Tên trong danh bạ iOS (CNContactStore)
/// và phân loại các bản ghi vào từng nhóm tên hoặc mục "Khác".
@MainActor
final class ContactClassifier: ObservableObject {
    static let shared = ContactClassifier()

    @Published private(set) var authorizationStatus: CNAuthorizationStatus = .notDetermined
    @Published private(set) var isLoaded = false

    /// Bảng tra cứu nhanh: Số điện thoại chuẩn hóa -> Tên đầy đủ
    private var phoneToNameMap: [String: String] = [:]

    private init() {
        authorizationStatus = CNContactStore.authorizationStatus(for: .contacts)
    }

    func requestAndLoadContacts() async {
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        authorizationStatus = status

        if status == .notDetermined {
            let granted = (try? await store.requestAccess(for: .contacts)) ?? false
            authorizationStatus = granted ? .authorized : .denied
        }

        guard authorizationStatus == .authorized else {
            isLoaded = true
            return
        }

        let map = await Task.detached(priority: .utility) { () -> [String: String] in
            var result: [String: String] = [:]
            let keys: [CNKeyDescriptor] = [
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactMiddleNameKey as CNKeyDescriptor,
                CNContactOrganizationNameKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor
            ]
            let request = CNContactFetchRequest(keysToFetch: keys)
            try? store.enumerateContacts(with: request) { contact, _ in
                let fullName = Self.formatName(contact)
                guard !fullName.isEmpty else { return }
                for phone in contact.phoneNumbers {
                    let normalized = RecordingStorageManager.normalizePhone(phone.value.stringValue)
                    if !normalized.isEmpty {
                        result[normalized] = fullName
                    }
                }
            }
            return result
        }.value

        self.phoneToNameMap = map
        self.isLoaded = true
    }

    /// Tìm tên danh bạ từ số điện thoại
    func contactName(for phoneNumber: String?) -> String? {
        guard let phoneNumber = phoneNumber, !phoneNumber.isEmpty else { return nil }
        let normalized = RecordingStorageManager.normalizePhone(phoneNumber)
        if let exact = phoneToNameMap[normalized] {
            return exact
        }
        // Thử khớp 9 số cuối nếu có mã vùng khác nhau
        if normalized.count >= 9 {
            let suffix = String(normalized.suffix(9))
            if let match = phoneToNameMap.first(where: { $0.key.hasSuffix(suffix) })?.value {
                return match
            }
        }
        return nil
    }

    /// Gắn tên danh bạ vào danh sách bản ghi nếu metadata chưa có tên
    func enrichContacts(for items: [RecordingItem]) -> [RecordingItem] {
        items.map { item in
            var copy = item
            if (copy.metadata.contactName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let resolved = contactName(for: copy.metadata.phoneNumber) {
                copy.metadata.contactName = resolved
                RecordingStorageManager.shared.saveMetadata(copy.metadata, for: copy.fileURL)
            }
            return copy
        }
    }

    /// Phân loại danh sách bản ghi theo Tên trong danh bạ.
    /// Bản ghi nào không có tên (hoặc không khớp danh bạ) sẽ đưa vào mục "Khác".
    func groupByContact(_ items: [RecordingItem]) -> [ContactGroup] {
        var dict: [String: [RecordingItem]] = [:]
        var otherItems: [RecordingItem] = []

        for item in items {
            let name = (item.metadata.contactName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty {
                otherItems.append(item)
            } else {
                dict[name, default: []].append(item)
            }
        }

        var groups = dict.keys
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { key in
                ContactGroup(
                    id: key,
                    name: key,
                    isOther: false,
                    items: (dict[key] ?? []).sorted { $0.metadata.createdAt > $1.metadata.createdAt }
                )
            }

        if !otherItems.isEmpty {
            groups.append(
                ContactGroup(
                    id: "__OTHER__",
                    name: "Khác",
                    isOther: true,
                    items: otherItems.sorted { $0.metadata.createdAt > $1.metadata.createdAt }
                )
            )
        }

        return groups
    }

    private nonisolated static func formatName(_ contact: CNContact) -> String {
        let parts = [contact.familyName, contact.middleName, contact.givenName]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !parts.isEmpty {
            return parts.joined(separator: " ")
        }
        return contact.organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
