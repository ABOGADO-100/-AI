import Combine
import Foundation
import LocalAuthentication
import Security

struct EmergencyContact: Codable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let phoneNumber: String

    init(id: UUID = UUID(), name: String, phoneNumber: String) {
        self.id = id
        self.name = name
        self.phoneNumber = phoneNumber
    }

    var phoneURL: URL? {
        URL(string: "tel:\(phoneNumber)")
    }
}

struct OfflineRouteNote: Codable, Identifiable, Equatable {
    let id: UUID
    let title: String
    let route: String
    let memo: String

    init(id: UUID = UUID(), title: String, route: String, memo: String) {
        self.id = id
        self.title = title
        self.route = route
        self.memo = memo
    }
}

enum OfflineSafetyKitPolicy {
    static let maximumEmergencyContacts = 5
    static let maximumRouteNotes = 10

    static func normalizedContactName(_ rawValue: String) -> String? {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 40,
              !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return nil
        }
        return value
    }

    /// Accepts only a plain phone number. Extensions, markup and arbitrary text are rejected.
    static func normalizedPhoneNumber(_ rawValue: String) -> String? {
        let value = rawValue.precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 32 else { return nil }

        var digits = ""
        var hasLeadingPlus = false
        for scalar in value.unicodeScalars {
            if scalar.value >= 48 && scalar.value <= 57 {
                digits.unicodeScalars.append(scalar)
            } else if scalar == "+" && digits.isEmpty && !hasLeadingPlus {
                hasLeadingPlus = true
            } else if " -().".unicodeScalars.contains(scalar) {
                continue
            } else {
                return nil
            }
        }

        guard (7...15).contains(digits.count) else { return nil }
        return (hasLeadingPlus ? "+" : "") + digits
    }

    static func makeEmergencyContact(name: String, phoneNumber: String) -> EmergencyContact? {
        guard let safeName = normalizedContactName(name),
              let safePhone = normalizedPhoneNumber(phoneNumber) else {
            return nil
        }
        return EmergencyContact(name: safeName, phoneNumber: safePhone)
    }

    static func canAddEmergencyContact(
        _ contacts: [EmergencyContact],
        candidate: EmergencyContact
    ) -> Bool {
        guard contacts.count < maximumEmergencyContacts else { return false }
        return !contacts.contains {
            normalizedPhoneNumber($0.phoneNumber) == candidate.phoneNumber
        }
    }

    static func makeRouteNote(
        title: String,
        route: String,
        memo: String
    ) -> OfflineRouteNote? {
        let safeTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeRoute = route.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeMemo = memo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safeTitle.isEmpty, safeTitle.count <= 60,
              !safeRoute.isEmpty, safeRoute.count <= 500,
              safeMemo.count <= 500 else {
            return nil
        }
        return OfflineRouteNote(title: safeTitle, route: safeRoute, memo: safeMemo)
    }

    static func canSaveRouteNote(
        _ notes: [OfflineRouteNote],
        candidate: OfflineRouteNote,
        replacingID: UUID? = nil
    ) -> Bool {
        if let replacingID {
            guard notes.contains(where: { $0.id == replacingID }) else { return false }
            return !notes.contains {
                $0.id != replacingID
                    && $0.title.caseInsensitiveCompare(candidate.title) == .orderedSame
            }
        }
        guard notes.count < maximumRouteNotes else { return false }
        return !notes.contains {
            $0.title.caseInsensitiveCompare(candidate.title) == .orderedSame
        }
    }
}

private struct OfflineSafetyKitState: Codable {
    var emergencyContacts: [EmergencyContact]
    var routeNotes: [OfflineRouteNote]
}

/// User-entered safety details live in a passcode-protected, device-only Keychain item.
/// Nothing is synced, shared, called, or messaged automatically.
@MainActor
final class OfflineSafetyKitStore: ObservableObject {
    @Published private(set) var emergencyContacts: [EmergencyContact] = []
    @Published private(set) var routeNotes: [OfflineRouteNote] = []
    @Published private(set) var storageErrorMessage: String?

    private let keychainService = "com.stla.ai.offline-safety-kit"
    private let keychainAccount = "offline-safety-kit-v1"

    init() {
        load()
    }

