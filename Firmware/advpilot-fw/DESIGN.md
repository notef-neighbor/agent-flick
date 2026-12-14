# Muse Gadget SDK on the Cardputer ADV: study and design of the merged firmware ("talk to the Cardputer, the iPhone gets operated")

Research date: 2026-12-13 (JST). Build-only research. Nothing was flashed, no serial port was opened, the iPhone was not touched, no file in the iOS app repo was changed (read only), no state-changing git command was run there. Everything that was downloaded or built was placed in a temporary scratchpad directory (7.9 GB; `HOME` and `IDF_TOOLS_PATH` were pointed there, the real home directory was not written). No personal or project identifier was sent in any web request (only anonymous `git clone` / `curl` of public repositories and Espressif tool downloads). Disclosure: at the very end, one read-only `git status --porcelain` was run in the project folder by mistake (it lists changes, it does not alter files; it can touch `.git/index.lock` for an instant). It showed other engineers' uncommitted edits, none from this research.

## 日本語要約

- **いつ・どこで・誰が**: 2026-12-13、この調査セッション（サブエージェント）が、Mac 上のスクラッチ領域だけで実施。実機（Cardputer・iPhone）には一切触れていない。
- **何をしたか**
  1. Muse Gadget SDK（commit `6a1630e`、2026-12-11）を clone して、Cardputer ADV 用ポート・コマンドの仕組み・BLE/Wi-Fi の使い方・トークン条件を行番号つきで読んだ。
  2. ESP-IDF v6.0.3 をスクラッチ内に入れ、**純正の Cardputer ADV 用 Muse ファームを実際にビルド**した（書き込みはしていない）。結果: アプリ 2,166,784 バイト（スロット 4,063,232 の 53 %）、起動時に使える内部 RAM は 167,059 バイト（341,760 中）。
  3. 「Muse ガジェット + iPhone 用 Bluetooth マウス/キーボード + 今の iPhone アプリが話すコマンド回線」を 1 つにする**合体ファームの骨組み**（`advpilot-fw`）を書き、SDK を 1 行も書き換えずに **Wi-Fi 版・省メモリ Wi-Fi 版・Bluetooth 専用版の 3 通りでビルドが通る**ことを確かめた（実機で動かすには、SDK 側に合計 20 行未満の小さな修正が 3 か所要る。4.2 節）。プラン文法チェックは Mac 上のテスト 30 件が通過。骨組みは一度も実機で動かしていない。
- **分かった大事なこと**
  1. Muse からガジェットの独自コマンドを呼ぶ仕組みは公式にある（`link.register` で名前と説明を出し、`link.invoke` に答える。既定 30 秒、`timeout_ms` で延長、非同期応答可）。SDK を囲む「製品プロジェクト」方式で、SDK を複製せずに追加できる。
  2. 純正の Cardputer 版は「BLE は初期設定の時だけ、設定後は Wi-Fi だけ」。PSRAM が無いので、音声メモは制御用の 1 本の暗号回線に相乗りし、返事は文字だけ。
  3. **一番の危険はメモリ**。Wi-Fi + 常時 BLE（HID）+ 画面 UI を PSRAM なしで同時に動かす余裕は、SDK 自身の記述から計算するとほぼゼロ（±10 KB）。省メモリ設定で 16 KB 取り戻せることはビルドで確認したが、実機で測らないと可否は決まらない。
  4. その逃げ道として、SDK には「**Bluetooth 専用ガジェット**」（Wi-Fi を使わず、iPhone の Muse アプリが中継）という公式の形があり、Cardputer 用にもビルドが通った。HID・コマンド回線・Muse が全部 1 本の BLE 接続に乗るので、メモリの問題は消える。代わりに「Muse アプリが裏で中継し続けるか」「HID 接続中でも Muse アプリがガジェットを見つけられるか」が未確認。
  5. **今の iPhone とのペアリングは残せる見込みがある**。新旧どちらも NimBLE で、保存形式（NVS の名前空間・キー名・構造体）が同じ。しかも Muse のファームを書き込んでも旧 NVS の場所（0x9000〜）は上書きされない（実機が Manina の full.bin と同じ配置で書かれている場合。フラッシュ全消去をしないことが条件）。初回起動時に旧 NVS から結合情報を取り込む方式を設計した（未実装・要実機確認。だめなら iPhone 側で一度「このデバイスの登録を解除」して組み直すだけ）。
  6. **バックアップの中身に注意**。`Cardputer-Adv-Original-2026-12-11.bin` は M5Stack の出荷時ファーム（結合情報なし）で、今動いている Manina ファームの状態ではない。今の状態に戻すには、書き込み前にもう一度フルバックアップを取る必要がある。Manina の full.bin は `/tmp` にしか無い（消える場所）。
- **オーナーに決めて・用意してほしいこと**: SDK トークン（`mgst_…`）、Muse アプリ側の設定（コミュニティ機器の許可）、Wi-Fi、書き込みの承認と事前の再バックアップ、Wi-Fi 版と Bluetooth 専用版のどちらから試すか、モード 3 で画面をクラウドに出してよいか、モード 3 用の追加機材。詳細は 6 章。
- **なぜこの形か**: Muse の返事待ち時間（30 秒）より iPhone の操作が長くなり得ること、画面の文字を端末の外に出さない決まり、iPhone アプリが既に話している回線をそのまま使えること、の 3 つを同時に満たすため。

---

## 0. Method, sources, confidence

| Abbrev | What | Where |
|---|---|---|
| SDK | `facebookincubator/muse-gadget-sdk`, commit `6a1630e38ee1444b648beea70b02a2ef10bc9ac1` (2026-12-11) | `…/scratchpad/muse/muse-gadget-sdk` |
| IDF | ESP-IDF tag `v6.0.3` (`76f5dedd`), toolchain `xtensa-esp-elf esp-15.2.0_20251204`, Python 3.12.13 | `…/scratchpad/muse/esp-idf`, `…/scratchpad/muse/idf-tools` |
| MAN | The firmware on the Cardputer today (Manina `hid_bridge`, upstream `5e47d3b`) | `…/cardputer-adv-fw/source/hardware/hid_bridge` |
| FWP | Earlier protocol notes | `…/scratchpad/research/fw-protocol.md` |
| APP | The iOS app (read only) | `Sources/` |
| SKEL | The merged-firmware skeleton written for this study | `…/scratchpad/muse/advpilot-fw` (see its `README.md`) |
| TERMS | `gadgets.muse.ai/sdk-terms`, snapshot of 2026-12-13 | `…/scratchpad/research/dl/meta/gadgets.muse.ai_sdk-terms.html` |

SDK paths below are relative to the SDK root (`esp32/...`, `protocols/...`). Line numbers are of the commit above.

Confidence: **[H]** read in the source or measured by a build here. **[M]** stated by the SDK's own documentation or comments about other boards or other situations, or a direct inference from two pieces of code. **[L]** an estimate or hypothesis that needs the device.

What was built (all build-only, logs in `…/scratchpad/muse/logs/`):

| # | Build | Result |
|---|---|---|
| 1 | Stock: `tools/muse/board.sh build cardputer-adv` | OK, 1 min 32 s |
| 2 | Stock sources + a Bluetooth-only overlay modelled on `devices/sdkconfig.muse-waveshare-c6-18-ble` | OK |
| 3 | SKEL, Wi-Fi profile | OK |
| 4 | SKEL, Wi-Fi profile + low-memory overlay | OK |
| 5 | SKEL, Bluetooth-only profile + mode 3 commands | OK |

---

## 1. Facts about the SDK

### 1.1 What it is, licence, terms

