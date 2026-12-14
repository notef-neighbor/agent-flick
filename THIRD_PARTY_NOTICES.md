# 第三者のソフトウェアの表記

作成日: 2026-12-14

このリポジトリが元にしたコードと、ビルドの時に取ってくる物の一覧です。本体のライセンスは [LICENSE](LICENSE)（Apache-2.0）。

## リポジトリに入っている物

### Muse Gadget SDK（Meta Platforms, Inc.、Apache-2.0）

<https://github.com/facebookincubator/muse-gadget-sdk>（commit `6a1630e`）。
Copyright (c) Meta Platforms, Inc. and affiliates. ライセンスの本文は [LICENSE](LICENSE) と同じ Apache License 2.0。

| このリポジトリの場所 | 元にした物 |
|---|---|
| `Sources/Core/MusePairing.swift` | `linux/src/musegadget/` の `pairing.py`・`ble_framing.py`・`server_hosts.py`・`ble_setup.py`・`muse_api.py` を Swift に移植し、変更した |
| `Sources/Core/MuseNoise.swift` | `linux/src/musegadget/noise/` と `link_client.py` を Swift に移植し、変更した |
| `Sources/Device/MuseBridge.swift` | `linux/src/musegadget/muse_api.py`（VM の取得・トークンの更新）と `link_client.py` を Swift に移植し、変更した |
| `Scripts/muse-pair.swift` | `linux/src/musegadget/ble_setup.py` と、未マージの PR #702 の `linux/src/musegadget/data/ble_helper.swift`（commit `6a1630e` には無い）を元にし、変更した |
| `Tests/MuseProtocolTests.swift` | SDK のテストベクター（`link_pairing_v5.json`、`vm-select-v1.json`）を写した |
| `Firmware/advpilot-fw/partitions_muse.csv`、`partitions_muse_8mb.csv` | `esp32/` の同名ファイルの写し（元のヘッダーを残している） |
| `Firmware/advpilot-fw/partitions_muse_tts.csv` | `esp32/partitions_muse.csv` を変更した物（元のヘッダーと変更点の説明を残している） |
| `Firmware/advpilot-fw/patches/` | SDK の Apache-2.0 のファイル（`esp32/components/muse/` の一部）を変更するパッチ |
| `Firmware/advpilot-fw/components/advpilot_bridge/advp_ble.c` | GATT と HID のサービスの組み立てを `esp32/components/muse_gadget_ble/mg_hogp.c` に倣った |

### ESP32 iPhone Agent（Henry Yuan、MIT License）

<https://github.com/onehumanbeing/esp32-iphone-agent>（commit `5e47d3b`）。Based on ESP32 iPhone Agent by Henry Yuan.

| このリポジトリの場所 | 元にした物 |
|---|---|
| `Sources/Device/ScreenFeed.swift` | 画面共有の受け口の一部（`ios/IPhoneAgent/Video/ScreenCaptureFeed.swift`）を移植し、変更した |
| `Firmware/advpilot-fw/components/advpilot_bridge/advp_cmd.c` ほか | BLE HID ブリッジの通信の約束に合わせて作り直した（コードは写していない） |

```
MIT License

Copyright (c) 2026 Henry Yuan

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## ビルドの時に取ってくる物（リポジトリには入っていない）

| 物 | ライセンス | 注意 |
|---|---|---|
| [sanoTTS-jp](https://github.com/ayutaz/sanoTTS-jp) v1.2.0（`Firmware/advpilot-fw/fetch-sanotts.sh`） | コードは MIT。漢字の読みに使う `csrc/openjtalk/` は修正 BSD（Nagoya Institute of Technology）。重みは `LICENSE-MODEL.md`。辞書（`k1-dict-*.bin`）は NAIST-JDIC / UniDic 由来の BSD（`NOTICE-dictionary.txt`） | このファームは漢字の読みを有効にしてビルドするので Open JTalk のコードが入る。ファームを人に配る時は `NOTICE.txt`（`LICENSE-MODEL.md` の (A)）・用途の禁止事項・`LICENSE-APACHE-2.0.txt`・`NOTICE-openjtalk.txt`・`NOTICE-dictionary.txt` を一緒に付ける |
| ESP-IDF と `espressif/esp_new_jpeg` | Apache-2.0、ESPRESSIF MIT | `esp_new_jpeg` は Espressif の製品でだけ使える |
| Muse Gadget SDK のファーム一式（`build-stackchan.sh`） | Apache-2.0 と、SDK の README にある例外 | SDK の Jollybot アバターは Apache-2.0 の対象外 |

## ファームのバイナリを配らない理由

ビルドしたファーム（`.bin`）には、上の表の条件の違う物がまとめて入ります。特に、SDK の Jollybot アバターは
Apache-2.0 の対象外です。また、本体のフラッシュのバックアップには SDK トークン・Wi-Fi の資格情報・BLE の鍵が入ります。
そのため、このリポジトリでも GitHub Releases でも `.bin` を配りません。使う人が各自でソースからビルドしてください。
