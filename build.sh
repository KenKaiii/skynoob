#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
app=Skynoob.app
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
cp "$(swift build -c release --show-bin-path)/Skynoob" "$app/Contents/MacOS/"
codesign --force --sign "${SIGN_IDENTITY:-Apple Development}" "$app"
