# -AI / STLA

ローカルAIを核にした、日常生活のAIアシスタント／相棒プロジェクト。

## 現在の実装

### Phase 1
- SwiftUIベースの会話UI
- オフライン会話フロー
- ユーモラスなAI人格レイヤー
- Apple Foundation Modelsを利用可能な環境ではオンデバイスLLMへ接続
- 利用できない環境ではデモ用ローカルエンジンへフォールバック
- 会話履歴
- 音声出力ON/OFF
- マイク入力による音声→文字→AI応答の基本フロー

### Phase 2
- ローカル長期記憶
- 管理者認証（Face ID / 端末認証）
- アバター状態モデル
- 音声設定
- App Intents / Shortcuts

### Phase 3 追加済み
- ネットワーク状態監視（オフライン／オンライン／制限付き）
- 「ローカル優先」モード表示
- オンライン機能をローカルAIから分離する OnlineInfoProvider
- HTTPS限定のオンライン情報取得基盤
- STLAAction による操作レイヤー
- 管理者専用操作を認証状態でゲートする仕組み
- 音声入力ボタンから AssistantViewModel の状態管理を経由するよう修正
- `STLAActionRegistry` による操作の集中管理と管理者権限ゲート
- 実際に開けるXcodeプロジェクト（`STLA.xcodeproj`）と共有Schemeを追加
- アプリバージョンを0.4.0へ更新

## Apple Foundation Models

AppleのFoundation Models frameworkでは、LanguageModelSessionを使ってオンデバイスの言語モデルと会話できます。セッションは複数ターンの文脈を保持でき、ツール呼び出しにも対応しています。

STLAでは「ローカルAI」と「オンライン機能」を分離します。ネットワークがなくても基本会話・記憶・UIは動作し、オンライン情報が必要な機能だけを接続時に利用する設計です。

## 重要な設計方針

### 1. ローカル優先
通常の会話は可能な限り端末側で処理します。

### 2. オンライン機能は別レイヤー
最新情報、検索、SNSなどは OnlineInfoProvider を経由して追加します。現在はHTTPS通信の土台まで実装済みで、特定サービスへの認証情報やAPIキーをソースコードへ埋め込まない方針です。

### 3. 管理者権限
管理者専用操作は STLAAction の requiresAdministrator と STLAActionContext で分離します。

### 4. iOSの制約を守る
iOSが公開APIで許可していないシステム操作を、STLAが自由に実行できるとは扱いません。実際の操作はApp Intentsや公開APIなど、許可された経路で追加します。

### 5. 「実行したふり」をしない
STLAが実際に実行していない操作を、実行済みとしてユーザーへ報告しない設計を維持します。

## 次の実装候補

1. 本物の2Dアバター（口パク・表情・待機アニメーション）
2. STLAAction を実際のApp Intentsと接続
3. Foundation ModelsのTool Callingを利用した安全な操作選択
4. オンライン検索APIを接続
5. SNS連携
6. オフライン→オンライン同期
7. 記憶の自動整理・重要度付け
8. iPhone 17実機でのビルド・権限・音声・Foundation Models実機テスト
9. ユニットテスト／UIテスト\n\n## Phase 4 追加実装\n\n- `OpenSTLASettingsTool` を追加し、Foundation Modelsの `Tool` として登録\n- モデルが必要と判断した場合に、STLA設定画面を開くツール呼び出しを実装\n- ツール実行はiOSの公開APIに限定\n- ツールの説明で「明示的な依頼時のみ」使用するよう制約\n- Xcodeプロジェクトへ新しいToolを登録

## 開発ブランチ

現在の開発ブランチ:

dev/phase-1-local-assistant

main へ直接変更を入れず、開発ブランチで実装・確認してから統合する方針です。
