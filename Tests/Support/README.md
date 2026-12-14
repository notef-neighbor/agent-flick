# Tests/Support

作成日: 2026-12-13

**目的:** 各テスト（`Tests/*Tests.swift`）が共通で使う道具。`Scripts/test.sh` が全テストに一緒にコンパイルする。

| ファイル | 中身 |
|---|---|
| `Check.swift` | `expect` / `expectEqual` / `finish`。失敗しても続け、1 回の実行で壊れた決まりを全部出す |
| `SimPhone.swift` | 実行エンジンのテスト用の「iPhone の模型」。ホーム画面・検索・設定などの画面、ポインタの動き、画面の読み取りの遅れや読み違いを、実機で測った値で再現する。`PilotHands` / `PilotEyes` / `PilotClock` として `PlanExecutor` につなぐ |
