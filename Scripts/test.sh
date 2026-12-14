#!/usr/bin/env bash
# Mac上で回るテスト: 全ソースの構文検査と、Sources/Core（画面・BLEに依存しない判定ロジック）の単体テスト。
# Tests/*Tests.swift は1ファイル=1実行ファイル。新しいテストはファイルを足すだけでよい。
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
python3 Scripts/check-project.py
# iOS の SDK で型まで検査する（署名も実機も不要）。iOS で使えない API は Mac 用の構文検査では見つからない。
ios_version="$(sed -n 's/.*IPHONEOS_DEPLOYMENT_TARGET = \([0-9.]*\);.*/\1/p' AdvPilot.xcodeproj/project.pbxproj | head -1)"
find Sources -name '*.swift' -print0 | xargs -0 xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -D DEBUG \
    -target "arm64-apple-ios$ios_version" -module-cache-path "$out/cache-ios"
find KeyboardExtension -name '*.swift' -print0 | xargs -0 xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -D DEBUG \
    -application-extension -target "arm64-apple-ios$ios_version" -module-cache-path "$out/cache-ios"
only="${1:-}"
status=0
for t in Tests/*Tests.swift; do
    name="$(basename "$t" .swift)"
    if [ -n "$only" ] && [ "$only" != "$name" ]; then continue; fi
    mkdir -p "$out/$name"
    cp "$t" "$out/$name/main.swift"
    if swiftc -module-cache-path "$out/cache" Sources/Core/*.swift Tests/Support/*.swift "$out/$name/main.swift" -o "$out/$name/run" && "$out/$name/run"; then
        echo "PASS $name"
    else
        echo "FAIL $name"; status=1
    fi
done
exit $status
