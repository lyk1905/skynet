#!/bin/bash
# Package only committed sources and reproducible, platform-specific archives.
set -euo pipefail
cd "$(dirname "$0")/.."
output="${1:?Pass an absolute path for the new zip}"
[[ "$output" = /* && ! -e "$output" ]] || exit 1
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git archive --prefix=skynet/ HEAD | tar -x -C "$work"
cd "$work/skynet/Engine"
mkdir Prebuilt
for platform in iphoneos iphonesimulator macosx; do
    PLATFORM_NAME="$platform" ARCHS=arm64 BUILT_PRODUCTS_DIR="$work/build" bash build.sh
    lib="Prebuilt/$platform-arm64.a"
    cp "$work/build/libSkyEngine.a" "$lib"
    shasum -a 256 *.go go.mod go.sum build.sh Bridge/* "$lib" > "Prebuilt/$platform-arm64.sha256"
done
cd "$work"
zip -q -r "$output" skynet
unzip -tq "$output"
