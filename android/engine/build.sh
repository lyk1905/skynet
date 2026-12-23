#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ENGINE="$ROOT/Engine"
OUT="$ROOT/android/app/src/main/jniLibs"
NDK="${ANDROID_NDK_HOME:-${ANDROID_HOME:-$HOME/Android/Sdk}/ndk/27.2.12479018}"
PREBUILT="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"
export PATH="/usr/local/go/bin:${PATH}"
export CGO_ENABLED=1
mkdir -p "$OUT/x86_64" "$OUT/arm64-v8a"
cd "$ENGINE"
GOOS=android GOARCH=amd64 CC="$PREBUILT/x86_64-linux-android26-clang" \
  go build -mod=readonly -trimpath -ldflags="-s -w" -buildmode=c-shared -o "$OUT/x86_64/libskyengine.so" .
GOOS=android GOARCH=arm64 CC="$PREBUILT/aarch64-linux-android26-clang" \
  go build -mod=readonly -trimpath -ldflags="-s -w" -buildmode=c-shared -o "$OUT/arm64-v8a/libskyengine.so" .
cp "$OUT/x86_64/libskyengine.h" "$ROOT/android/app/src/main/cpp/libskyengine.h"
echo "Built Android engine libraries into $OUT"
