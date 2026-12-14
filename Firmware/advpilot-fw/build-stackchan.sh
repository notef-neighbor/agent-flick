#!/usr/bin/env bash
# Build, backup, flash, or provision SDK token for M5Stack Stack-Chan (CoreS3 Edition)
# running Muse Gadget SDK + AgentFlick / Adv Pilot BLE HID bridge.
#
# Usage:
#   MUSE_SDK=/path/to/muse-gadget-sdk/esp32 ./build-stackchan.sh build [build-dir]
#   ./build-stackchan.sh backup <serial-port> <output-bin>
#   MUSE_SDK=/path/to/muse-gadget-sdk/esp32 ./build-stackchan.sh flash <serial-port> [build-dir]
#   ./build-stackchan.sh flash-tts <serial-port>      (sanoTTS-jp weights + dictionary, for spoken replies)
#   ./build-stackchan.sh set-token <serial-port> <mgst_token>
set -euo pipefail
cd "$(dirname "$0")"

cmd="${1:-build}"
default_build="/tmp/advpilot-fw-build-stackchan"

case "$cmd" in
build)
    : "${MUSE_SDK:?Set MUSE_SDK to muse-gadget-sdk/esp32}"
    build_dir="${2:-$default_build}"
    if [ ! -f dev_signing_key.pem ] && [ -f "$MUSE_SDK/dev_signing_key.pem" ]; then
        cp "$MUSE_SDK/dev_signing_key.pem" dev_signing_key.pem
    fi
    if [ ! -f partitions_muse.csv ] && [ -f "$MUSE_SDK/partitions_muse.csv" ]; then
        cp "$MUSE_SDK/partitions_muse.csv" partitions_muse.csv
    fi
    # Changes this firmware needs inside the SDK (patches/README.md). Each is applied once; an SDK that
    # already has it is left alone, and one it no longer fits stops the build.
    for patch in patches/*.patch; do
        [ -f "$patch" ] || continue
        if git -C "$MUSE_SDK/.." apply --reverse --check "$PWD/$patch" 2>/dev/null; then
            continue
        fi
        git -C "$MUSE_SDK/.." apply "$PWD/$patch" || { echo "SDK に $patch を当てられません（SDK の版を確認）" >&2; exit 1; }
        echo "applied $patch"
    done
    idf.py -B "$build_dir" \
        -DIDF_TARGET=esp32s3 \
        -DMUSE_SDK="$MUSE_SDK" \
        -DSDKCONFIG="$build_dir/sdkconfig" \
        -DSDKCONFIG_DEFAULTS="$MUSE_SDK/sdkconfig.defaults;$MUSE_SDK/devices/sdkconfig.muse;$MUSE_SDK/devices/sdkconfig.muse-m5stack-stackchan;$PWD/sdkconfig.advpilot;$PWD/sdkconfig.advpilot-stackchan" \
        build
    idf.py -B "$build_dir" size
    ;;
backup)
    port="${2:?Usage: $0 backup <serial-port> <output.bin>}"
    out="${3:?Usage: $0 backup <serial-port> <output.bin>}"
    mkdir -p "$(dirname "$out")"
    esptool.py --chip esp32s3 --port "$port" --baud 460800 read_flash 0 0x1000000 "$out"
    shasum -a 256 "$out"
    ;;
flash)
    : "${MUSE_SDK:?Set MUSE_SDK to muse-gadget-sdk/esp32}"
    port="${2:?Usage: $0 flash <serial-port> [build-dir]}"
    build_dir="${3:-$default_build}"
    idf.py -B "$build_dir" -p "$port" flash
    ;;
flash-tts)
    # sanoTTS-jp's weights and dictionary into the "model" and "dict" partitions (partitions_muse_tts.csv).
    # The app's own flash (above) has to have written that table first.
    port="${2:?Usage: $0 flash-tts <serial-port>}"
    ./fetch-sanotts.sh
    a=third_party/sanotts-assets
    esptool.py --chip esp32s3 --port "$port" --baud 921600 write_flash \
        0x830000 "$a/saanotts-jp-v4-int8.bin" 0x8D0000 "$a/k1-dict-228000-8mb.bin"
    ;;
set-token)
    port="${2:?Usage: $0 set-token <serial-port> <mgst_token>}"
    token="${3:?Usage: $0 set-token <serial-port> <mgst_token>}"
    python3 - "$port" "$token" <<'PY'
import sys, time, serial
port, token = sys.argv[1], sys.argv[2]
s = serial.Serial(port, 115200, timeout=1)
time.sleep(1.0)
s.write(f">sdk_token={token}\n".encode())
time.sleep(1.2)
print(s.read_all().decode(errors="replace"))
s.close()
PY
    ;;
*)
    echo "Usage: $0 build [build-dir] | backup <port> <out.bin> | flash <port> [build-dir] | flash-tts <port> | set-token <port> <mgst_token>" >&2
    exit 2
    ;;
esac
