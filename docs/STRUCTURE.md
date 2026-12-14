# フォルダ構成

作成日: 2026-12-13

| 場所 | 中身 |
|---|---|
| `AdvPilot.xcodeproj` | Xcode のプロジェクト。`Sources/` をフォルダごと取り込むので、ファイルを足しても編集は不要 |
| `Config/` | `Info.plist`、画面収録の entitlement、接続先などのビルド設定（`AdvPilot.xcconfig`。本物の値は git に入れない `AdvPilot.local.xcconfig` に書く）、開発用の的アプリの `TestPad-Info.plist`、実機用の値の見本（`local.env.example`） |
| `Sources/Core/` | 画面にも Bluetooth にも依存しない判定ロジック。Mac 上でテストできる |
| `Sources/Device/` | Cardputer との BLE、画面の取得と読み取り、連携サービスとの通信 |
| `Sources/App/` | 画面（SwiftUI）と、準備・待機・実行をまとめる `PilotSession` |
| `WidgetExtension/` | 「話しかける」をほかのアプリの上で使った時のライブアクティビティ（ウィジェット拡張） |
| `Tests/` | `Sources/Core` の単体テスト（1 ファイル = 1 実行ファイル）。`Tests/Support/` は共通の道具 |
| `Automation/` | 実機の自動テスト（XCUITest）。プロジェクトは XcodeGen の `project.yml` から作る |
| `Scripts/` | `test.sh`（Mac 上のテスト）、`device.sh`（実機のビルド・インストール・自動テスト）、`device-suite.sh`（実機テストをまとめて回す）、`check-project.py` |
| `docs/` | 仕様と手引き（AI 向けの手順の書き方、基板との通信、連携サービスとのやり取り） |
| `Firmware/` | Cardputer 用の Muse 統合ファームの骨組みと設計メモ（未書き込み・未検証。書き込みは持ち主の OK の後） |
| `Firmware/advpilot-fw/patches/` | Muse Gadget SDK に当てる小さな変更（スタックチャンの顔全体を話すボタンにする、など）。`build-stackchan.sh` が自動で当てる |
| `Firmware/advpilot-fw/components/advpilot_tts/` | Muse の返事（文字）をスタックチャンの中で日本語の声にする（sanoTTS-jp。`fetch-sanotts.sh` で取得、重みは git に入れない） |
| `README.md` / `HANDOFF.md` | 使い方 / 開発の引き継ぎ |
| `LICENSE` / `NOTICE` / `THIRD_PARTY_NOTICES.md` | ライセンス（Apache-2.0 の原文）/ 著作権と元にしたコードの表記 / 第三者のソフトウェアの一覧と MIT の全文 |
| `SECURITY.md` | 脆弱性の報告の窓口と既知のリスク |
