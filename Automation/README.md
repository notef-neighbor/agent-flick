# Automation

作成日: 2026-12-13

**目的:** 実機の自動テスト。テスト側はアプリを起動し、iOS の「画面を共有」シートを押すだけで、
操作そのものは iPhone が Cardputer 経由で行う。結果は iOS が報告する画面名と突き合わせる。

**準備**
- iPhone: 設定 → デベロッパ → 「UI オートメーションを有効にする」をオン。ロックを解除し、USB で Mac につなぐ。
- Cardputer の電源を入れ、iPhone とペアリング済みにしておく。
- `Config/local.env` に署名と端末の値を書く（見本: `Config/local.env.example`）。XcodeGen が必要（`brew install xcodegen`）。

**実行**

```bash
bash Scripts/device.sh build && bash Scripts/device.sh install
bash Scripts/device.sh uitest PilotUITests/testPrepareAndClickTest
bash Scripts/device.sh uitest PilotUITests/testBatteryFromSettingsRoot
bash Scripts/device.sh uitest PilotUITests/testBatteryFromDeepSettingsPage
bash Scripts/device.sh uitest PilotUITests/testPlanFromEnvironment "ADVPILOT_PLAN=ADVPILOT 1; OPEN Settings; TAP General; SEE About; END" \
    ADVPILOT_EXPECT_APP=com.apple.Preferences ADVPILOT_EXPECT_TITLE=General
```

まとめて回す時（12 項目で約 15 分。結果の一覧と、各回の記録が保存先に残る）:

```bash
bash Scripts/device-suite.sh build/suite all
```

項目: `root`（設定の最初のページから Battery）、`deep`（深いページから）、`about`（一般 → 情報 → 戻る）、`store`（App Store を開く）、
`click`（クリックテスト）、`batbtn`（ボタンからの通し）、`waitbtn`（待機と停止）、`restart`（止めてすぐ待機し直す）、
`relay`（連携サービスへの問い合わせ）、`forbid`（押さない語を含む手順の拒否）、`noapp`（無いアプリ）、
`nocheck`（最後に `SEE` の無い手順は「確認できなかった」になる）。

| ファイル | 中身 |
|---|---|
| `project.yml` | XcodeGen の定義（UI テストだけのプロジェクト。生成物は git に入れない） |
| `UITests/PilotUITests.swift` | テスト本体 |
| `UITests/TalkShortcutTests.swift` | Adv Test Pad 上の丸ボタンが (30, 500) を覆う検証機専用。`Scripts/device.sh uitest TalkShortcutTests/testColdTalk` でプロセス終了から自動共有（Adv Pilot の画面のまま聞き取る）まで、会話終了後に `testWarmTalk` で Adv Test Pad に戻してからその場の再開を確認する（`testWarmTalk` は最後に Adv Pilot を終了して共有と待機を止める。`testColdTalk` だけを回した時は「止める」を押す）。シートにはテストから触れない。端末ログの listening と route を必ず照合する。通常版は周囲の音声を Muse に送るため試験時は注意 |

テスト用に「AdvPilotUITests-Runner」というアプリが iPhone に入る。不要になったら iPhone 上で削除してよい。

## 共有ボタンの計測

開発用の Debug 版と Adv Test Pad が入った iPhone を縦にし、共有と待機を停止してから実行します。対象は現在の端末の現在の表示条件だけです。丸ボタンの位置には依存しません。

```sh
Scripts/device.sh uitest TalkShortcutTests/testMeasurePicker
# 日本語表示の例。ほかの言語でも iOS のボタン名を正確に指定する
Scripts/device.sh uitest TalkShortcutTests/testMeasurePicker 'PICKER_SHARE=画面全体を共有' 'PICKER_STOP=共有を停止'
```

英語の既定値は Share Entire Screen と Stop Sharing です。必ず画面全体の共有と共有停止のラベルを指定してください。XCTest が SpringBoard で同名のボタンが一つだけで、操作可能かつ位置が安定していることを確認します。ボタンは押さず、アプリを再起動して位置を渡します。計測で画面共有は始まりません。

端末に保存する計測値は直近の 1 件です。機種、OS とビルド、画面寸法・倍率、優先言語、文字サイズ、太字が変わると再計測が必要です。中央からずれたボタン、極端に上下に寄ったボタン、高さ 44 pt 未満のボタンは登録できません。共有後の停止ボタンが端末内の文字認識で読めない場合や、シート下の余白が不確かな場合は手で閉じてください。ポインタ調整は別に必要です。
