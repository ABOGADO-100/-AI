# -AI / STLA

ローカルAIを核にした、日常生活のAIアシスタント／相棒プロジェクト。

## Phase 1 実装済み

- SwiftUIベースの会話UI
- オフライン会話フロー
- ユーモラスなAI人格レイヤー
- Apple Foundation Modelsを利用可能な環境ではオンデバイスLLMへ接続
- 利用できない環境ではデモ用ローカルエンジンへフォールバック
- 会話履歴
- 音声出力ON/OFF
- マイク入力による音声→文字→AI応答の基本フロー

## Apple Foundation Models

AppleのFoundation Models frameworkでは、LanguageModelSessionを使ってオンデバイスの言語モデルと会話できます。セッションは会話状態を保持できるため、STLAの相棒としての多ターン会話へ発展させられます。

## 次の実装

1. STLAの長期記憶・短期記憶
2. ユーモア人格の強化
3. アバター
4. Face IDによる管理者認証
5. iOS公開API / App Intents / Shortcutsによる端末操作支援
6. オンライン検索と最新情報取得
7. SNS連携
8. 電源OFF中のクラウド待機・再接続同期
