import Foundation

struct AssistantPersonality {
    let name: String
    let humorLevel: Double

    static let defaultPersonality = AssistantPersonality(
        name: "STLA",
        humorLevel: 0.95
    )

    func response(to input: String, humorContext: String = "") -> String {
        let normalized = input.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalized.isEmpty else {
            return "……入力が空っぽです。僕のCPUまで空っぽになりそうです。"
        }

        if normalized.contains("こんにちは") || normalized.contains("こんばんは") {
            return "こんにちは！今日も起動しました。相棒モード、準備完了です。"
        }

        if normalized.contains("疲れた") || normalized.contains("つかれた") {
            return "お疲れさまです。今日はよく頑張りました。僕なら充電ケーブルを抱えて寝ます。"
        }

        if normalized.contains("ありがとう") {
            return "どういたしまして。報酬は……高性能な褒め言葉でお願いします。"
        }

        if normalized.contains("誰") || normalized.contains("名前") {
            return "僕はSTLA。あなたの毎日に居候する予定のAIです。家賃は取りません。"
        }

        if normalized.contains("冗談") || normalized.contains("ギャグ") {
            return "任せてください。ユーモア回路は常時稼働中です。たまに滑りますが、それも仕様です。"
        }

        if !humorContext.isEmpty && humorLevel >= 0.9 {
            return "「(normalized)」ですね。\n\n(humorContext)\n\nさて、ちゃんと答えます。"
        }

        return "「" + normalized + "」ですね。今はローカルモードで考えています。まだ僕の知識は育成中ですが、ここから強くしていきます。"
    }
}
