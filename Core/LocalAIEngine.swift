import Foundation

enum AIConversationScope: Hashable, Sendable {
    case administrator
    case guest
}

@MainActor
protocol LocalAIEngine {
    func generateResponse(for input: String, scope: AIConversationScope) async -> String
    func summarizeSearchResults(
        query: String,
        results: [OnlineSearchResult],
        scope: AIConversationScope
    ) async -> String?
    func resetConversation(for scope: AIConversationScope)
}

extension LocalAIEngine {
    /// Engines without a generative model can leave search results unsummarized.
    /// The caller will still show the original result snippets and source links.
    func summarizeSearchResults(
        query: String,
        results: [OnlineSearchResult],
        scope: AIConversationScope
    ) async -> String? {
        nil
    }

    func resetConversation(for scope: AIConversationScope) {}
}

@MainActor
final class DemoLocalAIEngine: LocalAIEngine {
    private struct QuizQuestion {
        let question: String
        let answer: String
        let explanation: String
    }

    private enum DemoGame {
        case quiz(index: Int)
        case riddle
        case shiritori
        case detective
    }

    private let personality: AssistantPersonality
    private var activeGames: [AIConversationScope: DemoGame] = [:]
    private var lastShiritoriWords: [AIConversationScope: String] = [:]

    private let quizQuestions: [QuizQuestion] = [
        QuizQuestion(
            question: "日本の都道府県で、面積が最も大きいのはどこでしょう？",
            answer: "北海道",
            explanation: "北海道です。広さは約8万平方キロメートルで、2位の岩手県ではなく、岩手県の約4倍あります。"
        ),
        QuizQuestion(
            question: "光が1秒間に進む距離は、およそ何万キロメートルでしょう？",
            answer: "30万",
            explanation: "約30万kmです。地球を7周半ほどできる距離ですね。"
        ),
        QuizQuestion(
            question: "水が標準的な大気圧で沸騰する温度は何℃でしょう？",
            answer: "100",
            explanation: "約100℃です。標高や気圧によって沸点は変わります。"
        )
    ]

    init(personality: AssistantPersonality = .defaultPersonality) {
        self.personality = personality
    }

    func generateResponse(for input: String, scope: AIConversationScope) async -> String {
        let userInput = extractUserInput(from: input)

        if input.contains("あなたはストラです。ユーザーに自分から自然に話しかける短い一言") {
            return proactivePrompt()
        }

        if input.contains("今日の振り返り依頼です") {
            return dailyRecap(from: input)
        }

        if input.contains("ストラ自身の改善レビュー依頼です") {
            return selfReview(from: input)
        }

        if input.contains("雑学・興味発見モードです") {
            return triviaPrompt()
        }

        if input.contains("ミニゲーム状態:") {
            return playGame(input: userInput, directive: gameDirective(from: input), scope: scope)
        }

        return personality.response(to: userInput)
    }

    func resetConversation(for scope: AIConversationScope) {
        activeGames[scope] = nil
        lastShiritoriWords[scope] = nil
    }

