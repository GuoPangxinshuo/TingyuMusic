#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
target="$HOME/Desktop/打开音乐文件夹.app"
identifier="local.tingyu.open-music-folder"
# 只更新本示例生成的按钮。同名的其他应用和文件会保留。
if [[ -e "$target" || -L "$target" ]]; then
  if [[ -L "$target" || ! -d "$target" || "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist" 2>/dev/null || true)" != "$identifier" ]]; then
    echo '桌面已有同名文件，请先把它改个名字。'
    exit 1
  fi
fi
stage="$(/usr/bin/mktemp -d "$HOME/Desktop/.folder-button.XXXXXX")"
app="$stage/打开音乐文件夹.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
/usr/bin/plutil -lint Info.plist
cp Info.plist "$app/Contents/"
cp /System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/MusicFolderIcon.icns "$app/Contents/Resources/Folder.icns"
/usr/bin/nice -n 15 /usr/bin/xcrun swiftc -j 1 -Osize main.swift -o "$app/Contents/MacOS/OpenMusicFolder"
/usr/bin/codesign --force --sign - --timestamp=none "$app"
/usr/bin/codesign --verify --strict "$app"
if [[ -d "$target" ]]; then
  mv "$target" "$stage/previous.app"
fi
if ! mv "$app" "$target"; then
  if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$target"; fi
  exit 1
fi
if [[ -d "$stage/previous.app" ]]; then
  mv "$stage/previous.app" "$HOME/.Trash/打开音乐文件夹-$(/usr/bin/uuidgen).app"
fi
rmdir "$stage"
echo '已在桌面生成「打开音乐文件夹」。双击它即可打开指定的文件夹。'
