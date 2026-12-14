#!/usr/bin/env bash
# 実機でのビルド・インストール・起動・自動テストをまとめた入口。
# 署名や端末の値は環境ごとに違うので、Config/local.env（git 管理外。見本は Config/local.env.example）から読む。
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -f Config/local.env ]; then set -a; . Config/local.env; set +a; fi
need() { eval "[ -n \"\${$1:-}\" ]" || { echo "Config/local.env に $1 を書いてください（見本: Config/local.env.example）" >&2; exit 2; }; }
bundle="${ADVPILOT_BUNDLE_ID:-$(sed -n 's/.*PRODUCT_BUNDLE_IDENTIFIER = \([^;]*\);.*/\1/p' AdvPilot.xcodeproj/project.pbxproj | head -1)}"
derived="${ADVPILOT_DERIVED:-$PWD/build}"
sign() {
    need ADVPILOT_TEAM
    printf '%s\n' "DEVELOPMENT_TEAM=$ADVPILOT_TEAM"
    if [ -n "${ADVPILOT_PROFILE:-}" ]; then
        printf '%s\n' "CODE_SIGN_STYLE=Manual" "CODE_SIGN_IDENTITY=${ADVPILOT_SIGN_IDENTITY:-Apple Development}" "PROVISIONING_PROFILE_SPECIFIER=$ADVPILOT_PROFILE"
    fi
    # 画面収録の entitlement を含まないプロファイルで署名するとき用。
    if [ "${ADVPILOT_NO_ENTITLEMENTS:-0}" = 1 ] && [ "${1:-app}" = app ]; then printf '%s\n' "CODE_SIGN_ENTITLEMENTS="; fi
}
app_path="$derived/app/Build/Products/Debug-iphoneos/AdvPilot.app"
case "${1:-}" in
build)
    IFS=$'\n' read -r -d '' -a args < <(sign app && printf '\0')
    xcodebuild -project AdvPilot.xcodeproj -scheme AdvPilot -configuration Debug -destination generic/platform=iOS \
        -derivedDataPath "$derived/app" "${args[@]}" build | grep -E "error:|warning: unre|BUILD (SUCCEEDED|FAILED)" \
        || { echo "ビルドに失敗しました。前のビルドのアプリは使いません" >&2; exit 1; }
    [ -d "$app_path" ]
    [ -d "$app_path/PlugIns/AgentFlickKeyboard.appex" ] || { echo "AgentFlickKeyboard.appex が埋め込まれていません" >&2; exit 1; }
    echo "Embedded extension verified: PlugIns/AgentFlickKeyboard.appex" ;;
install)
    need ADVPILOT_DEVICE
    xcrun devicectl device install app --device "$ADVPILOT_DEVICE" "$app_path" | grep -E "installed|rror" ;;
launch)
    need ADVPILOT_DEVICE; shift
    env_json="{"; sep=""
    for kv in "$@"; do env_json="$env_json$sep\"${kv%%=*}\":\"${kv#*=}\""; sep=","; done
    xcrun devicectl device process launch --device "$ADVPILOT_DEVICE" --terminate-existing --console \
        --environment-variables "$env_json}" "$bundle" ;;
pull)
    need ADVPILOT_DEVICE
    xcrun devicectl device copy from --device "$ADVPILOT_DEVICE" --domain-type appDataContainer --domain-identifier "$bundle" \
        --source "$2" --destination "$3" >/dev/null ;;
muse-stage)
    need ADVPILOT_DEVICE
    src="${2:-Config/muse-pairing.json}"
    [ -f "$src" ] || { echo "$src が見つかりません" >&2; exit 2; }
    xcrun devicectl device copy to --device "$ADVPILOT_DEVICE" --domain-type appDataContainer --domain-identifier "$bundle" \
        --source "$src" --destination "Library/Caches/muse-pairing.json" >/dev/null
    echo "Muse ペアリング情報を iPhone へ配置しました（次回の起動時にキーチェーンへ取り込みます）" ;;
uitest)
    need ADVPILOT_DEVICE; test_name="$2"; shift 2
    command -v xcodegen >/dev/null && (cd Automation && xcodegen generate >/dev/null)
    [ -d Automation/AdvPilotAutomation.xcodeproj ] || { echo "xcodegen が必要です（brew install xcodegen）" >&2; exit 2; }
    IFS=$'\n' read -r -d '' -a args < <(sign tests && printf '\0')
    runner_env=("TEST_RUNNER_ADVPILOT_BUNDLE_ID=$bundle")
    for kv in "$@"; do runner_env+=("TEST_RUNNER_$kv"); done
    env "${runner_env[@]}" xcodebuild test -project Automation/AdvPilotAutomation.xcodeproj -scheme AdvPilotUITests \
        -destination "id=$ADVPILOT_DEVICE" -derivedDataPath "$derived/uitests" "${args[@]}" \
        "PRODUCT_BUNDLE_IDENTIFIER=$bundle.uitests" "-only-testing:AdvPilotUITests/$test_name" 2>&1 \
        | grep -E "ADVPILOT-NOTE|error:|Test Case .*(passed|failed)|TEST (SUCCEEDED|FAILED)|Testing failed|encountered an error" | sed -E 's/^.*ADVPILOT-NOTE /  /' ;;
version)
    need ADVPILOT_DEVICE
    xcrun devicectl device info apps --device "$ADVPILOT_DEVICE" 2>/dev/null | grep -F "$bundle" ;;
*)
    echo "使い方: Scripts/device.sh build | install | launch [KEY=VALUE ...] | uitest <クラス/テスト名> [KEY=VALUE ...] | pull <端末内パス> <保存先> | version" >&2
    exit 2 ;;
esac
