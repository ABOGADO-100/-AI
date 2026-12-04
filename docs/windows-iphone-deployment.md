# Windows + iPhone で進める STLA の配信準備

## 方針

手元にMacがないため、WindowsからGitHubへ変更を送信し、GitHub ActionsのmacOS 26クラウドランナーでiOS向けビルドを検証する。実機へのベータ配信は、Apple Developer Programの正規アカウントと署名設定を準備した後、TestFlightで行う。

## 現在追加した自動ビルド

ワークフロー: `.github/workflows/ios-build.yml`

- `dev/phase-1-local-assistant` へのpushで実行
- `main` 向けPull Requestでも実行
- 手動実行にも対応
- GitHub-hosted macOS 26上でXcodeのバージョンを確認
- `STLA.xcodeproj` の共有Scheme `STLA` を使ってiOSデバイス向けにビルド
- 署名は無効化し、まずSwift/Xcodeのコンパイル検証を行う
- ビルドログを7日間のActions artifactとして保存

この段階のビルドは**署名されていない検証用**であり、iPhoneへインストールしたりTestFlightへ配信したりはできない。ビルド成功はコンパイル成功を示すだけで、実機のマイク・位置情報・音声・AI動作の確認を意味しない。

## Windowsからの確認手順

1. GitHubでこのリポジトリを開く。
2. ブランチを `dev/phase-1-local-assistant` に切り替える。
3. 上部の **Actions** を開く。
4. **STLA iOS Build** を選び、最新の実行結果を確認する。
5. 失敗した場合は実行結果のログを確認し、エラー内容を開発側で修正する。

ワークフローは新しいコミットをpushすると自動実行される。手動実行する場合は、Actions画面でワークフローを選び、Run workflowを使用する。

## TestFlight配信へ進むための準備

### 1. Apple Developer Program

- 登録には、2ファクタ認証が有効なApple Accountと、居住地域の法的な成人年齢に達していることが必要。
- 未成年の開発者は、保護者など成人の方にアカウント所有者・契約管理者を担ってもらう。
- Appleの契約、本人確認、支払い情報はアカウント所有者本人が管理する。
- パスワード、確認コード、証明書、秘密鍵をチャットやソースコードへ貼り付けない。

### 2. App Store Connect

成人のアカウント所有者がApp Store Connectにアプリレコードを作成する。既存プロジェクトのBundle Identifierは `com.stla.ai`。このIDが利用可能か確認し、登録後はプロジェクト側と一致させる。

### 3. 署名とアップロード

TestFlightへ送るには、アプリ識別子を含むプロビジョニングと有効な署名が必要。後続段階でGitHub ActionsのmacOSランナーに署名・アーカイブ・アップロード処理を追加する。証明書やApp Store Connect APIキーはGitHub Actions Secrets等の保護された保管場所だけに置き、リポジトリには含めない。

### 4. iPhoneでテスト

App Store Connectへアップロードして処理が完了したら、TestFlightから招待を受けてインストールする。ベータ版はビルドごとに更新してテストできる。TestFlightのビルドは最大90日間利用できる。

## 現在の制約

- Xcode Cloudは初期設定時にXcode上でプロジェクトを設定する必要があるため、Macを持たない現在の構成では、まずGitHub Actionsをビルド基盤として採用する。
- GitHub Actionsの署名なしビルドだけではTestFlight配信はできない。
- TestFlight配信にはApple Developer Program、App Store Connectのアプリレコード、署名設定が必要。
- 実機テストはTestFlight版をiPhoneへインストールした後に行う。
