#!/bin/sh
set -eu

/bin/sh "$FLUTTER_ROOT/packages/flutter_tools/bin/xcode_backend.sh" embed_and_thin

framework="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/thermion_dart.framework"
binary="$framework/thermion_dart"
[ -f "$binary" ] || exit 0

# Flutter writes its own iOS minimum into native asset plists. Use the
# deployment target recorded in Thermion's binary for the embedded bundle.
build_version=$(/usr/bin/xcrun vtool -show-build "$binary")
minimum_os=$(printf '%s\n' "$build_version" | /usr/bin/awk '$1 == "minos" { print $2 }' | /usr/bin/sort -u)
case "$minimum_os" in
  ''|*[!0-9.]*)
    echo "error: Could not determine a single minimum iOS version for thermion_dart.framework." >&2
    exit 1
    ;;
esac

plist="$framework/Info.plist"
plist_minimum_os=$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$plist")
if [ "$plist_minimum_os" != "$minimum_os" ]; then
  /usr/libexec/PlistBuddy -c "Set :MinimumOSVersion $minimum_os" "$plist"
elif /usr/bin/codesign --verify "$framework" >/dev/null 2>&1; then
  exit 0
fi

# Flutter signs the native asset before embedding it. Updating its Info.plist
# invalidates that signature, so re-sign before Xcode signs the enclosing app.
identity=-
if [ "${CODE_SIGNING_ALLOWED:-NO}" = YES ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
  identity="$EXPANDED_CODE_SIGN_IDENTITY"
fi
/usr/bin/codesign --force --sign "$identity" --timestamp=none "$framework"
