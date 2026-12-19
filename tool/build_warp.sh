#!/bin/bash
# Builds the WARP tunnel library (native/warp, written in Go) for the app:
#   iOS      packages/tdlib_native/ios/tdlib_native/Frameworks/ccgwarp.xcframework
#            (a static library for iPhone and for both simulator architectures)
#   Android  packages/tdlib_native/android/src/main/jniLibs/arm64-v8a/libccgwarp.so
#
# Needs Go 1.23 or newer, Xcode, and for Android the NDK the TDLib build uses
# (~/Library/Android/sdk/ndk/28.2.13676358). The Go modules it depends on
# (golang.zx2c4.com/wireguard and gvisor.dev/gvisor, pinned in native/warp/go.sum)
# are fetched by Go on the first run if this Mac does not have them yet.
# Takes about a minute.
#
# Usage:  ./tool/build_warp.sh [ios|android]     (both when no argument is given)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/native/warp"
WHAT="${1:-all}"
MIN_IOS=15.0
NDK="${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}/ndk/${CCGRAM_NDK_VERSION:-28.2.13676358}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

command -v go > /dev/null || { echo "Go not found: install it from https://go.dev/dl/." >&2; exit 1; }
cd "$SRC"
FLAGS=(-trimpath -ldflags="-s -w")

if [ "$WHAT" = all ] || [ "$WHAT" = ios ]; then
  CLANG="$(xcrun --find clang)"
  IOS_SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
  SIM_SDK="$(xcrun --sdk iphonesimulator --show-sdk-path)"
  echo "Building for iPhone (arm64)…"
  C="-isysroot $IOS_SDK -target arm64-apple-ios$MIN_IOS"
  CGO_ENABLED=1 GOOS=ios GOARCH=arm64 CC="$CLANG" CGO_CFLAGS="$C" CGO_LDFLAGS="$C" \
    go build "${FLAGS[@]}" -buildmode=c-archive -o "$WORK/ios/libccgwarp.a" .
  for PAIR in arm64:arm64 amd64:x86_64; do
    GOARCH_="${PAIR%%:*}"; ARCH="${PAIR##*:}"
    echo "Building for the simulator ($ARCH)…"
    C="-isysroot $SIM_SDK -target $ARCH-apple-ios$MIN_IOS-simulator"
    CGO_ENABLED=1 GOOS=ios GOARCH="$GOARCH_" CC="$CLANG" CGO_CFLAGS="$C" CGO_LDFLAGS="$C" \
      go build "${FLAGS[@]}" -buildmode=c-archive -o "$WORK/sim-$ARCH/libccgwarp.a" .
  done
  mkdir -p "$WORK/sim" "$WORK/headers"
  lipo -create "$WORK/sim-arm64/libccgwarp.a" "$WORK/sim-x86_64/libccgwarp.a" -output "$WORK/sim/libccgwarp.a"
  # Our own short header, not the one Go writes: Swift only needs these five functions.
  cp "$SRC/ccgwarp.h" "$WORK/headers/"
  OUT="$ROOT/packages/tdlib_native/ios/tdlib_native/Frameworks/ccgwarp.xcframework"
  rm -rf "$OUT"
  xcodebuild -create-xcframework \
    -library "$WORK/ios/libccgwarp.a" -headers "$WORK/headers" \
    -library "$WORK/sim/libccgwarp.a" -headers "$WORK/headers" \
    -output "$OUT" > /dev/null
  echo "Done: $OUT"
fi

if [ "$WHAT" = all ] || [ "$WHAT" = android ]; then
  CC_ANDROID="$NDK/toolchains/llvm/prebuilt/darwin-x86_64/bin/aarch64-linux-android24-clang"
  [ -x "$CC_ANDROID" ] || { echo "Missing $CC_ANDROID — install the NDK with the Android SDK Manager." >&2; exit 1; }
  echo "Building for Android (arm64)…"
  OUT="$ROOT/packages/tdlib_native/android/src/main/jniLibs/arm64-v8a"
  mkdir -p "$OUT"
  # 16 KB pages, which Android 15 and later may use.
  CGO_ENABLED=1 GOOS=android GOARCH=arm64 CC="$CC_ANDROID" CGO_LDFLAGS="-Wl,-z,max-page-size=16384" \
    go build "${FLAGS[@]}" -buildmode=c-shared -o "$WORK/android/libccgwarp.so" .
  cp "$WORK/android/libccgwarp.so" "$OUT/libccgwarp.so"
  echo "Done: $OUT/libccgwarp.so"
fi