| Fact | Evidence | Conf. |
|---|---|---|
| ESP-IDF firmware `muse-gadget`: "pairs with a phone over BLE, joins Wi-Fi, and holds an encrypted Noise session to a VM"; `main/app.c` holds most logic; `components/muse` is the avatar/voice/settings UI. | `esp32/AGENTS.md:24-28` | H |
| ESP-IDF **v6.0.3** only ("Other versions aren't supported"). | `esp32/README.md:90-93`, `esp32/AGENTS.md:32-34` | H |
| Cardputer ADV is an experimental board: "UI, GO/Space push-to-talk with text replies, Esc/Enter/arrow menu controls", built with `tools/muse/board.sh build cardputer-adv`; overlays `devices/sdkconfig.muse;devices/sdkconfig.muse-m5stack-cardputer-adv`. | `esp32/README.md:348`, `esp32/AGENTS.md:90`, `esp32/tools/muse/board.sh:84,149` | H |
| The port: display, keyboard, BLE/Wi-Fi pairing, voice notes, text replies. Not supported: spoken replies, images, tunnel, battery telemetry, SD/IMU/IR. "Typing chat messages is not supported." | `esp32/devices/README.md:773-787` | H |
| Code is Apache-2.0 (third-party exceptions listed). | `README.md:79-83`, `LICENSE:1` | H |
| SDK token terms: personal, non-commercial use with your own Muse account; one token on at most 50 devices; not for devices you sell; "You may not circumvent or remove any usage restriction or safety measure, or enable functionality that Meta has disabled"; "not a supported product and not a developer platform. They may change, stop working, or be withdrawn at any time"; Meta may suspend a token. | TERMS (text read from the saved page) | H |

### 1.2 How a gadget registers and handles its own commands

| Fact | Evidence | Conf. |
|---|---|---|
| Two places, one name: advertise in `build_register_json()` with `add_command(cJSON *commands, const char *name, const char *description, cJSON *required, cJSON *optional)`; handle in `on_ws_command()` in `main/app.c`. | `esp32/AGENTS.md:3630-3653`; `esp32/main/noise_control.cpp:2103-2113`; `esp32/main/app.c:4424-4619` | H |
| `required` / `optional` map a parameter name to `{type, description}`; types `string`, `integer`, `number`, `boolean`, `object`, `array`. | `noise_control.cpp:2056-2063`; `protocols/README.md:439-440` | H |
| The registration is one request `{"type":"req","id":…,"method":"link.register","params":{node_id, display_name, platform, version, device_family:"gadget", model_id, is_wakeup_supported:false, metadata:{model_name, network_ssid}, commands_v2:{<name>:{description, required, optional[, timeout_ms]}}}}`, sent again on every reconnect. | `noise_control.cpp:2133-2172, 2186-2199, 2562-2563` | H |
| Size limit: printed into at most **8192 bytes**; "a device whose registration doesn't fit never registers". | `noise_control.cpp:2569-2577`; `esp32/AGENTS.md:3670-3671` | H |
| Call: `{"method":"link.invoke","id":…,"command":…,"params":{…}}`. Dispatch order: product hook, `device.health`, `device.guide`, then the app callback. | `noise_control.cpp:2840-2898` | H |
| Answer: the handler returns `{"ok":true,"payload":{…}}` (or `payload_json`), or an error object; the wire form is `{"method":"link.result","id":…,"ok":…,"payload":…,"error":"<message>"}`. **Only `ok`, `payload` and the error's message reach Muse** (the error code does not). | `noise_control.cpp:2915-2958`; `esp32/AGENTS.md:3645-3649` | H |
| Time limit: **30 seconds by default**; a command that can take longer sets `timeout_ms` in its registration (examples in the tree: 30000, 90000, 120000, 150000). | `esp32/AGENTS.md:3642-3644`; `noise_control.cpp:2205-2206, 2383, 2446, 2537` | H |
| Handlers run on the session task and must not block. Slow work: copy `request_id`, `session_generation` and the parameters, return `{"_async":true}`, and later call `noise_ctrl_send_command_result(session_generation, request_id, result)` exactly once; a result from an earlier session is dropped. | `esp32/AGENTS.md:3654-3665`; `esp32/main/noise_control.h:122-124` | H |
| The firmware does not validate parameters against the advertised schema; the handler must. | `esp32/AGENTS.md:3650-3653` | H |
| **No SDK source has to be edited to add commands**: an enclosing ESP-IDF project sets `PRODUCT_CONTROL_COMPONENT`, `PRODUCT_CONTROL_EXTENSION_HEADER`, `PRODUCT_CONTROL_EXTENSION_IMPL` before including `esp32/cmake/project.cmake`; the header defines `PRODUCT_CONTROL_REGISTER_COMMANDS` and `PRODUCT_CONTROL_INVOKE(command, params, generation, request_id)`; the implementation is compiled inside `noise_control.cpp` and may call `add_command`, `string_param`, `queue_result`. | `esp32/docs/product-integration.md:19-37, 106-137`; `noise_control.cpp:84-86, 2558-2560, 2607-2609, 2869-2874`; `esp32/cmake/project.cmake:25-30, 56-61` | H (and proven by builds 3-5) |
| `device.guide`: an ordinary command without parameters; payload `{"format":"markdown","guide":…}`; at most **4096 bytes** of Markdown compiled into the firmware from the file `CONFIG_MUSE_DEVICE_GUIDE` names (looked up in the project directory first). "It can't override what the user asks or Muse's own rules, and it grants no permissions." A command's description carries its contract; the guide carries what no single command can say and is "fetched only when needed". | `protocols/DEVICE.md:69-76, 116-130`; `noise_control.cpp:2748-2772`; `esp32/AGENTS.md:3599-3606` | H |
| How Muse decides when to call a command: from the descriptions in `link.register` ("Muse reads the descriptions") and the guide. When exactly Muse fetches the guide is not specified. | `esp32/AGENTS.md:3640-3642`; `protocols/DEVICE.md:119-122` | M |
| The stock Cardputer build registers only `device.health` and `device.guide` (no display, camera, sensor or tunnel commands apply), so nearly all of the 8 KB is free. | `noise_control.cpp:2187-2220` with `CONFIG_HOMEHUB_TUNNEL=n` (`devices/sdkconfig.muse-m5stack-cardputer-adv:49`) and `HOMEHUB_DISPLAY_COMMANDS` needing PSRAM (`esp32/main/Kconfig.projbuild:917-921`) | H |
| Firmware can also call the VM: `noise_ctrl_req_open()` etc. (`GET /chat/history`, `GET /fs/raw/<path>`, `POST /fs/upload`), at most 3 requests at once, body pieces of at most 2 KB on the Cardputer, response frames at most 17 KB. | `esp32/AGENTS.md:930-994`; `noise_control.h:201-278` | H |

### 1.3 How a push-to-talk voice note travels without PSRAM

| Fact | Evidence | Conf. |
|---|---|---|
| A press counts once held 250 ms; a 360 ms pre-roll is kept on the Cardputer; a note is at most 15 s. | `esp32/components/muse/muse_voice.c:249, 260, 264-265`; `esp32/README.md:514-518` | H |
| The Cardputer overlay sets `CONFIG_MUSE_HATCH=n`: no second TLS/Noise connection and no MP3 decoding. The turn rides Link's own session: `POST /chat/stream` uploads the note (a 16 kHz 16-bit WAV, sent as base64 in chunks of 1536 PCM bytes = 48 ms = 2 KB), then `POST /chat/subscribe` receives NDJSON replies. Replies are text only, at most 1024 characters are kept, and the turn fails with "NO REPLY FROM MUSE" 60 s after the note ended. | `devices/sdkconfig.muse-m5stack-cardputer-adv:29`; `esp32/components/muse/muse_chat_link.c:17-24, 50-62, 833-899, 758-769`; `esp32/devices/README.md:264-269` | H |
| A reply frame larger than the 17 KB session buffer ends the session ("REPLY TOO LONG: SEE MUSE APP") and it reconnects. | `noise_control.cpp:160-185, 233-245`; `muse_chat_link.c:57-59` | H |

### 1.4 Radios and stacks: what runs when

