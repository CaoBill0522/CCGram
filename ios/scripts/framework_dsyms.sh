#!/bin/sh
# The prebuilt frameworks (TDLib from Swiftgram/TDLibFramework, and the call engine
# from tool/build_call_engine.sh) come without dSYMs, so App Store Connect warns
# "Upload Symbols Failed" for them. Run after an archive (the Runner scheme's
# archive post-action), this makes one from each framework as it ships in the
# app, with the same UUIDs, in the archive's dSYMs folder. The shipped binary
# exists only once Xcode has copied the frameworks into the app, after the build.
[ -n "$ARCHIVE_PATH" ] || exit 0
app=$(find "$ARCHIVE_PATH/Products/Applications" -maxdepth 1 -name "*.app" | head -n 1)
[ -n "$app" ] || exit 0
dsyms="${ARCHIVE_DSYMS_PATH:-$ARCHIVE_PATH/dSYMs}"
mkdir -p "$dsyms"
for name in CCGramCalls TDLibFramework; do
  bin="$app/Frameworks/$name.framework/$name"
  [ -f "$bin" ] || continue
  # The call engine's binary points at object files from its own build; the
  # warnings about them are expected and say nothing about this app.
  xcrun dsymutil "$bin" -o "$dsyms/$name.framework.dSYM" >/dev/null 2>&1 || echo "warning: could not make a dSYM for $name"
done
exit 0
