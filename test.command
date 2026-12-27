#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
umask 077
root="${ROOM_TEST_ROOT:-$PWD/build}"
mkdir -p "$root"
root="$(cd "$root" && pwd -P)"
folder="$(mktemp -d "$root/check-XXXXXX")"
echo "检查目录 $folder"
/usr/bin/nice -n 18 /usr/sbin/taskpolicy -c utility bash build.command "$folder" quick
binary="$folder/听屿音乐.app/Contents/MacOS/AfterSchool"
run_check() {
    local name="$1"
    local dest="$folder/$1"
    mkdir -p "$dest/home/Library/Application Support" "$dest/home/Library/Caches"
    if [[ "$name" == covers || "$name" == searchMotion ]]; then
        mkdir -p "$dest/test-profile/Records/Notes"
        cp Assets/Scenery/coast.jpg "$dest/test-profile/Records/Notes/Alone.jpg"
    elif [[ "$name" != builtins && -n "${TIDE_TEST_PROFILE:-}" ]]; then
        test -f "$TIDE_TEST_PROFILE/Room.json"
        cp -cR "$TIDE_TEST_PROFILE" "$dest/test-profile"
    fi
    env QA_QUIET=1 HOME="$dest/home" CFFIXED_USER_HOME="$dest/home" ROOM_QA="$dest" CHECK_GLASS="$name" "$binary" --check 2>&1 | tee "$dest/check.log"
    grep -q 'failed: 0' "$dest/check.log"
}
run_check builtins
if [[ -f Assets/Alone.m4a ]]; then
    run_check covers
    run_check searchMotion
    run_check directory
else
    echo "公开版无本机音频样本，跳过依赖该样本的检查。"
fi
if [[ -n "${TIDE_TEST_PROFILE:-}" ]]; then
    if [[ ! -f Assets/Alone.m4a ]]; then run_check directory; fi
    run_check sidebarSlide
    run_check island
fi