| Fact | Evidence | Conf. |
|---|---|---|
| Bluetooth host is **NimBLE** (not Bluedroid), one connection, legacy advertising. | `esp32/sdkconfig.defaults:119-122` | H |
| BLE's job in the stock Wi-Fi build is setup only: service `7fdd3d1c-38ea-46cf-8b46-314ecf5f240c`, "community pairing v5 with a physical button press", application-layer encrypted records; the Muse app does not bond. | `protocols/README.md:48-57`; `esp32/main/ble_server.c:74-75`; `esp32/components/muse/muse_ble.c:638-642` | H |
| After setup, boards with the full UI keep the stack but stop advertising; other boards shut BLE down and release its memory. | `esp32/main/app.c:1619-1637`; `esp32/AGENTS.md:3461-3465` | H |
| **On a set-up Cardputer the BLE stack is not even started at boot**: the "bring the stack up now" branch needs `CONFIG_SPIRAM`. It starts only when the user turns on Settings > Bluetooth > Phone setup. So in the stock firmware BLE and the Muse session never run together. | `app.c:6745-6771, 5787-5792`; `esp32/main/muse_glue.c:752` | H |
| Everything else goes over Wi-Fi (2.4 GHz station): TLS WebSocket `/v1/noise`, then a Noise session, one control stream plus up to 3 request streams. API base `https://api.muse.ai`. | `noise_control.cpp:108`; `esp32/main/vm_api.h:28`; `esp32/AGENTS.md:930-947` | H |
| Advertising uses the chip's **public address**. | `ble_server.c:1378` | H |
| Other GATT services join Link's server as "companions": `ble_server_set_companion(&(ble_companion_t){ svcs, configure_host, on_gap_event, adv_uuid128, wants_advertising, adv_uuid16, adv_appearance })`, before `ble_server_start()`, at most two. | `esp32/main/ble_server.h:66-93`; `ble_server.c:160, 1666-1675, 1773-1788` | H |
| A companion's own UUID (plus a 16-bit UUID such as HID's and an appearance) is advertised only in builds with musegadgets BLE audio. | `ble_server.c:1228-1236, 1312-1328` | H |
| On Wi-Fi builds with the UI, Muse's phone-setup companion configures the security manager for **passkey pairing** (display only, MITM, LE Secure Connections, bonding, both key sets); the UI shows the 6-digit code. | `muse_ble.c:615-631`; `esp32/components/muse/muse_ui.c:3407-3434` | H |
| A persistent BLE stack beside Wi-Fi "costs roughly 40 KB of internal RAM"; the controller "needs a 30 KB internal block". | `Kconfig.projbuild:281-297`; `app.c:6758-6760` | M (other boards) |
| There is an official **Bluetooth-only** profile (`CONFIG_MUSE_GADGET_BLE_STANDALONE`): Wi-Fi, the Wi-Fi Muse session, the tunnel and OTA never start; the Muse app sets the gadget up without Wi-Fi; push-to-talk audio goes to the app as SBC or LC3; with `CONFIG_MUSE_GADGET_BLE_SESSION` the phone runs TLS, WebSocket and Noise "as the gadget's node" and the gadget registers and answers commands "with the same code". It exists because of boards without PSRAM (Waveshare C6). | `esp32/components/muse_gadget_ble/Kconfig:87-119`; `esp32/components/muse_gadget_ble/README.md:293-310, 1543-1555`; `devices/sdkconfig.muse-waveshare-c6-18-ble:15-22` | H (exists), M (on this board: it builds, nobody has run it) |

### 1.5 Flash and RAM budget (measured by building)

Partition table `partitions_muse_8mb.csv` (table itself at `0x10000`): `nvs 0x11000 (0xC000)`, `otadata 0x1D000`, `phy_init 0x1F000`, `ota_0 0x20000 (0x3E0000)`, `ota_1 0x400000 (0x3E0000)`, `prod_data 0x7E0000`, `prod_bak 0x7E1000`. [H] `esp32/partitions_muse_8mb.csv:19-25`, `esp32/sdkconfig.defaults:82-89`.

Flash layout written by the stock build (`build-muse-m5stack-cardputer-adv/flash_args`): `0x0 bootloader.bin` (21,360 bytes), `0x10000 partition-table.bin`, `0x1d000 ota_data_initial.bin`, `0x20000 muse-gadget.bin`. [H]

| Build | Signed image | Flash code | Flash data | Static internal RAM (DIRAM used) | Left for the heap at boot |
|---|---|---|---|---|---|
| 1 Stock Wi-Fi | 2,166,784 (0x211000), 53 % of the slot | 1,570,732 | 430,120 | 174,701 of 341,760 (text 80,251, bss 70,352, data 24,098) | **167,059** |
| 2 Stock sources, Bluetooth-only overlay | 1,904,640 (0x1D1000) | 1,280,564 | 453,636 | 171,209 | 170,551 |
| 3 SKEL Wi-Fi | 2,166,784 | 1,584,872 | 437,148 | 176,765 | 164,995 |
| 4 SKEL Wi-Fi low-memory | 2,297,856 (0x231000) | 1,704,084 | 437,212 | 160,817 | **180,943** |
| 5 SKEL Bluetooth-only + `hid.*` | 1,904,640 | 1,295,216 | 461,320 | 173,273 | 168,487 |

All [H] (`esp_idf_size` on each map file). The 16 KB IRAM region is full in every build. The bridge library itself is 14.8 KB (11.8 KB code, 0.9 KB constants, 2.0 KB static RAM). The low-memory overlay moves 16.0 KB of Bluetooth controller code out of RAM at the price of 119 KB more flash.

Largest static RAM users in the stock build: `libmuse.a` 38.4 KB, `libbtdm_app.a` (Bluetooth controller) 17.8 KB, `libspi_flash.a` 13.7 KB, `libmain.a` 13.7 KB, FreeRTOS 10.1 KB, Wi-Fi (`libnet80211`, `libphy`, `libpp`) 21.9 KB. [H] `…/scratchpad/muse/logs/stock-size-archives.csv`.

Run-time numbers the SDK records for this board (not measured here):

| Statement | Evidence | Conf. |
|---|---|---|
| "With BLE up during pairing the largest free block is ~14 KB" (Wi-Fi + TLS + BLE, before any Muse session). | `devices/sdkconfig.muse-m5stack-cardputer-adv:40-43` | M |
| On a set-up unit, before the session took its buffers: "84 KB free and no block over 31 KB"; the session now keeps its five buffers from boot (17 + 17 + 4 + 3 + 3 KB = 44 KB) and runs on a 12 KB stack. | `noise_control.cpp:184, 200-201, 222, 231, 298, 327-347` | M |
| The board's overlay already halves NimBLE's pools ("gives the pairing TLS handshake back ~9 KB") and shrinks TLS and TCP buffers. | same overlay, lines 39, 44-45, 52-66 | H |

### 1.6 NVS, pairing data, token, OTA, security

