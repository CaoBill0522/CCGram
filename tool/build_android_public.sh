#!/bin/sh
# Builds the Android APK to hand out to anyone:
#  - the Telegram credentials from config.json go in sealed (see
#    AppConfig.unseal), and the config.json bundled is the empty example, so
#    they are not in the package as plain text;
#  - Dart names are obfuscated; the symbols to read its crash traces are kept
#    in build/symbols/;
#  - signed with the release key when android/key.properties exists (made by
#    tool/make_android_release_key.sh), otherwise with this computer's debug key.
# config.json is put back as it was, whatever happens.
# With the internal module checked out (README.md) the app is built from its
# entry; CCGRAM_PLAIN=1 leaves it out.
# Usage: tool/build_android_public.sh
set -eu
cd "$(dirname "$0")/.."
[ -f config.json ] || { echo "config.json is missing" >&2; exit 1; }

sealed=$(python3 tool/seal_credentials.py)
seed=${sealed%% *}
sealed=${sealed#* }

keep=$(mktemp)
cp -p config.json "$keep"
before=$(shasum -a 256 config.json | cut -d' ' -f1)
restore() {
  cp -p "$keep" config.json && rm -f "$keep"
}
trap restore EXIT INT TERM
cp config.example.json config.json

version=$(sed -n 's/^version: *//p' pubspec.yaml | tr '+' '-')
entry=lib/main.dart
[ -z "${CCGRAM_PLAIN:-}" ] && [ -f internal/src/main.dart ] && entry=internal/src/main.dart
flutter build apk --release --target-platform android-arm64 -t "$entry" \
  --obfuscate --split-debug-info="build/symbols/android-$version" \
  --dart-define=CCG_SEALED="$sealed" --dart-define=CCG_SEED="$seed"

restore
trap - EXIT INT TERM
[ "$(shasum -a 256 config.json | cut -d' ' -f1)" = "$before" ] || { echo "config.json was not put back" >&2; exit 1; }

# Nothing of the credentials as plain text anywhere in the package.
apk=build/app/outputs/flutter-apk/app-release.apk
python3 tool/check_no_credentials.py "$apk" assets/flutter_assets/config.json || { rm -f "$apk"; exit 1; }

out="build/CCGram-$version-android.apk"
cp "$apk" "$out"
if [ -f android/key.properties ]; then signed="the release key"; else signed="this computer's debug key"; fi
echo "Built $out, signed with $signed."
