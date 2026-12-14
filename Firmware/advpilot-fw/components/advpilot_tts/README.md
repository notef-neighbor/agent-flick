# components/advpilot_tts

作成日: 2026-12-14

**目的:** Muse の返事（ガジェットには文字でしか来ない）を、スタックチャンの中で日本語の声にして読み上げる。
読み上げには sanoTTS-jp（https://github.com/ayutaz/sanoTTS-jp 、コードは MIT〈漢字の読みの Open JTalk 部分は修正 BSD〉、重みと辞書は別条件。一覧は ../../../../THIRD_PARTY_NOTICES.md）を使い、
漢字の読み・アクセントの推定まで端末の中で行う。返事の文字は外へ送らない。

| ファイル | 中身 |
|---|---|
| `advp_tts.c` | 返事の文字を文に区切り、1 文ずつ声にして、Muse の再生の流れ（`muse_local_tts.h`）へ渡す |
| `advp_voice_dsp.c` / `.h` | 小さいスピーカー向けの音作り: 250 Hz 以下を切る、2.8 kHz を +6 dB（子音をはっきり）、6.5 kHz より上を切る（16 kHz に落とす時の折り返し雑音を防ぐ）、文ごとに平均の音量を -14 dBFS にそろえてやわらかく頭打ち、22.05 kHz → 16 kHz。Mac 上のテスト: `../../host-tests/test_voice_dsp.c` |
| `CMakeLists.txt` | `CONFIG_ADVPILOT_LOCAL_TTS` が有効な時だけ、sanoTTS-jp（`../../third_party/`）と一緒にビルドする |
| `linker.lf` | 読み上げの静的な領域を PSRAM に置く（内部 RAM は Wi-Fi・BLE・カメラ・ウェイクワードで手一杯） |
| `Kconfig` | `CONFIG_ADVPILOT_LOCAL_TTS` |

必要なもの: `../../fetch-sanotts.sh` で取ってくる sanoTTS-jp v1.2.0 と、その重み（`saanotts-jp-v4-int8.bin`）と
辞書（`k1-dict-228000-8mb.bin`）。重みと辞書は `partitions_muse_tts.csv` の `model` と `dict` に書き込む
（`build-stackchan.sh flash-tts`）。

重みのライセンス（つくよみちゃんコーパス由来）: 帰属表示が必要で、作った音声の用途に禁止事項がある
（人の批判・攻撃、特定の政治・宗教への賛否の呼びかけなど）。重みとそれを含むファームを人に配る時は、
`third_party/sanotts-assets/LICENSE-MODEL.md` の (A) を写すこと。リポジトリには重みを入れていない。

話す速さは `advp_tts.c` の `PACE`（sanoTTS の既定の長さに掛ける。0.9 = 1 割速い。0.8〜1.0 が目安）。
