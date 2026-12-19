#!/bin/bash
# Builds the engine for voice calls: Telegram's call library (tgcalls, LGPL v3) and
# the WebRTC fork it needs, with CCGram's own Objective-C face (native/call_engine),
# as a dynamic XCFramework inside the tdlib_native plugin.
#
# TDLib only does call signalling. Sound travels through tgcalls, which exists as
# source only, inside the Telegram-iOS repository, built with Bazel.
#
# What it does:
#   1. Downloads one pinned commit of https://github.com/TelegramMessenger/Telegram-iOS
#      and the submodules the call library needs (about 1 GB).
#   2. Downloads Bazel, the build tool that repository uses, and checks its SHA-256
#      against the one that repository pins.
#   3. Copies native/call_engine into that source tree and adds build targets for it.
#   4. Builds for iPhone and for the Apple-silicon simulator. The first build compiles
#      WebRTC and takes a while.
#   5. Writes packages/tdlib_native/ios/tdlib_native/Frameworks/CCGramCalls.xcframework.
# Nothing is installed on the system. Everything else stays in ~/ccgram-calls-build
# (override with CCGRAM_CALLS_BUILD_DIR), outside the project so `flutter clean`
# does not throw away an hour of compilation.
#
# Usage:  ./tool/build_call_engine.sh
set -euo pipefail

COMMIT="24638bc69bd083981b178dd1e7f921eebbf7fc46"
BAZEL_VERSION="9.2.0"
BAZEL_SHA256="dd466352a3e4d3581b8898740ee1ff208866ccbe25f8d367c5dcb950219587e6"
SUBMODULES=(
  build-system/bazel-rules/rules_apple
  build-system/bazel-rules/rules_swift
  build-system/bazel-rules/apple_support
  build-system/bazel-rules/rules_xcodeproj
  submodules/TgVoipWebrtc/tgcalls
  third-party/libvpx/libvpx
  third-party/webrtc/webrtc
  third-party/td/td
  third-party/mtproto-engine
  third-party/dav1d/dav1d
)

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${CCGRAM_CALLS_BUILD_DIR:-$HOME/ccgram-calls-build}"
SRC="$WORK/Telegram-iOS"
OUT="$ROOT/packages/tdlib_native/ios/tdlib_native/Frameworks/CCGramCalls.xcframework"
PACKAGE="submodules/TgVoipWebrtc"
MARKER="# ---- CCGram call engine"

mkdir -p "$WORK"

echo "Source…"
if [ ! -d "$SRC/.git" ]; then
  git init --quiet "$SRC"
  git -C "$SRC" remote add origin https://github.com/TelegramMessenger/Telegram-iOS.git
  git -C "$SRC" fetch --quiet --depth 1 origin "$COMMIT"
  git -C "$SRC" checkout --quiet FETCH_HEAD
fi
ACTUAL="$(git -C "$SRC" rev-parse HEAD)"
if [ "$ACTUAL" != "$COMMIT" ]; then
  echo "Telegram-iOS source is at $ACTUAL, expected $COMMIT. Delete $SRC and run again." >&2
  exit 1
fi
for path in "${SUBMODULES[@]}"; do
  if [ -z "$(ls -A "$SRC/$path" 2>/dev/null)" ]; then
    git -C "$SRC" submodule update --quiet --init --depth 1 "$path"
  fi
done

echo "Bazel ${BAZEL_VERSION}…"
BAZEL="$SRC/build-input/bazel-$BAZEL_VERSION-darwin-arm64"
mkdir -p "$SRC/build-input"
if [ ! -f "$BAZEL" ]; then
  curl -sSL "https://github.com/bazelbuild/bazel/releases/download/$BAZEL_VERSION/bazel-$BAZEL_VERSION-darwin-arm64" --output "$BAZEL"
fi
if [ "$(shasum -a 256 "$BAZEL" | cut -d' ' -f1)" != "$BAZEL_SHA256" ]; then
  rm -f "$BAZEL"
  echo "The downloaded Bazel does not match the pinned SHA-256; removed it. Run again." >&2
  exit 1
fi
chmod +x "$BAZEL"

# The repository expects a module with its app configuration. The call library does
# not read it, but Bazel must be able to find the module.
CONFIG="$SRC/build-input/configuration-repository"
mkdir -p "$CONFIG"
printf 'module(\n    name = "build_configuration",\n)\n' > "$CONFIG/MODULE.bazel"
: > "$CONFIG/WORKSPACE"
: > "$CONFIG/BUILD"
[ -f "$CONFIG/variables.bzl" ] || cp "$SRC/build-system/example-configuration/variables.bzl" "$CONFIG/variables.bzl"

echo "CCGram's wrapper…"
git -C "$SRC" checkout --quiet -- "$PACKAGE/BUILD"
rm -rf "$SRC/$PACKAGE/ccgram"
mkdir -p "$SRC/$PACKAGE/ccgram"
cp "$ROOT/native/call_engine/CCGramCallEngine.h" "$ROOT/native/call_engine/CCGramCallEngine.mm" \
   "$ROOT/native/call_engine/Info.plist" "$ROOT/native/call_engine/exported_symbols.txt" "$SRC/$PACKAGE/ccgram/"
cat "$ROOT/native/call_engine/BUILD.fragment" >> "$SRC/$PACKAGE/BUILD"
grep -q "$MARKER" "$SRC/$PACKAGE/BUILD"

echo "Building (the first time this compiles WebRTC; expect a long wait)…"
cd "$SRC"
LOG="$WORK/build.log"
if ! "$BAZEL" --output_user_root="$WORK/bazel-root" build "//$PACKAGE:CCGramCalls" \
    --compilation_mode=opt \
    --disk_cache="$WORK/bazel-cache" \
    --verbose_failures \
    "$@" > "$LOG" 2>&1; then
  echo "Build failed. Last lines of $LOG:" >&2
  tail -40 "$LOG" >&2
  exit 1
fi

echo "Packing…"
ZIP="$SRC/bazel-bin/$PACKAGE/CCGramCalls.xcframework.zip"
if [ ! -f "$ZIP" ]; then
  echo "Expected $ZIP after the build; see $LOG" >&2
  exit 1
fi
rm -rf "$OUT"
mkdir -p "$(dirname "$OUT")"
unzip -q "$ZIP" -d "$(dirname "$OUT")"
[ -d "$OUT" ]

# The framework must not leak the libraries inside it (see exported_symbols.txt).
LEAKED="$(nm -gU "$OUT/ios-arm64/CCGramCalls.framework/CCGramCalls" | grep -c ' _EVP_' || true)"
if [ "$LEAKED" != "0" ]; then
  echo "The built framework still exports its crypto library ($LEAKED symbols); the app would crash on launch." >&2
  exit 1
fi

echo "Done: $OUT"
