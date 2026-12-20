#!/bin/bash
# Offline research only. No tap, player, microphone or network access.
set -euo pipefail
cd "$(dirname "$0")"
: "${ORT_ROOT:?Set ORT_ROOT to the absolute path of the ONNX Runtime 1.26.0 SDK}"
: "${STEM_MODEL:?Set STEM_MODEL to the absolute path of independent.onnx}"
python="${PYTHON:-python3}"
test -f "$ORT_ROOT/include/onnxruntime_cxx_api.h"
test -f "$ORT_ROOT/lib/libonnxruntime.1.26.0.dylib"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/decks-stems.XXXXXXXX")"
trap 'rm -f "$tmp/probe" "$tmp/vocals.onnx"; rmdir "$tmp"' EXIT

"$python" extract_vocals.py "$STEM_MODEL" "$tmp/vocals.onnx"
xcrun clang++ -std=c++17 -O3 -Wall -Wextra -isystem "$ORT_ROOT/include" \
  -L"$ORT_ROOT/lib" -Wl,-rpath,"$ORT_ROOT/lib" -lonnxruntime probe.cpp -o "$tmp/probe"

echo "Full model, one then two workers"
"$tmp/probe" "$STEM_MODEL" "${FULL_HOPS:-1200}"
echo "Vocals and backing, one then two workers"
"$tmp/probe" "$tmp/vocals.onnx" "${VOCAL_HOPS:-5000}" "$STEM_MODEL"
