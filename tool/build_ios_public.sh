#!/bin/sh
# Builds the iOS package for TestFlight / the App Store, the way
# tool/build_android_public.sh builds the Android one:
#  - the Telegram credentials from config.json go in sealed (see
#    AppConfig.unseal), and the config.json bundled is the empty example, so
#    they are not in the package as plain text;
#  - Dart names are obfuscated; the symbols to read its crash traces are kept
#    in build/symbols/.
# config.json is put back as it was, whatever happens. Upload the .ipa it
# makes with Transporter. When this Mac cannot sign for the App Store (no
# account in Xcode's settings), only the archive is made: upload that from
# Xcode's Organizer. App Store Connect turns away a build number (the part
# after + in pubspec.yaml's version) it already has.
# With the internal module checked out (README.md) the app is built from its
# entry; CCGRAM_PLAIN=1 leaves it out.
# Usage: tool/build_ios_public.sh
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
archive=build/ios/archive/Runner.xcarchive
rm -rf build/ios/ipa "$archive"
# The export after the archive fails without App Store signing; the archive
# is still checked and can be uploaded from Xcode.
entry=lib/main.dart
[ -z "${CCGRAM_PLAIN:-}" ] && [ -f internal/src/main.dart ] && entry=internal/src/main.dart
flutter build ipa --release -t "$entry" \
  --obfuscate --split-debug-info="build/symbols/ios-$version" \
  --dart-define=CCG_SEALED="$sealed" --dart-define=CCG_SEED="$seed" || [ -d "$archive" ] || exit 1

restore
trap - EXIT INT TERM
[ "$(shasum -a 256 config.json | cut -d' ' -f1)" = "$before" ] || { echo "config.json was not put back" >&2; exit 1; }

# Nothing of the credentials as plain text anywhere in the package.
assets=Frameworks/App.framework/flutter_assets/config.json
python3 tool/check_no_credentials.py "$archive" "Products/Applications/Runner.app/$assets" || { rm -rf "$archive" build/ios/ipa; exit 1; }
ipa=$(ls build/ios/ipa/*.ipa 2>/dev/null || true)
if [ -z "$ipa" ]; then
  echo "Built $archive, but this Mac could not sign it for the App Store."
  echo "Upload it from Xcode: open $archive, then Distribute App."
  exit 0
fi
python3 tool/check_no_credentials.py "$ipa" "Payload/Runner.app/$assets" || { rm -rf "$archive" "$ipa"; exit 1; }
out="build/CCGram-$version-ios.ipa"
cp "$ipa" "$out"
echo "Built $out."
