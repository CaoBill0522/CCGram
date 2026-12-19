#!/bin/bash
# Builds TDLib for Android (JSON interface, arm64-v8a: phones and the emulator on
# Apple-silicon Macs) and puts libtdjson.so where the Android app picks it up:
# packages/tdlib_native/android/src/main/jniLibs/arm64-v8a/.
#
# iOS gets TDLib prebuilt (TDLibFramework, see packages/tdlib_native/ios); there is
# no such package for Android, so it is compiled here from the same source:
#   1. Copies the TDLib source Xcode checked out for the iOS build (same version,
#      1.8.70) to the work directory.
#   2. Downloads OpenSSL 1.1.1w (about 10 MB, github.com/openssl/openssl), checks its
#      SHA-256, and builds it as a static library with the Android NDK.
#   3. Builds TDLib with Telegram's own script (example/android/build-tdlib.sh).
#   4. Copies the stripped libtdjson.so into the plugin.
# Needs the Android SDK with NDK 28.2 and CMake 3.22.1 (~/Library/Android/sdk), and
# JDK 17. Nothing is installed on the system. Work files stay in ~/ccgram-tdlib-android
# (override with CCGRAM_TDLIB_ANDROID_DIR), outside the project so `flutter clean`
# keeps them. Takes 20–40 minutes; running it again reuses the OpenSSL build.
#
# Usage:  ./tool/build_tdlib_android.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK="${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}"
NDK_VERSION="${CCGRAM_NDK_VERSION:-28.2.13676358}"
WORK="${CCGRAM_TDLIB_ANDROID_DIR:-$HOME/ccgram-tdlib-android}"
OUT="$ROOT/packages/tdlib_native/android/src/main/jniLibs/arm64-v8a"
TD_COMMIT="23383aef"
OPENSSL="openssl-1.1.1w"
OPENSSL_URL="https://github.com/openssl/openssl/releases/download/OpenSSL_1_1_1w/$OPENSSL.tar.gz"
OPENSSL_SHA256="cf3098950cb4d853ad95c0841f1f9c6d3dc102dccfcacd521d93925208b76ac8"
API_LEVEL=24

# ---- tools ----
if [ -z "${JAVA_HOME:-}" ]; then
  JAVA_HOME="$(flutter config --list 2>/dev/null | sed -n 's/^ *jdk-dir: //p')"
  [ -n "$JAVA_HOME" ] || JAVA_HOME="$(/usr/libexec/java_home -v 17 2>/dev/null || true)"
fi
if [ -z "$JAVA_HOME" ] || [ ! -x "$JAVA_HOME/bin/java" ]; then
  echo "JDK 17 not found: set JAVA_HOME." >&2
  exit 1
fi
export JAVA_HOME PATH="$JAVA_HOME/bin:$PATH"
NDK="$SDK/ndk/$NDK_VERSION"
for need in "$NDK/build/cmake/android.toolchain.cmake" "$SDK/cmake/3.22.1/bin/cmake" "$SDK/cmake/3.22.1/bin/ninja"; do
  if [ ! -e "$need" ]; then
    echo "Missing $need — install NDK $NDK_VERSION and CMake 3.22.1 with the Android SDK Manager." >&2
    exit 1
  fi
done

# ---- 1. TDLib source, the version the iOS app uses ----
SRC=""
for candidate in "$ROOT"/build/ios/SourcePackages/checkouts/TDLibFramework/td \
                 "$HOME"/Library/Developer/Xcode/DerivedData/Runner-*/SourcePackages/checkouts/TDLibFramework/td; do
  if [ -f "$candidate/CMakeLists.txt" ] && [ "$(git -C "$candidate" rev-parse --short=8 HEAD 2>/dev/null)" = "$TD_COMMIT" ]; then
    SRC="$candidate"
    break
  fi
done
if [ -z "$SRC" ]; then
  echo "TDLib source $TD_COMMIT not found. Build the iOS app once (flutter build ios) so Xcode checks it out." >&2
  exit 1
fi
mkdir -p "$WORK"
echo "==> TDLib source from $SRC"
# The build directories of an earlier run are kept, so running again is quick.
rsync -a --delete --exclude .git --exclude '/example/android/build-native-*' --exclude '/example/android/build-[0-9]*' \
  --exclude '/example/android/tdlib' "$SRC/" "$WORK/td/"

# ---- 2. OpenSSL ----
SSL_OUT="$WORK/openssl"
if [ ! -f "$SSL_OUT/arm64-v8a/lib/libcrypto.a" ]; then
  echo "==> OpenSSL"
  rm -rf "$SSL_OUT" "$WORK/$OPENSSL"
  if [ ! -f "$WORK/$OPENSSL.tar.gz" ]; then
    curl -fL --progress-bar -o "$WORK/$OPENSSL.tar.gz.part" "$OPENSSL_URL"
    mv "$WORK/$OPENSSL.tar.gz.part" "$WORK/$OPENSSL.tar.gz"
  fi
  if ! echo "$OPENSSL_SHA256  $WORK/$OPENSSL.tar.gz" | shasum -a 256 -c - >/dev/null; then
    echo "OpenSSL download does not match its SHA-256; deleted it. Run the script again." >&2
    rm -f "$WORK/$OPENSSL.tar.gz"
    exit 1
  fi
  tar xzf "$WORK/$OPENSSL.tar.gz" -C "$WORK"
  (
    cd "$WORK/$OPENSSL"
    export ANDROID_NDK_ROOT="$NDK" ANDROID_NDK_HOME="$NDK"
    export PATH="$NDK/toolchains/llvm/prebuilt/darwin-x86_64/bin:$PATH"
    LDFLAGS=-Wl,-z,max-page-size=16384 ./Configure android-arm64 no-shared -U__ANDROID_API__ -D__ANDROID_API__=21
    sed -i.bak 's/-O3/-O3 -ffunction-sections -fdata-sections/g' Makefile
    make depend -s
    make -j"$(sysctl -n hw.ncpu)" -s
    mkdir -p "$SSL_OUT/arm64-v8a/lib"
    cp libcrypto.a libssl.a "$SSL_OUT/arm64-v8a/lib/"
    cp -r include "$SSL_OUT/arm64-v8a/"
  )
  rm -rf "$WORK/$OPENSSL"
fi

# ---- 3. TDLib ----
echo "==> TDLib (this is the long part)"
(
  cd "$WORK/td/example/android"
  ./build-tdlib.sh "$SDK" "$NDK_VERSION" "$SSL_OUT" c++_static JSON "$API_LEVEL" arm64-v8a
)

# ---- 4. Into the plugin ----
mkdir -p "$OUT"
cp "$WORK/td/example/android/tdlib/libs/arm64-v8a/libtdjson.so" "$OUT/"
echo "==> Done: $OUT/libtdjson.so ($(du -h "$OUT/libtdjson.so" | cut -f1))"
