#!/bin/bash
# Builds Google's libvpx (VP9 decoder only) for iPhone and for the iOS simulator and
# packs it as an XCFramework inside the tdlib_native plugin. Video stickers are
# WebM/VP9 with transparency, which iOS cannot decode by itself.
#
# What it does:
#   1. Downloads the libvpx source, at one pinned release, from its official
#      repository (https://github.com/webmproject/libvpx).
#   2. Runs that source's own configure script and `make`, twice.
#   3. Writes packages/tdlib_native/ios/tdlib_native/Frameworks/vpx.xcframework.
# Nothing is installed on the system; everything else stays in build/libvpx.
#
# Usage:  ./tool/build_libvpx.sh
set -euo pipefail

VERSION="v1.17.0"
COMMIT="6df3ec34557879fff673706f4a1d9fbd0f3a6f0e"
MIN_IOS="15.0"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/build/libvpx"
OUT="$ROOT/packages/tdlib_native/ios/tdlib_native/Frameworks/vpx.xcframework"

mkdir -p "$WORK"
cd "$WORK"

if [ ! -d src ]; then
  git clone --quiet --depth 1 --branch "$VERSION" https://github.com/webmproject/libvpx src
fi
ACTUAL="$(git -C src rev-parse HEAD)"
if [ "$ACTUAL" != "$COMMIT" ]; then
  echo "libvpx source is at $ACTUAL, expected $COMMIT. Delete $WORK and run again." >&2
  exit 1
fi

COMMON=(
  --disable-examples --disable-tools --disable-docs --disable-unit-tests
  --disable-vp8 --disable-vp9-encoder --enable-vp9-decoder
  --disable-webm-io --disable-libyuv --disable-vp9-highbitdepth
  --enable-pic --enable-static --disable-shared
)

if [ -f ios/libvpx.a ]; then
  echo "iPhone build already there, keeping it."
else
  echo "Building for iPhone (arm64)…"
  rm -rf ios && mkdir ios
  (
    cd ios
    ../src/configure --target=arm64-darwin-gcc "${COMMON[@]}" \
      --extra-cflags="-miphoneos-version-min=$MIN_IOS" > configure.log 2>&1
    make -j"$(sysctl -n hw.ncpu)" > make.log 2>&1
  ) || { echo "iPhone build failed, see $WORK/ios/*.log" >&2; exit 1; }
fi

# No simulator target for Apple-silicon Macs exists in libvpx, so the simulator
# gets the plain C build. Slower than the iPhone build, which does not matter there.
# Xcode builds debug apps for both simulator architectures, so both are needed.
SIM_SDK="$(xcrun --sdk iphonesimulator --show-sdk-path)"
for ARCH in arm64 x86_64; do
  echo "Building for the simulator ($ARCH)…"
  rm -rf "sim-$ARCH" && mkdir "sim-$ARCH"
  (
    cd "sim-$ARCH"
    SIM_FLAGS="-target $ARCH-apple-ios$MIN_IOS-simulator -isysroot $SIM_SDK"
    # The linker has to be told about the simulator too, or configure's link test
    # builds for macOS and fails.
    CC="$(xcrun --sdk iphonesimulator --find clang)" \
    CXX="$(xcrun --sdk iphonesimulator --find clang++)" \
    LD="$(xcrun --sdk iphonesimulator --find clang)" \
    AR="$(xcrun --sdk iphonesimulator --find ar)" \
    LDFLAGS="$SIM_FLAGS" \
    ../src/configure --target=generic-gnu "${COMMON[@]}" \
      --extra-cflags="$SIM_FLAGS" > configure.log 2>&1
    make -j"$(sysctl -n hw.ncpu)" > make.log 2>&1
  ) || { echo "Simulator build ($ARCH) failed, see $WORK/sim-$ARCH/*.log" >&2; exit 1; }
done
rm -rf sim && mkdir sim
lipo -create sim-arm64/libvpx.a sim-x86_64/libvpx.a -output sim/libvpx.a

echo "Packing…"
rm -rf headers && mkdir -p headers/vpx
cp src/vpx/vpx_codec.h src/vpx/vpx_decoder.h src/vpx/vpx_frame_buffer.h src/vpx/vpx_image.h \
   src/vpx/vpx_integer.h src/vpx/vp8.h src/vpx/vp8dx.h headers/vpx/
rm -rf "$OUT"
mkdir -p "$(dirname "$OUT")"
xcodebuild -create-xcframework \
  -library ios/libvpx.a -headers headers \
  -library sim/libvpx.a -headers headers \
  -output "$OUT" > /dev/null

echo "Done: $OUT"
