#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
DEST="${1:-$PWD/build}"
app="$DEST/听屿音乐.app"
flags=(-O -whole-module-optimization -j 1)
if [[ "${2:-}" == quick ]]; then
   flags=(-Onone -whole-module-optimization -j 1 -D TEST_ROOM Tests/*.swift)
elif [[ "${2:-}" == test ]]; then
   flags=(-O -whole-module-optimization -D TEST_ROOM Tests/*.swift)
fi
mkdir -p "$app/Contents/"{MacOS,Resources}
plutil -lint Info.plist
xcrun swiftc -target x86_64-apple-macosx13.0 "${flags[@]}" Sources/*.swift -o "$app/Contents/MacOS/AfterSchool"
cp Info.plist "$app/Contents/"
if [[ "${2:-}" == quick || "${2:-}" == test ]]; then
    plutil -replace CFBundleIdentifier -string studio.afterclass.seaside.tests "$app/Contents/Info.plist"
fi
cp Assets/*.png Assets/*.icns "$app/Contents/Resources/"
# Audio is local-only. Never package an arbitrary collection of user files.
if [[ -f Assets/Alone.m4a ]]; then
    cp Assets/Alone.m4a "$app/Contents/Resources/"
elif [[ -e "$app/Contents/Resources/Alone.m4a" ]]; then
    echo '目标已有本机音频，请选一个空的构建目录。' >&2
    exit 1
fi
mkdir -p "$app/Contents/Resources/Scenery"
mkdir -p "$app/Contents/Resources/Seabirds"
cp Assets/Seabirds/Coast.mp4 "$app/Contents/Resources/Seabirds/"
cp Assets/Scenery/*.jpg Assets/Scenery/*.mp4 Assets/Scenery/Credits.txt "$app/Contents/Resources/Scenery/"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"
echo "$app"
