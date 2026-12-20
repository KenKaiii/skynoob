#!/bin/bash
# Makes what is handed out, in dist/: Skynoob.app, Skynoob.zip (what a running copy downloads to update itself)
# and Skynoob.dmg, each signed with the Developer ID, notarized by Apple and stapled.
#
#   bash release.sh             build the last commit on main, notarize, print the verdicts, stop. Publishes nothing.
#   bash release.sh --rehearse  the same from the tree as it is, to try the whole path. Can never be published.
#   bash release.sh --publish   tag v<version>, push the tag, create the GitHub release as a pre-release.
#   bash release.sh --promote   mark that release as the latest one, which is when running copies start to see it.
#
# Between --publish and --promote, try the update against it from an older copy:
#   Skynoob.app/Contents/MacOS/Skynoob --update install --tag v<version>
# Needs a saved notary sign-in (once): xcrun notarytool store-credentials skynoob
#
# A release is built in a checkout of the commit alone, never in this folder: work that is not committed, here or
# from another session editing at the same moment, cannot end up in what is handed out.
set -euo pipefail
cd "$(dirname "$0")"
mode="${1:-build}"
profile="${NOTARY_PROFILE:-skynoob}"
identity="${SIGN_IDENTITY:-Developer ID Application}"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
tag="v$version"
dist=dist
app="$dist/Skynoob.app"

fail() { echo "release: $*" >&2; exit 1; }
onmain() { [ "$(git rev-parse --abbrev-ref HEAD)" = main ] || fail "not on main"; }
# Apple's verdict on one file. Its own log is printed when it says no.
notarize() {
    local log="$dist/notary.log" id
    xcrun notarytool submit "$1" --keychain-profile "$profile" --wait 2>&1 | tee "$log"
    if ! grep -q 'status: Accepted' "$log"; then
        id="$(awk '/^ *id:/ { print $2; exit }' "$log")"
        if [ -n "$id" ]; then xcrun notarytool log "$id" --keychain-profile "$profile" || true; fi
        fail "Apple did not accept $1"
    fi
    rm -f "$log"
}
verdicts() {
    codesign --verify --deep --strict "$app"
    spctl -a -t exec -vv "$app"
    spctl -a -t open --context context:primary-signature -vv "$dist/Skynoob.dmg"
    xcrun stapler validate "$app"
    xcrun stapler validate "$dist/Skynoob.dmg"
}

case "$version" in *[!0-9.]* | "" | .* | *. | *..*) fail "Info.plist version \"$version\" is not a number like 1.2.3" ;; esac

case "$mode" in
--publish)
    onmain
    git fetch --quiet origin main
    [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || fail "main is not what is on GitHub: push first"
    [ -f "$dist/commit" ] && [ "$(cat "$dist/commit")" = "$(git rev-parse HEAD)" ] || fail "dist/ was not built from this commit: run bash release.sh first"
    verdicts
    git tag -a "$tag" -m "Skynoob $version" HEAD
    git push origin "$tag"
    gh release create "$tag" "$dist/Skynoob.dmg" "$dist/Skynoob.zip" --verify-tag --prerelease --title "Skynoob $version" --generate-notes
    echo "Published $tag as a pre-release. Try the update against it, then: bash release.sh --promote"
    exit 0
    ;;
--promote)
    gh release edit "$tag" --prerelease=false --latest
    echo "$tag is now the latest release."
    exit 0
    ;;
build) onmain ;;
--rehearse) ;;
*) fail "unknown option $mode" ;;
esac

if git rev-parse -q --verify "refs/tags/$tag" >/dev/null || git ls-remote --exit-code --tags origin "$tag" >/dev/null 2>&1; then
    fail "$tag already exists: raise the version in Info.plist"
fi
security find-identity -v -p codesigning | grep -q "\"$identity" || fail "no certificate named $identity on this Mac"
xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1 ||
    fail "no working notary sign-in named $profile: run xcrun notarytool store-credentials $profile"

root="$PWD"
src="$root"
commit="rehearsal"
if [ "$mode" = build ]; then
    commit="$(git rev-parse HEAD)"
    work="$(mktemp -d)"
    src="$work/skynoob"
    git worktree add --quiet --detach "$src" "$commit"
    trap 'git -C "$root" worktree remove --force "$src"; rm -rf "$work"' EXIT
    loose="$(git status --porcelain | wc -l | tr -d ' ')"
    if [ "$loose" != 0 ]; then echo "release: note: $loose uncommitted change(s) in this folder are not part of the build"; fi
fi
make -C "$src" check

rm -rf "$dist"
mkdir -p "$dist"
SIGN_IDENTITY="$identity" SKYNOOB_OUT="$root/$dist" bash "$src/build.sh"
ditto -c -k --keepParent "$app" "$dist/upload.zip"
notarize "$dist/upload.zip"
rm "$dist/upload.zip"
xcrun stapler staple "$app"
# Made after stapling, so Apple's ticket travels inside the archive and the check works with no network.
ditto -c -k --keepParent "$app" "$dist/Skynoob.zip"
SIGN_IDENTITY="$identity" SKYNOOB_OUT="$root/$dist" SKYNOOB_BUILT=1 bash "$src/dmg.sh"
notarize "$dist/Skynoob.dmg"
xcrun stapler staple "$dist/Skynoob.dmg"

verdicts
shasum -a 256 "$dist/Skynoob.zip" "$dist/Skynoob.dmg"
echo "$commit" >"$dist/commit"
echo "Skynoob $version is in $dist/, built from $commit. Nothing was published."
