import SwiftUI

struct OfflineSafetyKitView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: OfflineSafetyKitStore
    @ObservedObject var voiceManager: VoiceManager

    @State private var contactName = ""
    @State private var contactPhone = ""
    @State private var routeTitle = ""
    @State private var routeDescription = ""
    @State private var routeMemo = ""
    @State private var statusMessage: String?

    private var freshLocation: LocationSharePayload? {
        guard let snapshot = voiceManager.locationSnapshot, snapshot.isFresh() else {
            return nil
        }
        return snapshot
    }

    var body: some View {
        Form {
            Section("緊急連絡先") {
                Text("信頼できる家族・保護者などを最大5件登録できます。電話番号はこのiPhoneのKeychainに保存し、外部送信しません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if store.emergencyContacts.isEmpty {
                    Text("まだ登録されていません。")
                        .foregroundStyle(.secondary)
                }

                ForEach(store.emergencyContacts) { contact in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(contact.name)
                            .font(.headline)
                        Text(contact.phoneNumber)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        HStack {
                            if let phoneURL = contact.phoneURL {
                                Link(destination: phoneURL) {
                                    Label("電話", systemImage: "phone")
                                }
                            }
                            ShareLink(item: helpMessage(for: contact)) {
                                Label("助けを求める文面を共有", systemImage: "square.and.arrow.up")
                            }
                        }
                        .font(.subheadline)
                        Button("この連絡先を削除", role: .destructive) {
                            _ = store.deleteEmergencyContact(id: contact.id)
                        }
                        .font(.caption)
                    }
                    .padding(.vertical, 4)
                }

                TextField("名前（例：保護者）", text: $contactName)
                    .textContentType(.name)
                    .autocorrectionDisabled()
                TextField("電話番号", text: $contactPhone)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)

                Button("緊急連絡先を保存") {
                    if store.addEmergencyContact(name: contactName, phoneNumber: contactPhone) {
                        contactName = ""
                        contactPhone = ""
                        statusMessage = "連絡先を端末内に保存しました。"
                    } else {
                        statusMessage = nil
                    }
                }
                .disabled(contactName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || contactPhone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Text("電話や共有は、ここで本人が操作した場合だけ実行します。STLAが自動で電話・SMS・位置情報送信を行うことはありません。共有先もiOSの共有画面で本人が選びます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("オフライン移動メモ") {
                Text("いつも使う経路を自分で登録しておくと、通信圏外でも駅名や乗り換えメモを確認できます。時刻表・運休・遅延を自動更新する機能ではありません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if store.routeNotes.isEmpty {
                    Text("経路メモはまだありません。")
                        .foregroundStyle(.secondary)
                }

                ForEach(store.routeNotes) { note in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(note.title)
                            .font(.headline)
                        Text(note.route)
                            .font(.body)
                            .textSelection(.enabled)
                        if !note.memo.isEmpty {
                            Text(note.memo)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        Button("この経路メモを削除", role: .destructive) {
                            _ = store.deleteRouteNote(id: note.id)
                        }
                        .font(.caption)
                    }
                    .padding(.vertical, 4)
                }

                TextField("経路の名前（例：通学）", text: $routeTitle)
                    .textInputAutocapitalization(.never)
                TextField("駅名を順番に入力（例：A駅 → B駅 → C駅）", text: $routeDescription, axis: .vertical)
                    .lineLimit(2...4)
                TextField("乗り換え場所・目印など（任意）", text: $routeMemo, axis: .vertical)
                    .lineLimit(2...3)

                Button("経路メモを保存") {
                    if store.saveRouteNote(
                        title: routeTitle,
                        route: routeDescription,
                        memo: routeMemo
                    ) {
                        routeTitle = ""
                        routeDescription = ""
                        routeMemo = ""
                        statusMessage = "経路メモを端末内に保存しました。"
                    } else {
                        statusMessage = nil
                    }
                }
                .disabled(routeTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || routeDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            Section("圏外・迷子への備え") {
                Label("駅員・店員・近くの信頼できる大人など、助けを求められる人がいる安全な場所へ移動します。", systemImage: "person.fill.questionmark")
                Label("最後に確認できた駅名・目印・進行方向を、推測せずに整理します。", systemImage: "signpost.right")
                Label("むやみに線路・立入禁止区域・見知らぬ道へ入らず、案内表示や係員の指示を優先します。", systemImage: "exclamationmark.triangle")
                Label("必要な場合は110（警察）または119（消防・救急）へ連絡します。", systemImage: "phone")
                Text("通信圏外では地図・電話・メッセージが使えない場合があります。保存した経路メモは参考情報で、現在の運行状況や安全を保証するものではありません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Text("登録した連絡先と経路メモは、パスコードが設定されたこのiPhone専用のKeychainに保存します。iCloud同期や位置履歴への保存は行いません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("連絡先と経路メモをすべて削除", role: .destructive) {
                    if store.clearAll() {
                        statusMessage = "保存した連絡先と経路メモを削除しました。"
                    } else {
                        statusMessage = nil
                    }
                }
                .disabled(store.emergencyContacts.isEmpty && store.routeNotes.isEmpty)
            }

            if let statusMessage {
                Section {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let error = store.storageErrorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
        .navigationTitle("オフライン支援")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func helpMessage(for contact: EmergencyContact) -> String {
        var message = "助けが必要です。可能なら連絡してください。"
        if let freshLocation {
            message += "\n\n" + freshLocation.shareText
        } else {
            message += "\n現在地は取得できていないか、情報が古いため、この文面には含めていません。"
        }
        message += "\n\n宛先：\(contact.name)（共有先はiOSの共有画面で確認してください）"
        return message
    }
}
