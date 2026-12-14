# Firmware/advpilot-fw（骨組み）

作成日: 2026-12-13

**目的:** Muse Gadget SDK（Meta、Apache-2.0）を囲む形で、「Muse ガジェット ＋ iPhone 用の Bluetooth マウス・キーボード ＋
Adv Pilot アプリが今話しているコマンド回線」を 1 つのファームにできることを確かめた骨組み。SDK のソースは複製して
いない。**ビルドが通ることだけを確かめてあり、一度も実機で動かしていない。**

設計・根拠・立ち上げの順番・持ち主に決めてもらうことは [DESIGN.md](DESIGN.md)（冒頭に日本語の要約）。
DESIGN.md に出てくる `…/scratchpad/…` は調査時の一時領域で、もう無いものとして扱う（SDK と ESP-IDF は取り直す）。

## 中身

| 場所 | 中身 |
|---|---|
| `CMakeLists.txt` | SDK（`MUSE_SDK` = `muse-gadget-sdk/esp32`）を囲み、独自コマンドの拡張を指定する |
| `sdkconfig.advpilot` | 共通の設定（通信の橋渡しを有効に、結合情報、ホストスタック、ガジェットの手引き） |
| `sdkconfig.advpilot-stackchan` | **M5Stack スタックチャン（CoreS3 Edition / 16 MB Flash + 8 MB PSRAM）** 用オーバーレイ（推奨） |
| `build-stackchan.sh` | スタックチャン向けのビルド・16 MB フルバックアップ・書き込み・`mgst_` SDK トークン投入ヘルパー |
| `partitions_muse.csv` | 16 MB フラッシュ用パーティション表（スタックチャン / CoreS3 用） |
| `sdkconfig.advpilot-lowmem` | Cardputer ADV Wi-Fi 版の省メモリ実験（Bluetooth コントローラをフラッシュから実行、プールを小さく） |
| `sdkconfig.advpilot-ble` | Bluetooth 専用版（Wi-Fi を使わず、iPhone の Muse アプリが中継する） |
| `sdkconfig.advpilot-mode3` | Muse に `hid.*`（ポインタとキーの直接操作）も見せる版。アプリ無しの使い方（モード 3）用 |
| `guide/advpilot.md` | Muse に渡すガジェットの手引き（`device.guide`。4096 バイトまで） |
| `components/advpilot_bridge/advp_plan.c` | 手順の書式の検査と 1 行への正規化（Mac 上のテストあり） |
| `components/advpilot_bridge/advp_jobs.c` | 指示の台帳（確認、アプリへの通知、待ち、期限切れ） |
| `components/advpilot_bridge/advp_ble.c` | GATT（コマンド回線 ＋ HID over GATT）、信頼する相手、SDK への登録 |
| `components/advpilot_bridge/advp_cmd.c` | HID の実行役（アプリ向けの命令一式と、Muse 向けの限られた命令） |
| `components/advpilot_bridge/integration/` | Muse から呼ぶ `iphone.*` / `hid.*` コマンドの登録と受け口 |
| `host-tests/test_plan.c` | 手順の検査のテスト 30 件 |
| `partitions_muse_8mb.csv` | SDK の同名ファイルの写し |
| `inspect_flash.py` | フラッシュのイメージの配置（名前と大きさだけ）を表示する |

## ビルド（ここから書き込みはしない）

SDK は `facebookincubator/muse-gadget-sdk` の commit `6a1630e`、ESP-IDF は v6.0.3。開発用の署名鍵
`dev_signing_key.pem` は SDK の `esp32/` にある物をこのフォルダへ写して使う（リポジトリには入れない）。

```sh
export MUSE_SDK=<...>/muse-gadget-sdk/esp32
. <esp-idf v6.0.3>/export.sh
idf.py -B build-wifi -DIDF_TARGET=esp32s3 -DMUSE_SDK="$MUSE_SDK" -DSDKCONFIG=build-wifi/sdkconfig \
  -DSDKCONFIG_DEFAULTS="$MUSE_SDK/sdkconfig.defaults;$MUSE_SDK/devices/sdkconfig.muse;$MUSE_SDK/devices/sdkconfig.muse-m5stack-cardputer-adv;$PWD/sdkconfig.advpilot" build
```

ほかの版は末尾に `;$PWD/sdkconfig.advpilot-lowmem` または `;$PWD/sdkconfig.advpilot-ble` を足す（ビルド先は版ごとに分ける）。
版を切り替える時は `managed_components/` と `dependencies.lock` を消す。

手順の検査のテスト（Mac 上）:

```sh
cc -fsanitize=address,undefined -Icomponents/advpilot_bridge/include -o /tmp/test_plan \
  host-tests/test_plan.c components/advpilot_bridge/advp_plan.c && /tmp/test_plan
```

## 配布しない物

ビルドしたファーム（`.bin`）とフラッシュのバックアップは、git にも GitHub Releases にも置かない。ファームには
Apache-2.0 の対象外の物（Muse Gadget SDK の Jollybot アバター）と、条件付きの sanoTTS-jp の重みが入り、バックアップには
SDK トークン・Wi-Fi の資格情報・BLE の鍵が入るため。`build-stackchan.sh backup` の保存先はリポジトリの外にする。
詳しくは [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)。

## アプリとの約束

通信の決まりは [docs/BOARD-PROTOCOL.md](../../docs/BOARD-PROTOCOL.md)。アプリ側は `job` / `jobcancel` / `jobdone` と、
同じ id の送り直しに対応済み。書式の決まり（`TAP` は 2 文字以上、最後は `SEE`）はアプリが判定し、このファームの検査も
書式だけを見る。押さない語は、アプリ（`SafetyPolicy` の一覧が空）もこのファーム（確認の問いは未実装）も判定していない。

## まだ無いもの

今の結合情報の取り込み、メニューの HID オン・オフと登録の受付時間、確認の問いへの Enter / Esc と中止キー
（SDK への小さな修正が要る）、話すキーでの受付開始、指示とコマンドのテスト、Wi-Fi 版の Device Information サービス。
実機で確かめていないこと全部（メモリの余裕、無線の同居、iOS と Muse アプリの挙動）。DESIGN.md の 5 章と 7 章。