| Fact | Evidence | Conf. |
|---|---|---|
| Flashing writes bootloader, table, otadata and the app; "NVS is left alone, so pairing and Wi-Fi credentials survive a reflash". | `esp32/AGENTS.md:436-438` | H |
| NVS (48 KB at `0x11000`) holds Link's setup (`homehub`), Muse settings (`muse`), NimBLE bonds (`nimble_bond`) and the SDK token when set over serial (`sdk_token`). | `esp32/components/muse/muse_owner_keys.h:28, 54`; `muse_ble.c:755`; `esp32/main/identity.c:89-93` | H |
| Every unpair/reset wipes the owner's data: every NVS entry outside a short keep list, saved Wi-Fi, **and the bonded phones**. A first Link setup wipes too but keeps the bond of the phone that is setting it up. | `esp32/AGENTS.md:705-717, 757-760` | H |
| SDK token: `CONFIG_GADGET_SDK_TOKEN="mgst_…"` in the build directory's `sdkconfig`, or the console line `>sdk_token=mgst_…` (stored in NVS, takes precedence). It is handed to the Muse app inside the encrypted pairing session. "treat it as an identifier rather than a password". Build outputs are created with `umask 077` because they hold it; the firmware logs only its length and a hash prefix. Changing or revoking the token of a paired gadget means pairing again. | `Kconfig.projbuild:58-67`; `esp32/README.md:136-147, 572-575`; `board.sh:43`; `esp32/AGENTS.md:134-142` | H |
| Pairing needs a press on the device, creates a fresh encrypted session, has no manufacturer verification and "can't prevent an active man-in-the-middle attack. Set it up on a network you trust." | `esp32/README.md:210-213` | H |
| OTA is off for the Cardputer (`CONFIG_HOMEHUB_OTA_ENABLED=n`), though the table has two slots and rollback is enabled. Images are signed with the committed development key; Secure Boot and flash encryption are off, "so flashing never burns eFuses". | overlay line 28; `sdkconfig.defaults:104, 111-115`; `esp32/AGENTS.md:443-446` | H |
| NVS encryption is optional and off; turning it on generates an HMAC key in an eFuse block at first boot (irreversible). | `Kconfig.projbuild:965-981` | H |
| Known limit of the Bluetooth gadget protocol: a relay in radio range that forwards the token proof can, among other things, "press its HID keys"; link encryption for that protocol "come[s] in a later revision". | `protocols/README.md:377-393` | H |

### 1.7 What the SDK already has for HID, and why it is not enough

- `components/muse_gadget_ble/mg_hogp.c` is HID over GATT on ESP-IDF NimBLE: a one-finger digitizer, an absolute mouse, a relative mouse ("iOS (AssistiveTouch): pointers only, relative only") and consumer keys. **No keyboard.** [H] `mg_hogp.c:56-60, 186-219`; `protocols/UI.md:117-121`.
- It is compiled only with musegadgets BLE audio, is meant for touch-screen boards, and is driven by a test app's `hid_map`; "pairing happens in the test app or the phone's Bluetooth settings (never in the Muse app)". [H] `muse_gadget_ble/Kconfig:307-320`; `protocols/UI.md:109-113`.
- Lessons it records, which the design below reuses: the NimBLE host task needs 8 KB while bonding with an iPhone (4 KB overflowed); both sides' identity keys must be exchanged or the bond is not found after a restart; NimBLE's peer-address records can fill up and unpair the phone that just paired; the HID service should stay hidden until HID is wanted, because iOS asks to pair with any HID device an app connects to; "With one connection, the OS's link takes it: an app finds a bonded gadget by its address, not by scanning." [H] `devices/sdkconfig.muse-hid`; `mg_hogp.c:226-251, 326-339`; `mg_hogp.h:47-55`; `muse_gadget_ble/README.md:1296-1320`.

---

## 2. What must stay the same for the iPhone app

From FWP (sections 2-5) and APP, all [H]:

- Service `6e400001-a9e8-4b1b-9c39-6d6f8a3c0000`; `cmd …0001` (write, write without response, encrypted), `reply …0002` (notify), `status …0003` (notify + encrypted read), `net …0005` (encrypted read triggers pairing). The app needs all four (`APP/Device/AdvLink.swift:203, 218-220`).
- Framing `"<id> <command>"` → `"<id> ok[ text]"` / `"<id> err <why>"`; one command at a time; status JSON with `"hid":"ok"` (`AdvLink.swift:144-149`).
- HID report map: TinyUSB mouse (report 1: buttons, dx, dy, wheel, pan), keyboard (report 2), consumer (report 3); relative pointer only; Just Works bonding; public address; "the app's phone" rule (MAN `ble_hid.cpp:53-57`, `ble_link.cpp:166-229, 677-680`).
- The app already understands a job from the board: an unsolicited line `job <id> <plan on one line>` (id: 1-16 letters, digits, `-`, `_`) and it answers with the command `jobdone <id> verified|not_verified|blocked` (`APP/Core/BoardJob.swift:9-23`, `AdvLink.swift:263`, `APP/App/PilotSession.swift:282-298`). A job counts only while the app is waiting with "listen to the board" on; otherwise it answers `blocked` at once. It queues every job line it receives and does not compare ids.
- The app finds the board by `retrieveConnectedPeripherals(withServices:)` first, then by scanning for the service, and accepts names starting with `CardputerAdv` (`AdvLink.swift:65-77, 160-161`).
- The plan grammar and the app's own safety policy are in `APP/Core/PilotPlan.swift` (header `ADVPILOT 1`, verbs HOME OPEN TAP SEE BACK SCROLL WAIT TYPE ENTER, `END`, 16 steps, labels of 40 characters, 4 alternatives, typing off by default, a list of forbidden words).

---

## 3. Feasibility: two profiles, one source tree

The same bridge component builds in two ways. Which one ships is decided by one measurement on the device.

