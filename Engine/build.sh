#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/go/bin:/usr/local/bin:$PATH"
export CGO_ENABLED=1
export CC="$(xcrun --sdk "$PLATFORM_NAME" -f clang)"
sdk="$(xcrun --sdk "$PLATFORM_NAME" --show-sdk-path)"
out="$BUILT_PRODUCTS_DIR/libSkyEngine.a"
mkdir -p "$BUILT_PRODUCTS_DIR"
inputs=()
for arch in $ARCHS; do
    case "$arch" in
        arm64) export GOARCH=arm64 ;;
        x86_64) export GOARCH=amd64 ;;
        *) exit 1 ;;
    esac
    case "$PLATFORM_NAME" in
        macosx) export GOOS=darwin; triple="$arch-apple-macos14" ;;
        iphoneos) export GOOS=ios; triple="$arch-apple-ios17" ;;
        iphonesimulator) export GOOS=ios; triple="$arch-apple-ios17-simulator" ;;
        *) exit 1 ;;
    esac
    lib="$BUILT_PRODUCTS_DIR/engine-$PLATFORM_NAME-$arch.a"
    if [[ -f "Prebuilt/$PLATFORM_NAME-$arch.a" ]] && shasum -a 256 --status -c "Prebuilt/$PLATFORM_NAME-$arch.sha256"; then
        lib="$PWD/Prebuilt/$PLATFORM_NAME-$arch.a"
    else
        if ! command -v go >/dev/null; then
            echo "error: Install Go 1.27.5 or later, or use the source archive with matching Apple silicon libraries."
            exit 1
        fi
        export CGO_CFLAGS="-target $triple -isysroot $sdk"
        export CGO_LDFLAGS="$CGO_CFLAGS"
        go build -mod=readonly -trimpath -ldflags="-s -w" -buildmode=c-archive -o "$lib" .
    fi
    inputs+=("$lib")
done
xcrun lipo -create "${inputs[@]}" -output "$out"
