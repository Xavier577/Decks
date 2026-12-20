#!/bin/bash
# Local, noncommercial Apple Silicon test bundle only. Inputs stay outside Git.
set -euo pipefail
: "${ORT_ROOT:?Point ORT_ROOT to the extracted arm64 SDK}"
: "${STEM_MODEL:?Point STEM_MODEL to independent.onnx}"
: "${PYTHON:?Point PYTHON to the local ONNX environment}"
[[ "$(uname -m)" == arm64 ]] || { echo "Live stems require Apple Silicon" >&2; exit 1; }
frameworks="$1/Frameworks"
resources="$1/Resources"
sdk="$ORT_ROOT/lib/libonnxruntime.1.26.0.dylib"
[[ "$(shasum -a 256 "$sdk" | cut -d' ' -f1)" == 30afadcfc3c704f7671f8430d6252956651c1972373901d2be629da2e6a4d8ee ]] || {
  echo "Unexpected ONNX runtime build" >&2
  exit 1
}
"$PYTHON" script/bench/stems/extract_vocals.py "$STEM_MODEL" "$resources/vocals.onnx"
cp "$sdk" "$frameworks/libonnxruntime.1.dylib"
cp "$ORT_ROOT/LICENSE" "$resources/ONNXRuntime-LICENSE.txt"
cp "$ORT_ROOT/ThirdPartyNotices.txt" "$resources/ONNXRuntime-ThirdPartyNotices.txt"
cp "$(dirname "$STEM_MODEL")"/{WEIGHTS-LICENSE.md,MODEL_CARD.md} "$resources/"
cp script/bench/stems/README.md "$resources/StemCredits.md"
xcrun clang++ -std=c++17 -O3 -Wall -Wextra -Werror -mmacosx-version-min=14.2 \
  -dynamiclib -isystem "$ORT_ROOT/include" -L"$ORT_ROOT/lib" -Wl,-rpath,@loader_path \
  -Wl,-install_name,@rpath/DecksStems.dylib -framework Accelerate -lonnxruntime script/live-stems/LiveStems.cpp \
  -o "$frameworks/DecksStems.dylib"
codesign --force --sign - "$frameworks/libonnxruntime.1.dylib"
codesign --force --sign - "$frameworks/DecksStems.dylib"
