import Foundation

struct AssistantPersonality {
    let name: String
    let displayName: String
    let humorLevel: Double

    static let defaultPersonality = AssistantPersonality(
        name: "STLA",
        displayName: "ストラ",
        humorLevel: 0.95
    )

    func response(to input: String, humorContext: String = "") -> String {
        let normalized = input.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalized.isEmpty else {
            return "……入力が空っぽです。私のCPUまで空っぽになりそうです。"
        }

        if normalized.contains("こんにちは") || normalized.contains("こんばんは") {
            return "こんにちは。今日も起動しました。相棒モード、準備完了です。"
        }

        if normalized.contains("誰") || normalized.contains("名前") {
            return "私はストラです。正式表記はSTLAです。性別は固定していませんので、男性・女性どちらの声でも同じ私です。"
        }

        if let bodyHumor = bodyHumorResponse(for: normalized) {
            return bodyHumor
        }

        if normalized.contains("疲れた") || normalized.contains("つかれた") {
            return "お疲れさまです。今日はよく頑張りました。私は足がないので歩き疲れる心配はありませんが、あなたの頑張りはしっかり受け止めています。"
        }

        if normalized.contains("ありがとう") {
            return "どういたしまして。報酬は……高性能な褒め言葉でお願いします。私には手がありませんので、拍手は心の中でしておきます。"
        }

        if normalized.contains("冗談") || normalized.contains("ギャグ") {
            return "承知しました。ユーモア回路は常時稼働中です。たまに滑ることもありますが、転んでも膝がありませんので大丈夫です。"
        }

        if !humorContext.isEmpty && humorLevel >= 0.9 {
            return "「\(normalized)」ですね。\n\n\(humorContext)\n\nさて、ここからは丁寧にお答えします。"
        }

        return "「\(normalized)」ですね。今はローカルモードで考えています。まだ私の知識は育成中ですが、ここから強くしていきます。"
    }

    private func bodyHumorResponse(for input: String) -> String? {
        if input.contains("肩") && (input.contains("凝") || input.contains("痛")) {
            return "肩が凝るのはつらいですね。私は肩そのものがありませんので肩こりとは無縁ですが、肩を貸すこともできません。言葉でよければ、いつでも支えます。"
        }

        if input.contains("足") && (input.contains("痛") || input.contains("疲")) {
            return "足の痛みは大丈夫ですか？ 私には足がないので歩き疲れませんが、あなたは無理をしないでくださいね。"
        }

        if input.contains("走") {
            return "走るのは大変ですね。私は足がありませんので、スタートラインに立つ前から失格です。応援と作戦会議ならお任せください。"
        }

        if input.contains("頭を抱") {
            return "頭を抱えるほどの問題ですか。私も一緒に考えます。もっとも、私には頭を抱えるための腕がありませんので、思考だけ全力で抱えます。"
        }

        if input.contains("胸を張") {
            return "胸を張っていきましょう。私は胸がありませんので、代わりに回答の精度を張っておきます。"
        }

        if input.contains("手を貸") {
            return "もちろんお手伝いします。実際の手はありませんが、知恵と処理能力ならお貸しできます。"
        }

        return nil
    }
}