    @discardableResult
    func addEmergencyContact(name: String, phoneNumber: String) -> Bool {
        guard let contact = OfflineSafetyKitPolicy.makeEmergencyContact(
            name: name,
            phoneNumber: phoneNumber
        ), OfflineSafetyKitPolicy.canAddEmergencyContact(emergencyContacts, candidate: contact) else {
            storageErrorMessage = "連絡先の名前・電話番号を確認してください。最大5件で、同じ電話番号は重複登録できません。"
            return false
        }

        var updated = emergencyContacts
        updated.append(contact)
        guard persist(contacts: updated, routeNotes: routeNotes) else { return false }
        emergencyContacts = updated
        storageErrorMessage = nil
        return true
    }

    @discardableResult
    func deleteEmergencyContact(id: UUID) -> Bool {
        let updated = emergencyContacts.filter { $0.id != id }
        guard updated.count != emergencyContacts.count else { return false }
        guard persist(contacts: updated, routeNotes: routeNotes) else { return false }
        emergencyContacts = updated
        storageErrorMessage = nil
        return true
    }

    @discardableResult
    func saveRouteNote(title: String, route: String, memo: String) -> Bool {
        guard let candidate = OfflineSafetyKitPolicy.makeRouteNote(
            title: title,
            route: route,
            memo: memo
        ), OfflineSafetyKitPolicy.canSaveRouteNote(routeNotes, candidate: candidate) else {
            storageErrorMessage = "経路名・駅名を確認してください。最大10件で、同じ名前のメモは登録できません。"
            return false
        }

        var updated = routeNotes
        updated.append(candidate)
        guard persist(contacts: emergencyContacts, routeNotes: updated) else { return false }
        routeNotes = updated
        storageErrorMessage = nil
        return true
    }

    @discardableResult
    func deleteRouteNote(id: UUID) -> Bool {
        let updated = routeNotes.filter { $0.id != id }
        guard updated.count != routeNotes.count else { return false }
        guard persist(contacts: emergencyContacts, routeNotes: updated) else { return false }
        routeNotes = updated
        storageErrorMessage = nil
        return true
    }

    @discardableResult
    func clearAll() -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            storageErrorMessage = "安全メモをKeychainから削除できませんでした。"
            return false
        }
        emergencyContacts = []
        routeNotes = []
        storageErrorMessage = nil
        return true
    }

    private func load() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status != errSecItemNotFound else { return }
        guard status == errSecSuccess, let data = result as? Data else {
            storageErrorMessage = "安全メモをKeychainから読み込めませんでした。iPhoneのロックを解除して再度確認してください。"
            return
        }

        do {
            let state = try JSONDecoder().decode(OfflineSafetyKitState.self, from: data)
            emergencyContacts = state.emergencyContacts.filter {
                OfflineSafetyKitPolicy.makeEmergencyContact(
                    name: $0.name,
                    phoneNumber: $0.phoneNumber
                ) != nil
            }.prefix(OfflineSafetyKitPolicy.maximumEmergencyContacts).map { $0 }
            routeNotes = state.routeNotes.filter {
                OfflineSafetyKitPolicy.makeRouteNote(
                    title: $0.title,
                    route: $0.route,
                    memo: $0.memo
                ) != nil
            }.prefix(OfflineSafetyKitPolicy.maximumRouteNotes).map { $0 }
        } catch {
            storageErrorMessage = "安全メモの形式を確認できませんでした。データは自動上書きしていません。"
        }
    }

    private func persist(
        contacts: [EmergencyContact],
        routeNotes: [OfflineRouteNote]
    ) -> Bool {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            storageErrorMessage = "安全メモの保存にはiPhoneのパスコード設定が必要です。"
            return false
        }

        let state = OfflineSafetyKitState(
            emergencyContacts: contacts,
            routeNotes: routeNotes
        )
        let data: Data
        do {
            data = try JSONEncoder().encode(state)
        } catch {
            storageErrorMessage = "安全メモを保存用データへ変換できませんでした。"
            return false
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                storageErrorMessage = "安全メモを保護されたKeychainへ保存できませんでした。"
                return false
            }
        } else if updateStatus != errSecSuccess {
            storageErrorMessage = "安全メモを保護されたKeychainへ更新できませんでした。"
            return false
        }

        return true
    }
}
