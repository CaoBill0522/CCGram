#!/bin/sh
# Runs CCGram. config.json (bundled into the app) must exist before building.
# With the internal module checked out (README.md) the app starts from its
# entry; CCGRAM_PLAIN=1 leaves it out.
# Usage: ./run.sh            (booted simulator or the only connected device)
#        ./run.sh -d <device> [--release]
cd "$(dirname "$0")" || exit 1
[ -f config.json ] || cp config.example.json config.json
entry=lib/main.dart
[ -z "${CCGRAM_PLAIN:-}" ] && [ -f internal/src/main.dart ] && entry=internal/src/main.dart
exec flutter run -t "$entry" "$@"
