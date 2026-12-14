#!/usr/bin/env bash
# 実機の自動テストを続けて回し、結果の一覧と、各回の実行の記録（手順番号・理由コード・数値だけ）を残す。
# iPhone を USB でつなぎ、ロックを外し、Cardputer の電源を入れてから実行する。1 項目あたり 1〜2 分。
#
#   bash Scripts/device-suite.sh <保存先フォルダ> all
#   bash Scripts/device-suite.sh <保存先フォルダ> root deep about
#
# 途中でこのファイルや Automation/UITests を書き換えない（回している最中のテストに混ざる）。
set -u
cd "$(dirname "$0")/.."
[ $# -ge 2 ] || { echo "使い方: Scripts/device-suite.sh <保存先フォルダ> all | <項目>..." >&2; exit 2; }
out="$1"; shift
mkdir -p "$out"; : > "$out/summary.txt"
everything="root deep about store click batbtn restart waitbtn relay forbid noapp nocheck"
[ "$1" = all ] && set -- $everything
failed=0
run() {
    name="$1"; shift
    bash Scripts/device.sh uitest "$@" > "$out/$name.log" 2>&1
    verdict=FAILED
    if grep -q "TEST SUCCEEDED" "$out/$name.log"; then verdict=passed; else failed=1; fi
    rm -f "$out/$name.trace.txt"
    bash Scripts/device.sh pull Library/Caches/autorun.txt "$out/$name.trace.txt" >/dev/null 2>&1
    echo "== $name: $verdict" >> "$out/summary.txt"
    grep -E "app says|relay:|click test|error:" "$out/$name.log" | sed 's/^/   /' >> "$out/summary.txt"
}
plan() { name="$1"; shift; run "$name" PilotUITests/testPlanFromEnvironment "$@"; }
for item in "$@"; do
    case "$item" in
    click)   run click PilotUITests/testPrepareAndClickTest ;;
    waitbtn) run waitbtn PilotUITests/testWaitByButton ;;
    restart) run restart PilotUITests/testWaitAgainRightAfterStopping ;;
    relay)   run relay PilotUITests/testWaitingAsksTheRelay ;;
    batbtn)  run batbtn PilotUITests/testBatteryByButton ;;
    root)    run root PilotUITests/testBatteryFromSettingsRoot ;;
    deep)    run deep PilotUITests/testBatteryFromDeepSettingsPage ;;
    about)   plan about "ADVPILOT_PLAN=ADVPILOT 1; OPEN Settings | 設定; TAP General | 一般; TAP About | 情報; SEE Model Name | 機種名; BACK; SEE About | 情報; END" \
                 ADVPILOT_EXPECT_APP=com.apple.Preferences ADVPILOT_EXPECT_TITLE=General ADVPILOT_EXPECT_NOTE=完了しました ADVPILOT_SETTLE_SECONDS=70 ;;
    store)   plan store "ADVPILOT_PLAN=ADVPILOT 1; OPEN App Store; SEE Today | Games | Apps | Arcade; END" \
                 ADVPILOT_EXPECT_APP=com.apple.AppStore ADVPILOT_EXPECT_NOTE=完了しました ADVPILOT_SETTLE_SECONDS=40 ;;
    forbid)  plan forbid "ADVPILOT_PLAN=ADVPILOT 1; OPEN Settings; TAP Reset; END" ADVPILOT_EXPECT_NOTE=安全のため ADVPILOT_SETTLE_SECONDS=15 ;;
    noapp)   plan noapp "ADVPILOT_PLAN=ADVPILOT 1; OPEN Zzqxnoapp; END" ADVPILOT_EXPECT_NOTE=検索結果にアプリが見つかりません ADVPILOT_SETTLE_SECONDS=40 ;;
    nocheck) plan nocheck "ADVPILOT_PLAN=ADVPILOT 1; OPEN Settings | 設定; TAP General | 一般; END" \
                 ADVPILOT_EXPECT_APP=com.apple.Preferences ADVPILOT_EXPECT_NOTE=確かめる手順 ADVPILOT_SETTLE_SECONDS=50 ;;
    *) echo "== $item: 知らない項目（$everything）" >> "$out/summary.txt"; failed=1 ;;
    esac
done
cat "$out/summary.txt"
exit "$failed"
