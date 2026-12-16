> **移りました / Moved:** このリポジトリは **MuseDive for iPhone** として [notef-neighbor/musedive-iphone](https://github.com/notef-neighbor/musedive-iphone) に移りました。今後の更新はそちらで行います。ここは読み取り専用で残します。
> This project now lives at [notef-neighbor/musedive-iphone](https://github.com/notef-neighbor/musedive-iphone). This repository is archived.

# AgentFlick

**Let your own AI agent (Muse, etc.) visually see and physically operate any app on your iPhone — with no Mac at runtime and no jailbreak.**

iPhone 上の **AgentFlick**（内部プロジェクト名 `Adv Pilot`）が自分の画面を見て、ペアリングした小型 BLE HID ハードウェア（M5Stack Cardputer ADV などの ESP32-S3）経由で **自分自身の iPhone 上の任意のアプリ（LINE、メモ、Safari、設定など）を物理的に操作** できるオープンソース iOS アプリです。

![AgentFlick Architecture](docs/architecture.svg)

---

## 仕組み（Mac 不要・脱獄不要）

1. **① 見る：** iPhone 上のアプリが **Muse ガジェット（Pure Swift `Noise_XX_25519_AESGCM_SHA256`）** として直接 Wi-Fi／5G 経由であなたの Muse VM に暗号化接続します。AI から呼ばれた瞬間だけ、`ScreenCaptureKit` から最新フレーム 1 枚（JPEG）＋ Vision OCR 座標を取り出して返します（動画の保存・常時配信は一切しません）。
2. **② 決める：** AI エージェント（Muse など）が画像と文字座標を見て、次に押す `(x, y)` 座標や入力したい日本語・絵文字を決めてコマンドを送ります。
3. **③ 触る：** アプリが BLE 経由で外付け Bluetooth マウス＆キーボード（Cardputer ADV などの ESP32-S3）へ命令を送り、iPhone が物理入力として任意のアプリを操作します。**Cardputer 側には画面データも AI 情報も一切通りません。**

> **実機確認済み（iPhone 14 / iOS 27.2.1）：**
> - Muse 本番環境への Noise XX 直接接続・ツール登録（`phone.screen`, `camera.capture`, `phone.tap`, `phone.type`, `phone.swipe`, `phone.open`, `phone.key`, `phone.home`, `phone.back`, `phone.run`, `device.health`）
> - メモ・設定・App Store 等の実アプリ操作、および空白・漢字・絵文字（例：`Adv Pilotから日本語入力テストです🍊`）を含む日本語入力

---

## 提供している AI ツール一覧（Muse ガジェットコマンド）

| コマンド | 役割 |
|---|---|
| `phone.screen` | 画面の論理サイズ、全 OCR テキスト＋座標、JPEG 静止画（＋VM へのアップロード）を返す |
| `camera.capture` | Muse Gadget SDK のカメラと同じ形式（`jpeg-base64`）で画面 JPEG を返す |
| `phone.tap` | 任意の論理座標 `(x, y)` または画面ラベルをタップ（ダブルタップ・長押し対応、視覚クローズドループ補正） |
| `phone.type` | 英数字・日本語・漢字・空白・絵文字・改行を入力（純 ASCII は BLE HID 直接入力、日本語／絵文字／改行はアプリ切替ゼロの `AgentFlick` カスタムキーボード拡張で直接流し込み、未有効時は `clipboard_hop` へ自動フォールバック） |
| `phone.swipe` | 方向指定（`up`/`down`/`left`/`right`）または任意座標のドラッグ／スクロール |
| `phone.open` | Spotlight 経由で任意の iPhone アプリを起動 |
| `phone.key` | 物理キーボードのショートカット送信（`enter`, `backspace`, `cmd+v`, `ctrl+space` 等） |
| `phone.home` / `phone.back` | ホーム画面へ戻る／左端スワイプで 1 画面戻る |
| `phone.run` | 複数ステップの `ADVPILOT 1` プラン実行 |
| `device.health` / `device.guide` | 接続・キャリブレーション状態の報告／AI 向け操作ガイド返却 |

---

## 必要なもの

- **iPhone**（iOS 27 以降・確認機: iPhone 14 / iOS 27.2.1）
- **BLE HID ブリッジ基板**（M5Stack Cardputer ADV などの ESP32-S3、Manina BLE HID 互換ファーム導入＆iPhone と Bluetooth ペアリング済み）
- **Muse アカウント ＆ SDK トークン**（[gadgets.muse.ai](https://gadgets.muse.ai/settings/sdk-tokens) で `mgst_...` を発行。トークンは各自で取り、[Gadget SDK Terms](https://gadgets.muse.ai/sdk-terms) の範囲〈個人・非商用など〉で使ってください）
- **Mac + Xcode**（初回ビルド・転送・ワンタイム BLE ペアリング用。運用時は不要）

---

## iPhone 側の初期設定

| 設定 | 値 | 理由 |
|---|---|---|
| アクセシビリティ → タッチ → AssistiveTouch | オン | Bluetooth マウスのポインタ表示 |
| Bluetooth | BLE HID 基板（`CardputerAdv …`）接続済み | マウス・キーボードとして操作 |
| AssistiveTouch → 滞留コントロール | オフ | 誤タップ防止 |
| 画面の向き | 縦向き | 現在は縦向き対応 |
| 自動ロック | 長め（またはなし） | 待機中のロックによる共有停止を防ぐ |
| （推奨）設定 → 一般 → キーボード → 新しいキーボードを追加 | `AgentFlick` を追加し「フルアクセスを許可」をオン | 日本語・絵文字をアプリ切替ゼロで直接入力 |
| （任意）各アプリ → ほかの App からペースト | 許可 | `clipboard_hop` フォールバック時の確認バナーを省略 |

---

## クイックスタート

### 1. ビルド＆iPhone へインストール
`Config/local.env.example` を `Config/local.env` にコピーして自分の Team ID / Device UDID（必要なら Bundle ID）を設定します（`Config/local.env` は `.gitignore` 済み）：

```bash
cp Config/local.env.example Config/local.env
bash Scripts/device.sh build && bash Scripts/device.sh install
```

### 2. 初回の Muse ペアリング（1 回だけ）
iOS では同一端末内の 2 アプリ間で BLE ペアリングできないため、初回のみ Mac（または別端末）の BLE で `mgst_...` トークンを使ってペアリング鍵を取得し、iPhone のキーチェーンへ取り込みます：

```bash
# 1) Mac から一時的に BLE アドバタイズ（Muse Gadget SDK の PR #702〈未マージ〉と同じ名前 MG-mac）
bash Scripts/muse-pair.sh --token-file /path/to/sdk-token --out Config/muse-pairing.json
#    → 別スマホ（Android 等）または Muse アプリの
#      Settings > Devices > Developer mode > Allow community devices > + > MG-mac で追加

# 2) 取得した鍵（0600, .gitignore 済み）を iPhone へ配置（次回起動時に Keychain へ自動取り込み＆キャッシュ削除）
bash Scripts/device.sh muse-stage Config/muse-pairing.json
```

> **注意（macOS と同一 iCloud の iPhone 間の BLE 干渉）：** iPhone と Mac 間に Apple の隠し CloudPaired 鍵が残っている場合、iPhone の Muse アプリからの BLE 接続が 0.7 秒で切れることがあります。別端末（Android 等）の Muse アプリから `MG-mac` を追加するとそのまま通ります。

### 3. 実行（以降は Mac 不要！）
1. BLE HID 基板の電源を入れる
2. iPhone でアプリを開き **「準備して待機する」** をタップ → **「画面全体を共有」** を選択してシートを閉じる
3. 数秒でポインタ調整が終わり、**Muse が緑（`Muse に接続済み（指示待ち）`）** になる
4. 任意の端末の **Muse** から「iPhone でメモを開いて『こんにちは🍊』と書いて」「LINE を開いて…」と話しかける！

### 4. iPhone だけで、ボタン 1 つで話しかける
Muse 連携とマイクの許可を済ませ、Adv Pilot のライブアクティビティをオンにします。
ショートカット「話しかける」には **「Adv Pilot に話しかける」** だけを入れます。
このアクションには「実行時に開く」（Open When Run）のスイッチがありません。「もし」（If）や「App を開く」（Open App）も不要です。
以前からこのアクションだけを登録している場合は、そのまま使えます。
設定 → アクセシビリティ → タッチ → AssistiveTouch → シングルタップに「話しかける」を割り当てます。

1. 操作したいアプリで丸ボタンを押します。共有とポインタ調整が有効ならそのまま手順 2 へ。共有停止中は Adv Pilot が自動で開きます。「準備して待機する」は不要です。
   - 丸ボタンからの起動時は、保存済みの調整がなければ確認シートを開く前にアプリ内でポインタを調整します。縦向きで Cardputer がつながり、共有ボタンの位置が確認済みなら、自動で共有を開始します。英語表示の iPhone 14（iOS 27.2.1、390 × 844 pt、標準文字サイズ、太字オフ）は位置を登録済みです。合図まで画面に触れずに待ちます。
   - 未登録の表示条件では、会話画面とライブアクティビティの案内に従い、初回は **Share Entire Screen（画面全体を共有）** を手でタップします。シートを閉じるまで待ってください。許可後に **Stop Sharing（共有を停止）** を端末内で異なる2フレームから同じ位置に認識できれば、その位置を記録します。次回から同じ機種・OS ビルド・画面寸法と倍率・優先言語・文字サイズ・太字設定で使えます。表示条件ごとに保存するので、以前の設定に戻した場合も使えます。
   - 自動登録は英語・日本語の停止表示が対象です。認識が不安定な場合や位置が範囲外なら次回も手動です。記録した位置で押しても共有が始まらなければ、その位置は消して次の手動許可で記録し直します。許可前後の位置の一致を実機で確認したのは上記の iPhone 14 の条件のみです。開発用 Mac から[許可ボタンを直接計測](Automation/README.md#共有ボタンの計測)することもできます。画面サイズを変えた場合はポインタも再調整します。
   - 共有前はアプリからシートの文字や位置を取得できません。選択待ちと非アクティブへの遷移を確認して登録位置を 1 回押します。割り込みやレイアウト変更による誤操作の可能性があります。
   - 手で共有した場合も、停止ボタンを端末内で認識できればシートを閉じます。**Stop Sharing（共有を停止）** が残ればシートの外をタップします。
   - この最初の 1 回は、元のアプリへ戻らず Adv Pilot の画面のまま聞き取ります（ホーム画面から押した時は、下端のスワイプではホームへ戻れないため）。「〇〇を開いて」のように頼めば Muse がそこから操作します。
2. 開始音のあと **「話してください」** が出たら話します。話し終わると自動送信します。途中でも、もう一度押すとそこで送信します。
3. 終了音のあと「送信中」、聞き取り結果が届くと「考えています」、返事が届くと「答えています」に変わり、日本語で読み上げます。準備中・送信中・「考えています」・「答えています」の時に押すと会話を止めます。送信済みの指示は取り消せません。
4. 読み上げ後も共有と待機が続きます。共有停止中に押して自動で共有を始めた時も、途中で失敗した時も同じです。次からは丸ボタンでその場で話せます。共有を終えるには Adv Pilot の「止める」を押します。

手動での共有を待っているときも、丸ボタンをもう一度押すと準備を中止します。ポインタ調整やシート操作のために Cardputer が入力を送っている間だけ、誤作動を避けるため丸ボタンの押下を無視します。確認画面が開かない場合は約 1 秒でお知らせします。

待機中に Cardputer が切れても、共有表示は続きます。実行中の手順と未実行の基板の指示を止め、再接続後は新しい指示を待ちます。共有を終えるには「止める」を押してください。設定した待機時間と iOS 側の共有停止は引き続き有効です。

ホームやほかのアプリでは聞き取り開始時と、会話ができなかった時にバナーを出します。
Muse が画面を操作している間は、その操作のタップで丸ボタンが反応しても新しい会話を始めません。
音・振動・バナーは iOS の設定や集中モードに左右されます。ロック画面と Dynamic Island でも状態を確認できます。
ライブアクティビティが開始できないときは裏で録音しません。Adv Pilot 内の「話しかける」も使えます。
声は Muse にだけ送り、iPhone にも保存しません。

### 5. 浮かぶ Agent（Agent フリック専用の常駐ボタン）
アプリの **「アバターを出す」** を押します。準備（BLE HID 基板・画面共有・ポインタ）が済むと、Agent の顔が
**ピクチャ・イン・ピクチャの小窓** になり、ホーム画面やほかのアプリの上に残ります
（iOS では、ほかのアプリの上に出せるのはこの小窓だけです。AssistiveTouch のボタンはアプリから変えられません）。
- ショートカット **「Adv Pilot のアバターを出す」** を AssistiveTouch のボタンに割り当てられます。小窓が出ていない時は Adv Pilot を開いて表示し、表示中は今の画面のまま ▶／⏸ と同じ操作ができます。
- 小窓をタップして **▶** で話しかけ、**⏸** で送ります（話し終われば自動でも送ります）。答えている間の ⏸ は「止める」です
- 顔の色と動きが今の状態です: 青緑 = 待機、緑の輪 = 聞いています（声の大きさ）、橙の弧 = 考え中、青 = 答えています
- 小窓は画面の端へ寄せると隠れます。Agent のポインタが小窓に重なると押せないため、端へ寄せておくのがおすすめです
- 小窓には決まった短い言葉だけを出します（返事の文字を出すと、画面を読む Adv Pilot がそれをボタンと読み違えるため）
- ポインタを探して動かしている間は、小窓の絵を止めます（動く絵があると、画面の見比べでポインタを見失うため）
- 出している間はマイクが開いたままです（画面上部のオレンジの点）。✕ で閉じるとマイクも閉じます

AssistiveTouch はマウスのポインタに必要です（iPhone では AssistiveTouch がオンの時だけマウスが動きます）。
ショートカットのオートメーション「Bluetooth 機器がつながったら AssistiveTouch をオン」を作っておくと、つなぐたびに自動でオンになります。

---

## テスト

Mac 上での構文・型検査（iOS SDK `-typecheck`）＋ `Sources/Core` 単体テスト（15 スイート・1,800 以上のチェック）：

```bash
bash Scripts/test.sh
```

実機 UI テスト（iPhone を USB 接続した状態）：

```bash
bash Scripts/device.sh uitest PilotUITests/testCheckMuse
bash Scripts/device.sh uitest PilotUITests/testPrepareAndClickTest
```

---

## ロードマップ

- [x] **カスタム iOS キーボード拡張（`AgentFlickKeyboard`・アプリ切替ゼロ入力）：** 自動入力の瞬間だけ `Ctrl+Space` で一瞬キーボードを切り替えて日本語・空白・絵文字・改行を `textDocumentProxy.insertText` で直接流し込み、直後に `advanceToNextInputMode()` で元のフリックキーボードへ自動復帰（未有効時は `clipboard_hop` へ自動フォールバック）
- [x] **M5Stack スタックチャン（CoreS3 Edition）Muse ガジェット＋BLE HID 統合ファームウェア（[Firmware/advpilot-fw](Firmware/advpilot-fw/README.md)）：** 16 MB Flash / 8 MB PSRAM を活かし、スタックチャンの顔・声・首振りサーボ・RGB LED・バッテリー表示と iPhone 用 BLE HID マウス／キーボードを 1 台に統合（ESP-IDF v6.0.3 ビルド済み、実機書き込み待ち）
- [ ] **実機検証（iPhone でのカスタムキーボード拡張＆スタックチャン実機書き込み）**
- [ ] **小型 ESP32-S3（XIAO / AtomS3）対応ドキュメント整備**
- [ ] **アプリ内部名称・UI の `AgentFlick` 統一**

---

## 安全とセキュリティ

使う前に知っておいてほしい既知のリスクです。報告の窓口は [SECURITY.md](SECURITY.md)。

- **待機中は、AI がいつでも iPhone を操作します。** 待機（既定は「止めるまで」）の間は、話しかけていない時でも、Muse（ほかの端末の Muse アプリやスタックチャンを含む）・連携サービス・Cardputer からの指示で画面を読み、操作します。使わない時は「止める」で待機を終え、要らない経路はアプリの「Muse からの指示を受ける」「連携サービスからの指示を受ける」「Cardputer からの指示を受ける」をオフにしてください。
- **送信・支払い・削除も断りません。** 今のアプリには、これらの操作を断る仕組みがありません（`Sources/Core/PilotPlan.swift` の `SafetyPolicy` の一覧は空）。AI の操作を止めるには、Adv Pilot を開いて「止める」を押してください。丸ボタンで止まるのは会話（聞き取り・読み上げ）だけで、AI への指示による操作は続きます。
- **画面の文字が AI への指示として働くことがあります（プロンプトインジェクション）。** Web ページやメッセージの文を、AI が指示と取り違えるおそれがあります。
- **Muse のクラウドへ送られるもの:** AI に頼まれた時の画面の静止画（JPEG）と読み取った文字、操作のたびに操作後の画面の文字、話しかけた声。画面の静止画は Muse の VM に `gadget-data/iphone-screen.jpg` として保存され、次に撮るまで残ります。スタックチャン版のファームでは、本体のカメラの画像も AI の命令で送られます（撮る時の合図はありません）。
- **キーボード連携に認証がありません:** アプリとキーボード拡張は iPhone の中の `127.0.0.1:47821` でやり取りします。待機中は、同じ iPhone のほかのアプリが、AI がこれから入力する文字を読み取ったり横取りしたりできます。待機していない時に AgentFlick キーボードを出すと、同じ番号で待ち受けるほかのアプリの文字が入力されるおそれがあります。
- **基板の登録とつなぎ先:** advpilot-fw は、まだ電話が登録されていない時、最初にペアリングした電話を「操作してよい電話」として登録します。Manina 版のファームは、電源を入れてから 3 分間はどの電話でもペアリングして操作の送り先になれます。アプリは、Adv 用のサービスを出している基板（名前が合うもの、または名前が無いもの）のうち、探し直すたびに最初に見つけた 1 台につなぎます。周りに他人の基板がある所で、電源を入れたりつなぎ直したりしないでください。
- **クリップボード:** 日本語などをクリップボード経由で入力した時、打った文字がクリップボードに残ります。
- **USB シリアル:** Manina 版のファームでは、打った文字が Cardputer の USB シリアルにも出ます。秘密の文字は打たせないでください。
- **画面共有の許可の自動操作:** 共有の確認画面の許可を Cardputer で押す機能は、自分の端末で、自分で始めた時のためのものです。
- **秘密の扱い:** 秘密鍵やトークン（`Config/local.env`、`Config/muse-pairing.json`）はコミットしないでください。

---

## クレジット・免責事項

- **ライセンス:** Apache License 2.0（[LICENSE](LICENSE)）。著作権と第三者の表記は [NOTICE](NOTICE) と [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
- **元にしたコード・互換プロトコル:**
  - Meta Platforms, Inc. [Muse Gadget SDK](https://github.com/facebookincubator/muse-gadget-sdk)（Apache-2.0）— Community Pairing v5・Noise XX・Link Control の Python 実装を Swift に移植（`Sources/Core/MusePairing.swift`・`MuseNoise.swift`、`Sources/Device/MuseBridge.swift`、`Scripts/muse-pair.swift`）。テストベクター、ファームのパーティション表、SDK へのパッチも SDK 由来です
  - Based on ESP32 iPhone Agent by Henry Yuan — [esp32-iphone-agent](https://github.com/onehumanbeing/esp32-iphone-agent)（MIT License）。画面共有の受け口の一部（`Sources/Device/ScreenFeed.swift`）を移植し、BLE HID ブリッジの通信の約束と iOS のジェスチャー操作の手法を参考にしています
  - Apple ScreenCaptureKit / Vision Framework
- **非公式プロジェクト:** 本プロジェクトは Meta Platforms, Inc.、Apple Inc.、M5Stack、Stack-chan の作者（[stack-chan/stack-chan](https://github.com/stack-chan/stack-chan)）とは無関係の、独立したコミュニティ製オープンソースプロジェクトで、承認も受けていません。「Muse」「iPhone」「Cardputer」「M5Stack」「Stack-chan」等は各社・各作者の商標です。
- **ファームのバイナリは配布しません。** 各自がソースからビルドしてください（理由は [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)）。
