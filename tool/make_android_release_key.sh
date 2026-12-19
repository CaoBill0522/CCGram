#!/bin/sh
# Makes the key public Android builds are signed with, once. Every later
# version must be signed with the same key, or phones refuse it as an update:
# keep a copy of the key file and its password somewhere safe.
# The key goes to ~/ccgram-android/release.jks, outside the project; the
# password, typed here, goes to android/key.properties (never committed).
set -eu
cd "$(dirname "$0")/.."
dir="$HOME/ccgram-android"
store="$dir/release.jks"
[ -f "$store" ] && { echo "$store already exists: not making another." >&2; exit 1; }
mkdir -p "$dir"
chmod 700 "$dir"

printf 'A password for the key (at least 6 characters, not shown): '
stty -echo; read -r pass; stty echo; echo
printf 'Once more: '
stty -echo; read -r again; stty echo; echo
[ "$pass" = "$again" ] || { echo "They differ." >&2; exit 1; }
[ ${#pass} -ge 6 ] || { echo "Too short." >&2; exit 1; }
case "$pass" in *\\*) echo "No backslashes, please: the build reads them as escapes." >&2; exit 1 ;; esac
CCG_KEY_PASS=$pass
export CCG_KEY_PASS

keytool -genkeypair -keystore "$store" -storetype PKCS12 -alias ccgram \
  -keyalg RSA -keysize 4096 -validity 36500 -dname "CN=CCGram" \
  -storepass:env CCG_KEY_PASS -keypass:env CCG_KEY_PASS

umask 077
cat > android/key.properties <<PROPS
storeFile=$store
storePassword=$pass
keyAlias=ccgram
keyPassword=$pass
PROPS
echo "Made $store. Keep a copy of it and the password: without them no update can be published."
