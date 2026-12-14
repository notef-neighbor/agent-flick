# Sources/Core

作成日: 2026-12-13

**目的:** 画面にも Bluetooth にも依存しない判定ロジック。`Foundation` と `CoreGraphics` だけで書き、
Mac 上の `bash Scripts/test.sh` で単体テストする（`Scripts/check-project.py` が import を見張る）。

| ファイル | 中身 |
|---|---|
| `PilotIO.swift` | 層の境目の型と約束（画面の読み取り結果、Cardputer・画面・時計の protocol）、文字の照合 |
| `PilotPlan.swift` | 手順の書式（読み取り・書き出し）と安全ルール |
| `ScreenRules.swift` | 読み取った文字の位置から「ホーム画面か」「検索が開いているか」「どれを押すか」を決める |
| `PointerModel.swift` | ポインタの調整（着地点からの当てはめ）、移動量の計算、画面上のポインタの見つけ方 |
| `ShareStartup.swift` | 共有準備の分岐、シートの表示判定、自動クリックが外れたかの判定、停止表示の位置の安定性と範囲の判定、共有ボタンの登録値と表示条件の照合、シート外を押せる範囲、待機継続と操作可能の判定 |
| `SavedCalibration.swift` | ポインタの調整結果を次の起動へ持ち越す形（同じ画面の大きさの時だけ使う） |
| `PlanExecutor.swift` | 手順を 1 手ずつ、画面で確かめながら実行する（進行・文字探し・結果の確認・戻る／スクロール） |
| `PlanExecutor+Apps.swift` | ホーム画面へ戻る、検索からアプリを開く |
| `PlanExecutor+Click.swift` | ポインタを文字の上に乗せ、押す直前に「文字がまだそこにあるか」を確かめてからクリックする |
| `BoardJob.swift` | Cardputer 自身から届く指示の形 |
| `AgentFace.swift` | 浮かぶ Agent の顔（目・口・輪・決まった短い言葉）、ライブアクティビティ用の静止表情と、小窓のボタン 1 つの意味（話す・送る・止める） |
| `TalkCue.swift` | 丸ボタンのその場で操作・前面で準備・録音不可の判定、状態ごとの案内とバナーのタイミング、音量の段階 |
| `MuseVoice.swift` | 「話しかける」の中身: Muse へ送る音声メモの形（WAV を base64 で）、返事の行の読み方、話し終わりの判定 |
| `ProbeLogic.swift` | 基板への命令と応答の形、色の割合、画面を縮めた明るさの格子 |
