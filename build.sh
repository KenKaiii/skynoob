#!/bin/bash
# Builds the signed app. SIGN_IDENTITY picks the certificate (default: Apple Development, the daily copy).
# SKYNOOB_OUT picks the folder it is made in (default: here), so a release build never replaces the daily copy.
set -euo pipefail
cd "$(dirname "$0")"
identity="${SIGN_IDENTITY:-Apple Development}"
out="${SKYNOOB_OUT:-.}"
swift build -c release
bin="$(swift build -c release --show-bin-path)/Skynoob"
mkdir -p "$out"
app="$out/Skynoob.app"
art="$(mktemp -d)"
trap 'rm -rf "$art"' EXIT
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp "$bin" "$app/Contents/MacOS/"
# The licences of what is built into the app ask to travel with it.
cp -R Licenses "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/Licenses/Skynoob.txt"
# The app draws its own icon, so it always matches the mark on screen.
"$bin" --art "$art"
iconutil -c icns -o "$app/Contents/Resources/Skynoob.icns" "$art/Skynoob.iconset"
# The setup's practice calendar: the same program under its own name, because screenshots leave out
# every window that carries Skynoob's identity and the agent has to see this one.
helper="$app/Contents/Helpers/Skynoob Practice.app"
mkdir -p "$helper/Contents/MacOS"
cp Practice.plist "$helper/Contents/Info.plist"
cp "$bin" "$helper/Contents/MacOS/Skynoob Practice"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$helper/Contents/Info.plist"
# Only a release carries the installed app's ID. macOS ties permissions and Keychain items to the ID and the certificate together,
# so two certificates on one ID take them from each other. Sources/Agent/Place.swift keeps the saved data apart by the same ID.
named="$app/Contents/Resources/en.lproj"
rm -rf "$named"
case "$identity" in
"Developer ID"*) ;;
*)
    # macOS lists an app under its file's name unless a translation of that same name says otherwise.
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier local.skynoob.dev" -c "Set :CFBundleName Skynoob Dev" \
        -c "Add :CFBundleDisplayName string Skynoob" -c "Add :LSHasLocalizedDisplayName bool true" "$app/Contents/Info.plist"
    mkdir -p "$named"
    echo '"CFBundleDisplayName" = "Skynoob Dev";' >"$named/InfoPlist.strings"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier local.skynoob.dev.practice" "$helper/Contents/Info.plist"
    ;;
esac
# The hardened runtime is on for every build, so the daily copy runs what is handed out; under it the microphone
# needs the entitlement. Apple's timestamp is required for notarizing, so it is asked for with a Developer ID only.
sign=(--force --options runtime --sign "$identity")
case "$identity" in "Developer ID"*) sign+=(--timestamp) ;; esac
codesign "${sign[@]}" "$helper"
codesign "${sign[@]}" --entitlements Skynoob.entitlements "$app"