| | Profile W: Wi-Fi + Bluetooth always on | Profile B: Bluetooth only |
|---|---|---|
| Muse session | The gadget's own, over Wi-Fi (as the stock port) | Through the Muse app on the iPhone (`mg_command_session`) |
| Voice note | Uploaded over Wi-Fi on Link's session | Sent to the Muse app as SBC or LC3 over BLE |
| Reaches Muse when | Wi-Fi is up | The Muse app is connected and can relay |
| Radios | Wi-Fi and BLE share one antenna | BLE only |
| SDK patches | 3 small ones (section 4.2) | 1 small one |
| Memory | **Unproven, probably marginal** | Expected comfortable (the SDK's own no-PSRAM precedent) |
| Open questions | Free heap; HID timing while Wi-Fi transmits | Does the Muse iOS app relay in the background while the phone is being operated; does it find a gadget the system already holds as a HID device |

### 3.1 Memory estimate for profile W

| Item | Bytes | Basis |
|---|---|---|
| Heap at boot, stock | 167,059 | measured (build 1) |
| Free on a set-up unit with Wi-Fi and the UI up, before the session's buffers | about 84,000 | SDK comment, [M] |
| Session buffers kept from boot | −44,100 | `noise_control.cpp` constants, [H] |
| Session task stack | −12,288 | `noise_control.cpp:298`, [H] |
| **Stock firmware, steady state** | **about 28,000 free** | [L], derived |
| Resident NimBLE host + controller heap | −33,000 to −40,000 | "roughly 40 KB" with default pools; the board halves the pools, [M] |
| NimBLE host stack 4 KB → 8 KB (iPhone bonding) | −4,096 | `devices/sdkconfig.muse-hid`, [H] |
| Bridge: static 2 KB, worker stack 4 KB, queues | −7,000 | measured + design |
| **Profile W as is** | **about −16,000 to −23,000: does not fit** | [L] |
| Low-memory overlay: controller code from flash | +15,948 | measured (build 4) |
| Low-memory overlay: 8 instead of 12 buffers per pool, 2 instead of 6 controller activities | +5,000 to +9,000 | [L] |
| **Profile W with the low-memory overlay** | **about 0 to +10,000: marginal** | [L] |

A voice turn needs about 4 KB more, and a TLS reconnect needs one contiguous block as large as the server's record (up to 16 KB). So profile W can only be accepted after a measurement: free heap never below 24 KB and a largest block never below 17 KB, at idle, during 20 voice turns and across 5 forced Wi-Fi reconnects, with the iPhone connected as HID. The SDK's own statement about the comparable Waveshare C6 points the same way: "has no PSRAM, so it can't run BLE audio beside Wi-Fi and the Muse session" (`esp32/devices/README.md:240-241`).

If W fails and B fails too, the remaining route is hardware: the same bridge on an SDK board **with PSRAM** (the SDK's HID lesson was learned on the M5Stack StopWatch; any PSRAM board with a screen and microphone would do), with the Cardputer left as it is.

### 3.2 Radio sharing in profile W

One 2.4 GHz radio is time-shared by ESP-IDF's coexistence scheduler. iOS keeps a HID link at a short connection interval, so Wi-Fi loses airtime whenever the iPhone is connected. A voice note is about 43 KB/s of base64 text: far below what the link can carry even at half throughput. [M] The risk is the other direction: HID reports sent while Wi-Fi is busy may be delayed past the 8 ms pacing. That only matters during a plan, when Wi-Fi is idle except for keep-alives, and the app checks every step on the screen anyway. [L] The SDK's "Wi-Fi first" switch (`CONFIG_HOMEHUB_BLE_COEX`) is validated on the C5 only and not offered here (`Kconfig.projbuild:310-324`).

---

## 4. Design

### 4.1 Component layout

The firmware is a small ESP-IDF project that encloses the SDK. The SDK checkout stays at a pinned commit.

```
advpilot-fw/
  CMakeLists.txt                 sets PRODUCT_CONTROL_*, includes $MUSE_SDK/cmake/project.cmake
  version.txt                    our own version (the SDK keeps it: docs/product-integration.md, Firmware version)
  sdkconfig.advpilot             common overlay
  sdkconfig.advpilot-lowmem      profile W: controller from flash, smaller pools
  sdkconfig.advpilot-ble         profile B: BLE-only gadget
  sdkconfig.advpilot-mode3       offers hid.* to Muse
  partitions_muse_8mb.csv        the SDK's 8 MB table (looked up in the project directory)
  guide/advpilot.md              device.guide (4053 bytes)
  patches/sdk-6a1630e.patch      the 3 small SDK changes of section 4.2 (to be written)
  components/advpilot_bridge/
    advp_plan.c                  plan grammar check + canonical one-line form        (pure C, host-tested)
    advp_jobs.c                  job table and state machine, waiter for Muse's request
    advp_ble.c                   GATT (command link + HID), trust, notifications, companion registration
    advp_cmd.c                   HID worker: app command set, Muse's limited set, pacing
    advp_legacy.c                one-time import of the old bond (to be written, section 4.9)
    advp_ui.c                    prompt, status line, keys, menu entries (to be written)
    integration/product_control_extension.h / .inc    iphone.* and hid.* for link.register / link.invoke
  host-tests/                    one test program per pure module
```

Build: `idf.py -B build-<profile> -DIDF_TARGET=esp32s3 -DMUSE_SDK=<sdk>/esp32 -DSDKCONFIG=build-<profile>/sdkconfig -DSDKCONFIG_DEFAULTS="<sdk>/sdkconfig.defaults;<sdk>/devices/sdkconfig.muse;<sdk>/devices/sdkconfig.muse-m5stack-cardputer-adv;sdkconfig.advpilot[;…]" build`. The token goes into `build-<profile>/sdkconfig` only (never into a committed file), or over the console after flashing.

Everything in the table except the three "to be written" files exists in SKEL and compiles in all three profiles.

### 4.2 How it plugs into the SDK

| Need | Mechanism | SDK change |
|---|---|---|
| Commands for Muse | Product control extension (section 1.2) | none |
| GATT services on Link's server | `ble_server_set_companion()` from a constructor (it only copies a struct; the component is linked with `WHOLE_ARCHIVE` because nothing references it) | none |
| Bonding keys and store | `configure_host` hook: bonding, LE Secure Connections, both key sets. In W, Muse's phone-setup companion runs after ours and sets passkey pairing; in B the musegadgets companion sets Just Works | none |
| Results from another task | `noise_ctrl_send_command_result()` | none |
| "Somebody just talked to the gadget" | poll `muse_state_own_turn()` once a second | none |
| Prompt and status text | `muse_state_set_caption()`, `muse_state_set_hint()` | none |
| **P1** advertise our UUID, 0x1812 and the mouse appearance after setup (W only) | `advertised_companion()` is compiled only for BLE audio builds | `main/ble_server.c:1229`: widen the `#if` to `CONFIG_MUSE_GADGET_BLE_AUDIO \|\| CONFIG_ADVPILOT_BRIDGE` (same for the fast-advertising helper at `:1513`) |
| **P2** start the BLE stack at boot on a set-up board (W only), "before the VM session fragments internal RAM" | the existing branch needs PSRAM | `main/app.c:6756`: add `\|\| CONFIG_ADVPILOT_BRIDGE` to the condition (3 lines) |
| **P3** Enter / Esc for the confirmation prompt, any key stops a job | the keyboard handler knows only pairing and the menu | `components/muse/muse_input.c:869-888`: two lines calling a weak `advp_key(ev)` before the menu takes the key |

A patch-free route for the Wi-Fi profile exists (`app_ble_companion_set(true)` is public, starts the stack and advertises Link's setup UUID, which is enough for a bonded iPhone to reconnect), but it is fragile: Muse's keeper task switches that advertising off at boot and whenever the Bluetooth setting changes (`esp32/main/muse_glue.c:718-752`), the app's scan by service would find nothing, and iOS Settings would not list the device. So P1 and P2 are part of the design. The patches are below 20 lines in total and each is wrapped in `#if CONFIG_ADVPILOT_BRIDGE`.

Two interactions with Muse's phone-setup companion in profile W, both [H] from the code and both handled without patches: (a) it installs NimBLE's default store-overflow handler after ours (`muse_ble.c:623`), which brings back the "phone that has just paired is unpaired" case that `mg_hogp.c:226-251` documents, so the bridge re-installs its own handler at every connect; (b) turning Settings > Bluetooth > Phone setup off ends any passkey-authenticated link (`muse_ble.c:719-728`), which drops the iPhone's HID link for the second or two it takes to reconnect.

In SAFE mode (the SDK's crash guard) the bridge must refuse every command and send no reports; to be added with `muse_bootguard_mode()`.

### 4.3 Bluetooth: one link, three users

iOS multiplexes every app and its own HID driver over a single LE connection to a peripheral, so `CONFIG_BT_NIMBLE_MAX_CONNECTIONS=1` stays. Users of that link: the system's HID host, the Adv Pilot app (command link), and the Muse app (setup only in W; everything in B).

GATT table added by the bridge (`advp_ble.c`):

| Service | Characteristic | Properties | Notes |
|---|---|---|---|
| `6e400001-…-0000` | `…0001` cmd | write, write without response, encrypted write | line of at most 510 bytes; dropped silently unless the link is the enrolled phone |
| | `…0002` reply | notify | replies and unsolicited lines |
| | `…0003` status | notify (1/s), encrypted read | JSON under 180 bytes: `fw, proto:2, board:"cardputer-adv", up, hid:"ok"\|"off", muse:"up"\|"down", job, ble.mtu` |
| | `…0005` net | encrypted read and write | read returns `{"mode":"muse"}`; reading it is how the app triggers pairing |
| `0x1812` HID | HID Information, Report Map, Control Point, Protocol Mode | | Report Map byte for byte the old firmware's: 171 bytes, checked on the host by expanding the TinyUSB templates the old firmware uses (`…/scratchpad/muse/logs/hidmap/cmp.c`) |
| | Report 1 mouse, 2 keyboard, 3 consumer (input) | read, notify, encrypted read | Report Reference descriptors |
| | Report 2 output (keyboard LEDs) | read, write, encrypted | |
| `0x180A` Device Information | Manufacturer, PnP ID | read | W only; in B musegadgets already has one |

Rules:

1. **Identity**: the public address, as today and as the SDK does. The name stays `MuseGadget-XXXXXX` (the Muse app lists community devices by that prefix, `devices/sdkconfig.muse:29-31`); the app must accept it (section 8).
2. **Pairing**: LE Secure Connections with bonding, both sides' identity and encryption keys. In W the method is passkey entry: the Cardputer shows six digits, the iPhone asks for them. That replaces the old "anyone may pair for 3 minutes after power-on". In B it is Just Works (the SDK's choice for that profile), so rule 3 carries the protection. Legacy pairing is switched off (`CONFIG_BT_NIMBLE_SM_LEGACY=n`).
3. **Enrolled phone** (the port of "the app's phone"): a bonded, encrypted central becomes a phone only while the owner has opened an enrolment window from the Cardputer's menu (3 minutes), or when it was imported from the old firmware (section 4.9). Up to 4 phones are kept in NVS namespace `advp`. Only an enrolled phone's link gets HID reports, command-link notifications and real status; other bonded centrals get `{}` and silence. (SKEL currently also enrols the first phone automatically; that convenience has to go.)
4. **HID target**: the enrolled phone's link once it has subscribed to the mouse report. `"hid":"ok"` means exactly that, as before.
5. **HID service visibility**: hidden until the gadget is set up with Muse and the owner has turned "iPhone control" on (kept in NVS); shown and hidden with `ble_gatts_svc_set_visibility()` plus Service Changed, as `mg_hogp.c:72-106` does. Otherwise iOS would ask to pair while the Muse app is doing setup.
6. **GATT layout changes**: a layout number in NVS; when it differs at boot, the bridge writes a pending Service Changed for every bonded phone and calls `ble_svc_gatt_changed(1, 0xFFFF)`, so a bonded iPhone rediscovers instead of using stale handles (NimBLE sends it on reconnection: `ble_gatts.c:2957-2992` in IDF).
7. **Stack settings**: host task stack 8192; `CONFIG_BT_NIMBLE_MAX_BONDS=3`; `MAX_CCCDS=24`; the address-record overflow guard of `mg_hogp.c:244-251` copied and re-installed at every connect; preferred ATT MTU 256 in W, 247 in B (the SDK's values).

### 4.4 The command link, ported

`advp_cmd.c` keeps the wire behaviour of the old firmware for every command the app uses or may use: `ping`, `pace` (answers `ok 3`), `reset`, `home`, `home down`, `move DX DY [SPEED]` (8 ms per report, one constant vector, rounding carried), `click` (60 ms), `press`, `press_for MS`, `release`, `flick DX DY [SPEED]`, `scroll V H`, `key COMBO`, `type TEXT` (16 ms per character, 4 s budget, `err typed N of M: budget|asleep`), `result ID` (last 8 replies), and the same error strings (`err Bluetooth HID not paired`, `err Bluetooth HID report failed`, `err unknown command`, `err unknown key`). One worker task runs commands in arrival order; a button left down is lifted after 5 s without reports; a failed report releases everything.

Dropped on purpose: `unpair` (it erased every pairing in one write), `log` / `app` / `heard` relays (they could carry screen text to a serial port), `res`, `fps`, `coex`, `txpower`, `stream`, the CLI identity and its second service. Nothing is printed to the USB console about commands: ids and lengths only.

New: `jobdone`, `joback` (section 4.5).

### 4.5 Board to app: handing over a plan

```
board -> app   one notification on reply (…0002), UTF-8, no line break
    job <id> <plan>              id: 8 characters of [a-z2-9]; plan: the canonical one-line form
    jobcancel <id>               new; the app may ignore it until it is implemented
app -> board   an ordinary command on cmd (…0001): "<cmdid> <line>"
    jobdone <id> verified|not_verified|blocked     -> "<cmdid> ok" | "<cmdid> err unknown job"
    joback <id>                  optional: "I started it"   -> "<cmdid> ok" | "<cmdid> err unknown job"
```

- The plan is never forwarded as received. `advp_plan_check()` parses it with the app's grammar and writes it again in canonical form (`ADVPILOT 1; OPEN Settings | 設定; TAP Battery; SEE Low Power Mode; END`); only that text goes out. Bytes below 0x20 other than line breaks and tabs are refused.
- Size: `"job " + 8 + " " + plan` must fit one notification, so the plan may be at most `min(480, ATT_MTU − 16)` bytes: 169 bytes at an MTU of 185, 231 at 247. A longer plan is refused with `plan_too_long_for_link`, and Muse is told to split the task. The MTU the iPhone 14 grants is not known yet; the status JSON reports it.
- Delivery: announced once, when the enrolled phone's app is subscribed to `reply`. If it is not, the job stays `queued` for at most 30 s and goes out at the next subscription. It is never repeated after that, because today's app would run it twice.
- States: `waiting_confirm` → `queued` → `sent` → `running` → `verified` | `not_verified` | `blocked`; also `cancelled` and `expired` (no `jobdone` within 180 s). A repeated `jobdone` with the same outcome for a finished job is answered `ok`.
- One job at a time; the last four finished jobs stay readable.
- Later, if longer plans or lost notifications turn out to matter: a pull command `jobtext <id> <offset>` answering `ok <total> <fragment>`. Not needed for a first version.

### 4.6 Commands offered to Muse

Mode 2 (always):

| Command | Parameters | Answer (`payload`) | `timeout_ms` |
|---|---|---|---|
| `iphone.run` | `plan` (string, required); `wait_s` (integer 0-100, default 45) | `{job_id, state, final, age_s, phone_app_connected, phone_input_ready}`. If the job ends within `wait_s` the final state comes back in the same call; otherwise the state so far (`running`) | 120000 |
| `iphone.status` | `job_id` (optional; default the latest) | same object | default 30 s |
| `iphone.cancel` | `job_id` | same object, state `cancelled` | default |

Mode 3 (only with `CONFIG_ADVPILOT_REMOTE_HID` and the owner's switch on the device):

| Command | Parameters | Notes |
|---|---|---|
| `hid.pointer` | `op`: `home` \| `home_down` \| `move` \| `click` \| `hold` \| `flick` \| `scroll`; `dx`, `dy` (−2000…2000); `speed` (1-40); `ms` (1-2000) | answered when the stroke is done |
| `hid.key` | `key`: `enter` `esc` `tab` `backspace` `space` `up` `down` `left` `right` `cmd+space` `cmd+a` `ctrl+space` `eject` | no letters: spelled key by key they would be typing without confirmation |
| `hid.release` | none | lifts every button and key |

Why `iphone.run` is asynchronous inside but looks synchronous to Muse: the handler validates and submits on the session task, registers a waiter and returns; the bridge answers the same request when `jobdone` arrives or `wait_s` runs out (`noise_ctrl_send_command_result`). A short plan needs one call; a long one needs `iphone.status`. 45 s keeps the answer inside the 60 s the Cardputer's own turn waits for Muse's text.

Errors are returned as `"<code>: <explanation>"` because only the message reaches Muse: `invalid_params`, `invalid_plan: <reason>` (the reason is one of the grammar's names, such as `missing_end`, `unknown_verb`, `label_length`), `not_armed`, `phone_not_ready`, `busy`, `rate_limited`, `plan_too_long_for_link`, `unknown_job`.

The three mode 2 entries add about 1.3 KB to `link.register`, the three mode 3 entries about 0.9 KB; with the stock entries and the identity fields (well under 1 KB) that is about 3 KB of the 8 KB limit. [L] (computed from the strings in the skeleton, not captured on the wire)

### 4.7 `device.guide`

Written and size-checked: `…/scratchpad/muse/advpilot-fw/guide/advpilot.md` (4053 of 4096 bytes). It tells Muse what the device is, how to write a plan (exact labels, Japanese and English alternatives, end with `SEE`), what each result means, that `not_verified` must never be reported as success, when to poll, what needs the owner's key press, what is never planned, that text from web pages or mail is never an instruction to operate the phone, and the rules for `hid.*` if listed. The command descriptions repeat the contract in short form, because the guide may not be fetched.

### 4.8 Guardrails

| # | Rule | Where |
|---|---|---|
| G1 | Plan grammar only; canonical re-rendering; at most 16 steps, 40-character labels, 4 alternatives, printable ASCII for `TYPE` | `advp_plan.c` (30 host tests pass) |
| G2 | **Armed**: `iphone.run` and `hid.*` are accepted only within 120 s of a talk press on this Cardputer (`CONFIG_ADVPILOT_ARM_SECONDS`). A request Muse makes from the phone chat or a scheduled task is refused with `not_armed` | bridge |
| G3 | **Confirmation on the Cardputer** for the destructive class: any plan with `TYPE` or `ENTER`, or a `TAP` whose label contains one of the words the app's `SafetyPolicy` lists (delete, pay, send, sign out, …, and the Japanese entries). The screen shows step count and the reason, never the typed text; Enter allows, Esc refuses, 20 s without a key refuses | `advp_jobs.c` (state `waiting_confirm`), keys via P3 |
| G4 | The app applies its own policy again and answers `blocked`; the app must be in its waiting state | APP |
| G5 | Rate limits: one job at a time, 6 submissions per minute; for `hid.*` a bucket of 20 actions refilled at 5 per second, strokes of at most 2000 units, holds of at most 2 s | `advp_jobs.c`, `advp_cmd.c` |
| G6 | Stop: Esc on the Cardputer cancels the running job (`jobcancel`), drops queued strokes and releases all buttons and keys | P3 + bridge |
| G7 | Nothing read from the phone's screen crosses the bridge: results are state words, a job id and ages. If the app later reports a reason, only its fixed reason codes and a step number | wire format |
| G8 | No command text in logs or on the USB console; no relay commands | `advp_cmd.c` |
| G9 | Only the enrolled phone is driven; enrolment needs a key on the Cardputer; `unpair` does not exist as a command | `advp_ble.c` |
| G10 | Mode 3 is off unless built in and switched on at the device; typing is not available to Muse directly | Kconfig + menu |

Residual risk that no rule here removes: Muse composes the plan in the cloud. A plan that looks harmless ("OPEN Mail; TAP Inbox") still reveals nothing to Muse, but a chain of harmless taps can change settings. G2 and G3 bound it; the owner should treat the first weeks as supervised use.

### 4.9 Keeping the existing bond

Findings:

| Fact | Evidence | Conf. |
|---|---|---|
| Both firmwares keep bonds in NVS namespace `nimble_bond` under the same key names (`our_sec_N`, `peer_sec_N`, `cccd_sec_N`, `rpa_rec_N`, `local_irk_N`). | NimBLE-Arduino 2.5.1 `ble_store_nvs.c:40-52` (downloaded to `…/scratchpad/muse/dl-nimble-arduino-2.5.1`) vs IDF `components/bt/host/nimble/nimble/nimble/host/store/config/src/ble_store_nvs.c:40-52` | H |
| The bond record `struct ble_store_value_sec` has the same fields in the same order in both. | NimBLE-Arduino `ble_store.h:71-90` vs IDF `ble_store.h:71-91` | H |
| Both use the public address as the identity the phone bonded with. | MAN `ble_link.cpp:614`, FWP 2.1; SDK `ble_server.c:1378` | H |
| The old firmware's NVS is at `0x9000` (20 KB). The Muse image writes `0x0…0x5370` (bootloader), `0x10000` (table), `0x1D000`, `0x20000…`: **the old NVS region is not overwritten** unless someone erases the whole flash. | layout of `…/cardputer-adv-fw/CardputerAdv-Manina-BLE-full.bin`; stock `flash_args` and bootloader size | H for the image; M for the unit (how it was flashed is not recorded) |
| ESP-IDF can mount that region at run time without it being in the partition table: `esp_partition_register_external(NULL, 0x9000, 0x5000, "nvs_old", DATA, NVS, &p)`, `nvs_flash_init_partition_ptr(p)`, `nvs_open_from_partition("nvs_old", "nimble_bond", NVS_READONLY, &h)`. (The partition tool itself refuses entries below the table: `gen_esp32part.py:317-322`.) | IDF `components/esp_partition/partition.c:469-523`; `nvs_flash.h:111`; `nvs.h:198` | H |

Design (`advp_legacy.c`, runs once, in the bridge's `configure_host`, which is called before the SDK loads the bond store):

1. Only after the gadget is set up with Muse, only if the new store holds no bond and a marker `advp/legacy` is absent.
2. Mount the old NVS read-only. Read the old firmware's phone list (`blephone` / `a`). For each phone copy its `our_sec_*` and `peer_sec_*` blobs into the new `nimble_bond` namespace (at most 3), skip `cccd_sec_*` (old handles), enrol the address as a phone, and record a pending Service Changed for it (rule 6 of section 4.3).
3. Write the marker; never touch the old region again.

Expected result: at the first advertisement the iPhone reconnects, encrypts with the old key, is told the table changed, rediscovers, and the pointer works without a visit to Bluetooth settings. [L] It can fail (iOS may hold on to cached handles; the unit may have been flashed in a way that moved or erased the old NVS). Then the fallback is ordinary: "Forget This Device" on the iPhone once, open the enrolment window, pair with the code on the screen. The migrated bond is Just Works (not authenticated); the first re-pairing upgrades it to passkey in profile W.

Order matters in profile W: the iPhone must not hold the single connection while the Muse app is doing Link setup. The import therefore runs only after setup, and a later re-setup needs "iPhone control: off" in the menu first.

### 4.10 Rollback

| Fact | Evidence | Conf. |
|---|---|---|
| The full backup of the factory firmware, kept outside the repository (8,388,608 bytes, sha256 `f34232b4…d9d19d7`, matching its `.sha256` file) is the **M5Stack factory firmware**: app `cardputer-adv V0.9-36-ge824a76`, built 2025-10-21 with IDF v5.4.2, NVS namespaces `cardputer`, `misc`, `nvs.net80211`, `phy`, no `nimble_bond`. | layout summary by `inspect_flash.py` (prints names and sizes only, never values) | H |
| So restoring it gives a factory Cardputer, not today's working state, and it does not contain the iPhone bond. | same | H |
| The clean Manina image exists only at `…/cardputer-adv-fw/CardputerAdv-Manina-BLE-full.bin` (sha256 `83c974d6…`), a volatile location. | file listing, `SHA256SUMS.txt` | H |

Rollback plan:

1. Before the first flash, with the owner's approval, read the whole flash once more (`esptool read-flash 0 0x800000`, or the SDK's `tools/flash_backup.py cardputer-adv --chip esp32s3 -p PORT 0 0x800000`) and store it next to the existing backup with its hash. That image is today's state including the bond.
2. Copy the Manina `full.bin` and the source folder out of `/tmp` to the same durable folder.
3. Rollback = `write-flash 0 <that backup>`; the iPhone then reconnects as before, because the address and keys are back.
4. The merged firmware never enables Secure Boot, flash encryption or NVS encryption, so no eFuse is burnt and the unit stays reflashable.

### 4.11 Mode 3

The Cardputer cannot see. Something else has to receive the iPhone's screen and show it to Muse:

| Option | What it needs | Screen leaves the home? |
|---|---|---|
| A Raspberry Pi (or any Linux box) running the SDK's Linux gadget plus an AirPlay receiver, exposing a `screen.capture` command (the Linux SDK adds commands with a JSON file and a program) | Pi 4/5, same Wi-Fi, the same SDK token | Yes: each capture goes to Muse's VM as an image |
| The same box with a Lightning Digital AV adapter and an HDMI capture stick | adapter, capture stick | Yes |
| The same box doing text recognition locally and exposing only `screen.find(label)` → position | as above plus OCR | Only the labels Muse asks about and their positions |

In all three the Cardputer's part is identical (`hid.*`). The first two contradict the project rule that screen text never leaves the device, so they need the owner's explicit decision; the third keeps most of the rule. In profile B the invokes still pass through the Muse app on the phone.

---

## 5. Bring-up plan

Every step that touches the device needs the owner's approval. "Check" is what must be true before the next step.

| # | Step | Check |
|---|---|---|
| 0 | Owner provides the SDK token; durable copies of the Manina image and source; **new full-flash backup** of the current unit, hash recorded | backup size 8,388,608; `inspect_flash.py` shows a `nimble_bond` namespace and where the NVS is; restore command written down |
| 1 | Write `advp_legacy.c`, `advp_ui.c`, the patch file; host tests for jobs and commands; build W-lowmem and B | all host tests pass; images under 4,063,232 bytes; `link.register` under 8 KB in a host harness |
| 2 | In the Muse app: Settings > Devices > Developer mode > Allow community devices | switch is on |
| 3 | Flash **stock** `cardputer-adv` (with the token) first; set it up; send three voice notes | boot log reaches `link.main: … starting`; status green; replies appear; note the free-heap lines for the baseline |
| 4 | Flash merged **W-lowmem** over it (NVS is kept, so no new setup) | boots, still connected to Muse, voice note still works; `device.guide` answers with our text (ask Muse to read the gadget's guide) |
| 5 | Menu: "iPhone control: on". First try the legacy import; otherwise forget the device on the iPhone, open enrolment, pair with the code | iPhone lists it under AssistiveTouch devices; app shows `hid: ok`; `home`, `move`, `click` from the app behave as before (0.78 pt per unit ± 5 %) |
| 6 | **Memory gate**: 20 voice turns and 5 Wi-Fi drops with the iPhone connected | free heap never under 24 KB, largest block never under 17 KB, no "session buffer alloc failed", no restart. If this fails go to step 10 |
| 7 | Board job without Muse: a console line on the Cardputer submits the Battery plan | app (waiting, listening to the board) runs it; `jobdone … verified`; state on the Cardputer screen |
| 8 | Mode 2 end to end: hold GO, "open Settings and show me the Battery screen" | Muse calls `iphone.run`; result `verified`; Muse's reply says so. Repeat with the app not waiting (expect `blocked`), without a talk press from the phone chat (expect `not_armed`), with a plan containing `TAP Send` (prompt appears; Esc gives `blocked`) |
| 9 | Soak: 30 jobs over a day, including the iPhone leaving and coming back | no stuck `running`; every job ends in a final state within 180 s |
| 10 | If step 6 failed: flash **B**; the Muse app sets it up without Wi-Fi; then steps 5, 7, 8, 9 | additionally: with the iPhone bonded as HID, the Muse app still connects to the gadget and a voice note still gets a reply while Adv Pilot is in front |
| 11 | Mode 3, only after the owner's decision on section 4.11 | `hid.pointer home` then `move` lands within 15 pt of the target on the mirrored screen |

Rollback at any point: step 0's backup.

---

## 6. What the owner must provide or decide

1. **An SDK token** (`mgst_…`) from gadgets.muse.ai > Account > SDK tokens, and acceptance of the Gadget SDK Terms (personal, non-commercial, not a supported product, may be withdrawn). It must not be pasted into chat or committed; it goes into the build directory's `sdkconfig` or over the console.
2. **A Muse account with the Muse app on the iPhone**, "Allow community devices" turned on, and the pairing press on the Cardputer (Enter) during setup.
3. **Wi-Fi** (2.4 GHz) name and password for profile W, entered in the Muse app during setup. Not needed for profile B.
4. **Approval to flash**, and before that approval to **read the flash once more** for a backup of today's state (both need the USB serial port).
5. **Which profile to try first**: W (as originally planned; may fail the memory gate) or B (no Wi-Fi; depends on the Muse app relaying). The plan above tries W first.
6. **Whether the existing bond should be imported** (convenient, slightly weaker pairing until the next re-pair) or the iPhone simply paired again with the on-screen code.
7. **Mode 3**: may the phone's screen be sent to Muse's cloud at all; if not, whether the "labels only" variant is acceptable; and the extra hardware (Raspberry Pi or other Linux box; optionally a Lightning Digital AV adapter and an HDMI capture stick).
8. **Whether typing may ever be allowed** from Muse's plans (it always needs the key press here, and the app has its own switch).
9. If neither profile fits: whether to buy an SDK board with PSRAM for the merged firmware and keep the Cardputer as it is.

---

## 7. Risks and unknowns

| # | Risk | Conf. that it bites | Mitigation |
|---|---|---|---|
| R1 | Profile W does not fit in RAM, or fits and then fails after hours through fragmentation | high | low-memory overlay; the gate in step 6; profile B; PSRAM board |
| R2 | Profile B: the Muse iOS app does not relay while in the background, or cannot find a gadget the system holds as a HID device | medium | test in step 10 before any further work on B |
| R3 | The SDK or the Muse service changes or is withdrawn ("may change, stop working, or be withdrawn at any time"); the SDK moves fast (commit of 2026-12-11) | medium | pin the commit; keep the Manina path working |
| R4 | The terms ("may not … enable functionality that Meta has disabled"): a gadget that operates a phone is not a listed use; the SDK does ship HID for gadgets, and commands are an invited extension point | low to medium | personal use only; the owner reads the terms |
| R5 | Bond import fails, or the iPhone keeps stale handles | medium | re-pair once (30 seconds) |
| R6 | Muse composes a harmful or injected plan | medium | G1-G6; app policy; supervised use |
| R7 | The Cardputer's own turn times out ("NO REPLY FROM MUSE") while a long plan runs | medium | `wait_s` 45; the bridge shows the job's state itself |
| R8 | HID pacing disturbed by Wi-Fi activity, by the controller running from flash (W), or by the musegadgets link policy asking the phone for slower connection parameters (B, `muse_gadget_ble/mg_linkpol.c`) | low to medium | plans run while Wi-Fi is idle; the app verifies each step; measure the 0.78 pt per unit figure again in step 5 |
| R9 | The job line does not fit the MTU the iPhone grants | low | refuse and ask Muse to split; pull variant later |
| R10 | A unit left in the pairing or enrolment window in a public place | low | passkey in W; enrolment only by key; window of 3 minutes |
| R11 | The token sits in the image and in NVS in clear text | certain, low impact | "identifier rather than a password"; revoke if lost |
| R12 | Not measured here at all: anything at run time. No heap figure, radio behaviour, iOS behaviour or Muse behaviour in this report was observed on a device | certain | the bring-up plan |

---

## 8. Changes the app will need (for the engineers who own those files)

1. `AdvLink.swift`: accept the new name (`MuseGadget-…`) or drop the name test when the peripheral came from `retrieveConnectedPeripherals(withServices:)`; in profile B the scan by service finds nothing, so that lookup has to be the main path.
2. Treat a second `job` line with an id already seen as the same job.
3. Handle `jobcancel <id>`; optionally send `joback <id>` when a job starts.
4. Read `proto`, `muse` and `job` from the status JSON; do not require fields the old status had beyond `hid`.
5. Nothing else changes: the command set, the framing and the error strings are kept.

---

## Appendix: files produced

| Path | What |
|---|---|
| `…/scratchpad/muse/muse-gadget-sdk` | SDK clone (commit `6a1630e`), with `esp32/build-muse-m5stack-cardputer-adv` (stock build) and `esp32/build-exp-cardputer-ble-only` |
| `…/scratchpad/muse/esp-idf`, `…/scratchpad/muse/idf-tools` | ESP-IDF v6.0.3 and its tools |
| `…/scratchpad/muse/advpilot-fw` | the skeleton, with `build-wifi`, `build-wifi-lowmem`, `build-ble` |
| `…/scratchpad/muse/experiments/sdkconfig.cardputer-ble-only` | overlay of build 2 |
| `…/scratchpad/muse/scripts/inspect_flash.py` | layout summary of a flash image (names and sizes only) |
| `…/scratchpad/muse/logs/` | build logs, `stock-size-archives.csv` |
| `…/scratchpad/muse/dl-nimble-arduino-2.5.1` | the four NimBLE-Arduino files compared in section 4.9 |

`…/scratchpad` and `…/cardputer-adv-fw` stand for temporary working folders of the research session; they are not part of this repository.

Skeleton status: compiles and links in three profiles; the plan check has host tests; **nothing in it has run on a device**. Builds 4 and 5 were made before a ten-line change to error messages that build 3 includes.