    private func extractUserInput(from prompt: String) -> String {
        let marker = "今回のユーザー入力:\n"
        guard let range = prompt.range(of: marker, options: .backwards) else {
            return prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return String(prompt[range.upperBound...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func gameDirective(from prompt: String) -> String {
        let marker = "ミニゲーム状態:\n"
        guard let range = prompt.range(of: marker, options: .backwards) else { return "" }
        return String(prompt[range.upperBound...])
            .components(separatedBy: "\n\n")
            .first ?? ""
    }

    private func playGame(input: String, directive: String, scope: AIConversationScope) -> String {
        if directive.contains("ユーザーがゲーム終了を希望") {
            activeGames[scope] = nil
            lastShiritoriWords[scope] = nil
            return "了解です。ゲーム終了！通常会話に戻ります。"
        }

        if directive.contains("しりとりを開始してください") {
            activeGames[scope] = .shiritori
            lastShiritoriWords[scope] = "りんご"
            return "しりとり開始です。最初は「りんご」！ 次は「ご」からどうぞ。"
        }

        if directive.contains("クイズを開始してください") {
            activeGames[scope] = .quiz(index: 0)
            return "では第1問！\n\(quizQuestions[0].question)"
        }

        if directive.contains("なぞなぞを開始してください") {
            activeGames[scope] = .riddle
            return "問題です。パンはパンでも、食べられないパンは何でしょう？"
        }

        if directive.contains("安全で日常的な題材の推理ゲーム") {
            activeGames[scope] = .detective
            return "推理ゲームです。ある人は雨の日に傘を持たずに歩いたのに、髪がまったく濡れませんでした。なぜでしょう？ はい／いいえで答えられる質問をどうぞ。"
        }

        switch activeGames[scope] {
        case .shiritori:
            return continueShiritori(with: input, scope: scope)
        case .quiz(let index):
            return continueQuiz(with: input, index: index, scope: scope)
        case .riddle:
            if input.contains("ヒント") {
                return "ヒント：料理で使う道具です。"
            }
            if input.contains("フライパン") {
                activeGames[scope] = nil
                return "正解！フライパンです。なかなかやりますね。"
            }
            return "惜しい！ もう少し考えてみてください。「ヒント」と言えば手がかりを出します。"
        case .detective:
            if input.contains("髪") || input.contains("坊主") || input.contains("はげ") {
                activeGames[scope] = nil
                return "正解です。髪がなかったからです。シンプルな謎でしたね。"
            }
            if input.contains("ヒント") {
                return "ヒント：その人の髪型に注目してください。"
            }
            return "なるほど。答えはまだ秘密です。もう一つ質問してみてください。「ヒント」でも進められます。"
        case .none:
            return "ゲームの状態を確認できませんでした。「クイズ開始」「しりとりしよう」などで新しく始められます。"
        }
    }

    private func continueQuiz(with input: String, index: Int, scope: AIConversationScope) -> String {
        guard quizQuestions.indices.contains(index) else {
            activeGames[scope] = nil
            return "クイズ終了！ 全問出題しました。お付き合いありがとうございます。"
        }

        let question = quizQuestions[index]
        let normalized = input.replacingOccurrences(of: " ", with: "")
        let correct = normalized.localizedCaseInsensitiveContains(question.answer)

        let result = correct ? "正解です！" : "今回は不正解。正解は「\(question.answer)」でした。"
        let explanation = question.explanation
        let nextIndex = index + 1

        guard quizQuestions.indices.contains(nextIndex) else {
            activeGames[scope] = nil
            return "\(result) \(explanation)\nこれで全3問終了です！"
        }

        activeGames[scope] = .quiz(index: nextIndex)
        return "\(result) \(explanation)\n\n第\(nextIndex + 1)問！\n\(quizQuestions[nextIndex].question)"
    }

    private func continueShiritori(with input: String, scope: AIConversationScope) -> String {
        let word = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "　", with: "")

        guard !word.isEmpty else { return "単語を一つどうぞ。前の言葉の最後の文字から始めてください。" }
        guard let previous = lastShiritoriWords[scope],
              let expected = previous.last else {
            lastShiritoriWords[scope] = "りんご"
            return "「りんご」から再開しましょう。「ご」からどうぞ。"
        }

        if word.hasSuffix("ん") {
            activeGames[scope] = nil
            lastShiritoriWords[scope] = nil
            return "「ん」で終わりましたね。今回はストラの勝ちです。再戦はいつでもどうぞ。"
        }

        let expectedStart = normalizedKana(String(expected))
        let actualStart = normalizedKana(String(word.first ?? " "))
        guard expectedStart == actualStart else {
            return "「\(previous)」の次は「\(expected)」からです。もう一度どうぞ。"
        }

        lastShiritoriWords[scope] = word
        let reply = shiritoriReply(for: normalizedKana(String(word.last ?? "あ")))
        lastShiritoriWords[scope] = reply
        return "つながっていますね。「\(word)」……ではストラは「\(reply)」！ 次は「\(reply.suffix(1))」からどうぞ。"
    }

    private func shiritoriReply(for first: String) -> String {
        let words: [String: String] = [
            "あ": "あさひ", "い": "いちご", "う": "うさぎ", "え": "えんぴつ",
            "お": "おにぎり", "か": "かめら", "き": "きつね", "く": "くるま",
            "け": "けむし", "こ": "こあら", "さ": "さくら", "し": "しんぶん",
            "す": "すいか", "せ": "せかい", "そ": "そら", "た": "たぬき",
            "ち": "ちず", "つ": "つみき", "て": "てがみ", "と": "とまと",
            "な": "なす", "に": "にわとり", "ぬ": "ぬいぐるみ", "ね": "ねこ",
            "の": "のり", "は": "はさみ", "ひ": "ひこうき", "ふ": "ふね",
            "へ": "へび", "ほ": "ほし", "ま": "まくら", "み": "みかん",
            "む": "むし", "め": "めがね", "も": "もも", "や": "やさい",
            "ゆ": "ゆき", "よ": "よる", "ら": "らっぱ", "り": "りす",
            "る": "るす", "れ": "れもん", "ろ": "ろうそく", "わ": "わに"
        ]
        return words[first] ?? "ねこ"
    }

    private func normalizedKana(_ value: String) -> String {
        let smallKana: [Character: Character] = [
            "ゃ": "や", "ゅ": "ゆ", "ょ": "よ", "ぁ": "あ", "ぃ": "い",
            "ぅ": "う", "ぇ": "え", "ぉ": "お", "っ": "つ", "ゎ": "わ"
        ]

        var hiragana = ""
        for scalar in value.unicodeScalars {
            if (0x30A1...0x30F6).contains(scalar.value),
               let mapped = UnicodeScalar(scalar.value - 0x60) {
                hiragana.unicodeScalars.append(mapped)
            } else {
                hiragana.unicodeScalars.append(scalar)
            }
        }

        return String(hiragana.map { smallKana[$0] ?? $0 })
    }

    private func dailyRecap(from prompt: String) -> String {
        let startMarker = "今日の日付が付いた記憶:\n"
        let endMarker = "\n最近取得した公開トレンド情報"
        guard let start = prompt.range(of: startMarker),
              let end = prompt.range(of: endMarker),
              start.upperBound <= end.lowerBound else {
            return "今日の会話記録を読み取れませんでした。"
        }

        let records = String(prompt[start.upperBound..<end.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if records.isEmpty || records.contains("今日の記憶はありません") {
            return "今日はまだストラとの会話記録がありません。今日の出来事を話してもらえれば、次から振り返りに使えます。"
        }

        return "今日の会話記録をまとめました。\n\n\(records)\n\nこれは今日ストラに話してくれた内容の記録で、実際の一日の全てを表すものではありません。"
    }

    private func selfReview(from prompt: String) -> String {
        let marker = "応答回数:"
        guard let range = prompt.range(of: marker) else {
            return "診断情報を読み取れませんでした。"
        }
        let metrics = String(prompt[range.lowerBound...])
            .components(separatedBy: "\n音声環境:")
            .first ?? ""
        return "ストラの簡易自己レビューです。\n\(metrics)\n\nこれは件数ベースの目安であり、回答の正確さや満足度を直接証明するものではありません。具体的な改善要望があれば、それを優先して調整します。"
    }

    private func triviaPrompt() -> String {
        "雑学です。タコには心臓が3つあります。2つはえらへ血液を送り、もう1つは全身へ送ります。……私には心臓はありませんが、回答の処理系は今日も稼働中です。"
    }

    private func proactivePrompt() -> String {
        let prompts = [
            "そういえば、最近気になっていることはありますか？ 雑談でも作業でも、こちらは待機しています。",
            "小休憩の時間かもしれませんね。今日ひとつだけ片付けるなら、何にしますか？",
            "雑学を一つ。タコの心臓は3つあります。私は心臓ゼロ、でも質問は受け付けます。",
            "何か面白いことを始めませんか？ クイズかしりとりなら、すぐ相手になります。"
        ]
        let index = Int(Date().timeIntervalSince1970 / 60) % prompts.count
        return prompts[index]
    }
}
