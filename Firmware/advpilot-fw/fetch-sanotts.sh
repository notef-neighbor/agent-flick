#!/usr/bin/env bash
# sanoTTS-jp（ayutaz/sanoTTS-jp。コード MIT・Open JTalk 部分は修正 BSD、重みは LICENSE-MODEL.md、辞書は BSD）を third_party/ に取ってくる。
# 重みと辞書は git に入れない（重みの条件が再配布先に伝播するため。third_party/sanotts-assets/NOTICE*.txt を参照）。
set -euo pipefail
cd "$(dirname "$0")"
tag="v1.2.0"
commit="b98a08eb958dcb2c753d43ca8ecd165ae6e2a390"
src="third_party/sanoTTS-jp"
assets="third_party/sanotts-assets"
mkdir -p third_party "$assets"
if [ ! -d "$src/.git" ]; then
    git clone -q --depth 1 --branch "$tag" https://github.com/ayutaz/sanoTTS-jp.git "$src"
fi
[ "$(git -C "$src" rev-parse HEAD)" = "$commit" ] || { echo "$src が $tag ($commit) ではありません" >&2; exit 1; }
base="https://github.com/ayutaz/sanoTTS-jp/releases/download/$tag"
for f in saanotts-jp-v4-int8.bin k1-dict-228000-8mb.bin SHA256SUMS.txt NOTICE.txt NOTICE-dictionary.txt NOTICE-openjtalk.txt LICENSE-MODEL.md LICENSE-APACHE-2.0.txt; do
    [ -s "$assets/$f" ] || curl -fsSL -o "$assets/$f" "$base/$f"
done
(cd "$assets" && grep -E " (saanotts-jp-v4-int8.bin|k1-dict-228000-8mb.bin)$" SHA256SUMS.txt | shasum -a 256 -c -)
