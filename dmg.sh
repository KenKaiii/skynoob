#!/bin/bash
# Makes Skynoob.dmg: the signed app beside a link to Applications, on a still of the app's own sky.
# Quit a running Skynoob first, as for build.sh. Usage: bash dmg.sh [OUT.dmg]
# SIGN_IDENTITY and SKYNOOB_OUT mean what they mean in build.sh. SKYNOOB_BUILT=1 takes the app as it is:
# a release build is notarized before it goes on the disk image, so it must not be built again here.
set -euo pipefail
cd "$(dirname "$0")"
identity="${SIGN_IDENTITY:-Apple Development}"
dir="${SKYNOOB_OUT:-.}"
if [ "${SKYNOOB_BUILT:-}" != 1 ]; then bash build.sh; fi
app="$dir/Skynoob.app"
out="${1:-$dir/Skynoob.dmg}"
work="$(mktemp -d)"
device=""
cleanup() {
    if [ -n "$device" ]; then hdiutil detach "$device" -quiet -force || true; fi
    rm -rf "$work"
}
trap cleanup EXIT

"$(swift build -c release --show-bin-path)/Skynoob" --art "$work/art"
mkdir -p "$work/disk/.background"
tiffutil -cathidpicheck "$work/art/background.png" "$work/art/background@2x.png" -out "$work/disk/.background/background.tiff" 2>/dev/null
cp -R "$app" "$work/disk/"
ln -s /Applications "$work/disk/Applications"

# Room to spare for what Finder writes about the window.
size=$(($(du -sm "$work/disk" | cut -f1) + 20))
hdiutil create -quiet -volname Skynoob -srcfolder "$work/disk" -fs HFS+ -format UDRW -size "${size}m" -ov "$work/draft.dmg"
attached="$(hdiutil attach "$work/draft.dmg" -readwrite -noverify -noautoopen 2>/dev/null)"
device="$(printf '%s\n' "$attached" | awk '/^\/dev\// { print $1; exit }')"
mount="$(printf '%s\n' "$attached" | awk -F'\t' '/\/Volumes\// { print $NF; exit }')"

# Finder lays the window out: 660 by 400 inside (its bounds count the 32-point title bar too), the app on the
# left, Applications on the right. Finder can drop the look or move the icons when such a window is first closed,
# so each is set, the window closed and opened, and what Finder kept is checked. Without leave to steer Finder
# the disk image still works; it opens as a plain window.
if osascript - "$(basename "$mount")" >/dev/null <<'LAYOUT'
on dress(diskName)
    tell application "Finder"
        tell disk diskName
            open
            tell container window
                set current view to icon view
                set toolbar visible to false
                set statusbar visible to false
                set bounds to {200, 120, 860, 552}
            end tell
            set look to icon view options of container window
            set arrangement of look to not arranged
            set icon size of look to 128
            set text size of look to 13
            set background picture of look to file ".background:background.tiff"
            -- Only seen by someone whose Finder shows hidden files: out of the picture.
            repeat with stray in {".background", ".fseventsd", ".Trashes"}
                try
                    set position of item (stray as text) to {330, 900}
                end try
            end repeat
            update without registering applications
            delay 1
            close
            open
            delay 0.6
        end tell
    end tell
end dress

on settle(diskName, itemName, x, y)
    tell application "Finder"
        set askX to x
        set askY to y
        repeat 3 times
            tell disk diskName
                set position of item itemName to {askX, askY}
                update without registering applications
                delay 0.5
                close
                open
                delay 0.6
                set got to position of item itemName
            end tell
            if (item 1 of got) is x and (item 2 of got) is y then exit repeat
            set askX to askX + x - (item 1 of got)
            set askY to askY + y - (item 2 of got)
        end repeat
    end tell
end settle

on run argv
    set diskName to item 1 of argv
    repeat 3 times
        dress(diskName)
        settle(diskName, "Skynoob.app", 190, 190)
        settle(diskName, "Applications", 470, 190)
        tell application "Finder"
            tell disk diskName
                set kept to icon size of icon view options of container window
                set spot to position of item "Skynoob.app"
            end tell
        end tell
        if kept is 128 and (item 1 of spot) is 190 and (item 2 of spot) is 190 then exit repeat
    end repeat
    tell application "Finder"
        set selection to {}
        tell disk diskName
            update without registering applications
            delay 1
            close
        end tell
    end tell
end run
LAYOUT
then
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        if [ -s "$mount/.DS_Store" ]; then break; fi
        sleep 1
    done
else
    echo "Finder could not lay out the window, so the disk image will open plain." >&2
fi

sync
hdiutil detach "$device" -quiet
device=""
rm -f "$out"
hdiutil convert "$work/draft.dmg" -quiet -format ULFO -o "$out"
sign=(--force --sign "$identity")
case "$identity" in "Developer ID"*) sign+=(--timestamp) ;; esac
codesign "${sign[@]}" "$out"
echo "$out"
