# AgentFlick（旧 Adv Pilot）開発引き継ぎ

更新: 2026-12-13 JST（branch `muse-universal` / GitHub 公開準備版）

## 目的

iPhone 上の **AgentFlick**（内部アプリ名 `Adv Pilot`）が自分の画面を取得し、外付け Bluetooth マウス／キーボード（Cardputer ADV などの ESP32-S3）経由で **任意の iPhone アプリ（LINE・メモ・Safari・設定など）を AI エージェント（まずは Muse）から操作** する。
最終形は現在の「iPhone 直接接続（Muse ↔ AgentFlick ↔ BLE HID）」を維持しつつ、**Cardputer に話しかけても iPhone が動き、文字入力もカスタムキーボード拡張でアプリ切替ゼロ**にすること。

## 現在どこまで実機で動いているか（iPhone 14 / iOS 27.2.1）

すべて実機で確認済み：

1. **Pure Swift Muse ガジェット実装（[MuseNoise.swift](Sources/Core/MuseNoise.swift), [MusePairing.swift](Sources/Core/MusePairing.swift), [MuseBridge.swift](Sources/Device/MuseBridge.swift)）：**
   - `Noise_XX_25519_AESGCM_SHA256` ＋ Protobuf ServiceFrame ＋ `POST /api/gadget/control` ＋ `link.register` / `link.invoke` / `link.result` ＋ `POST /fs/upload` を Pure Swift で実装。
   - Muse Gadget SDK に含まれるテストベクター（Community Pairing v5 / VM 選択）＋ Python 相互運用テスト合格。
   - 実機 `testCheckMuse` で本番 Muse VM へ直接接続（`Muse に接続済み（指示待ち）`）を確認済み。
2. **ワンタイム BLE ペアリング（[Scripts/muse-pair.swift](Scripts/muse-pair.swift), [Scripts/muse-pair.sh](Scripts/muse-pair.sh)）：**
   - Muse Gadget SDK の PR #702（未マージ）と同じ形（macOS 31 バイト上限対応のショート名 `MG-mac` ＋セットアップ Service UUID 同時広告）。
   - Android（Pixel Fold）の Muse アプリで暗号化ペアリング完了 → `Scripts/device.sh muse-stage` で iPhone Keychain へ自動取り込み確認済み。
   - ※同一 iCloud の iPhone ⇔ Mac 間は Apple の隠し `CloudPaired` LTK 不一致で 0.7 秒切断されることがある（別端末の Muse アプリから追加すれば通る）。
3. **汎用操作コントローラ（[PhoneController.swift](Sources/App/PhoneController.swift)）：**
   - 送信・確定などのハードコード安全ブロックを撤廃（AI とユーザー判断に委ねる設計）。
   - `phone.screen` / `camera.capture` / `phone.tap` / `phone.type` / `phone.swipe` / `phone.open` / `phone.key` / `phone.home` / `phone.back` / `phone.run` / `device.health` / `device.guide` を提供。
   - 実機で Muse からメモを開き、空白・漢字・絵文字を含む **`Adv Pilotから日本語入力テストです🍊`** の入力＆画面画像での確認まで成功（`clipboard_hop`, `pasteboard_changed: true`, `returned_to_app: true`, `allowed_paste: true`, `committed: true`）。
4. **画面共有の扱い（[ScreenFeed.swift](Sources/Device/ScreenFeed.swift)）：**
   - 動画保存・常時送信なし（最新フレーム 1 枚のみメモリ保持、呼ばれた瞬間だけ JPEG 1 枚＋OCR 送信）。
   - iOS 27.2 SDK で有効な SDR 固定（`captureDynamicRange = .SDR`）＋ 768px 統一で軽量化。
5. **単体テスト（`bash Scripts/test.sh`）：**
   - 全 9 スイート・1,596 チェック＋ iOS 27.2 SDK `-typecheck` すべて PASS。

## 実装済み・実機反映待ち（ビルド・テスト合格済み）

1. **アプリ切替ゼロの文字入力（カスタムキーボード拡張 `AgentFlickKeyboard.appex`）：**
   - [KeyboardBridgeIPC.swift](Sources/Core/KeyboardBridgeIPC.swift) / [KeyboardBridgeServer.swift](Sources/Device/KeyboardBridgeServer.swift) / [KeyboardViewController.swift](KeyboardExtension/KeyboardViewController.swift) / [PhoneController.swift](Sources/App/PhoneController.swift) を実装。
   - 既存のワイルドカード開発プロファイル（App Group 不要）で署名できるよう、ローカルループバック限定 HTTP (`127.0.0.1:47821`) を採用（15 秒 TTL・ID 単位の重複防止・待機中のみ起動）。
   - `phone.type` は自動で `keyboard_ext` を試し、未有効またはパスワード欄の場合はシームレスに `clipboard_hop` へフォールバック。
   - `AdvLink.swift` も `CardputerAdv` に加え `MuseGadget` / `StackChan` 広告名を受理するよう更新済み。
2. **M5Stack スタックチャン（CoreS3 Edition）Muse ガジェット＋BLE HID 統合ファーム（[Firmware/advpilot-fw](Firmware/advpilot-fw/README.md)）：**
   - [sdkconfig.advpilot-stackchan](Firmware/advpilot-fw/sdkconfig.advpilot-stackchan) / [build-stackchan.sh](Firmware/advpilot-fw/build-stackchan.sh) / [guide/advpilot.md](Firmware/advpilot-fw/guide/advpilot.md) を整備し、16 MB Flash / 8 MB PSRAM 構成（パン・チルトサーボ、12 個の RGB LED、デュアルマイク、スピーカー、タッチ画面、バッテリー％、BLE HID マウス／キーボード、AdvLink）で ESP-IDF v6.0.3 ビルド成功（Flash 2.30 MB / 44% 空き、内部 DIRAM 49.3% 使用）。
   - 送信・確定などの強制確認停止（`ADVP_JOB_WAITING_CONFIRM`）と未実装の `advp_armed()` ゲートを撤廃（`CONFIG_ADVPILOT_REQUIRE_ARM=n`）。
   - **書き込み前は必ずスタックチャン現行フラッシュの 16 MB フルバックアップを取得し、本人の明示許可を得てから書き込む。**
3. **アプリ表示名・UI 名称の `AgentFlick` 統一：**
   - `Config/Info.plist`・`MainView.swift`・`PhoneController.swift`（Spotlight 名 `["AgentFlick", "Adv Pilot"]`）・`PilotUITests.swift` をそろえて更新する（既存 Keychain 維持のため Bundle ID は維持または環境変数指定）。

## 配布物・GitHub に含めないもの

`Config/local.env`、`Config/muse-pairing.json`、SDK トークン（`mgst_…`）、署名証明書・プロビジョニングプロファイル、Cardputer 実機バックアップ、ビルド済みバイナリ。
