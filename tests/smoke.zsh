#!/bin/zsh
set -eu
set -o pipefail
cd "$0:A:h:h"

# 临时构造签名的最小应用，不读取真实微信，也不会启动任何应用。
root=$(mktemp -d "$TMPDIR/duo-smoke.XXXXXXXX")
trap 'rm -rf -- "$root"' EXIT
tool="$root/duo"
swiftc "$PWD/duo.swift" -o "$tool"
src="$root/主微信.app"
dest="$root/Applications 测试"
copy="$dest/Wechat2.app"
info="$src/Contents/Info.plist"
strings="Contents/Resources/zh-Hans.lproj/InfoPlist.strings"
mkdir -p "$src/Contents/MacOS" "$src/$strings:h" "$dest"
cp /usr/bin/true "$src/Contents/MacOS/WeChat"
plutil -create xml1 "$info"
plutil -insert CFBundleIdentifier -string com.tencent.xinWeChat "$info"
plutil -insert CFBundleExecutable -string WeChat "$info"
plutil -insert CFBundleShortVersionString -string 4.1.10 "$info"
plutil -insert CFBundleVersion -string 10 "$info"
plutil -insert CFBundlePackageType -string APPL "$info"
plutil -insert CFBundleIconName -string AppIcon "$info"
plutil -create xml1 "$src/$strings"
plutil -insert CFBundleDisplayName -string 微信 "$src/$strings"
plutil -insert NSCameraUsageDescription -string 保留 "$src/$strings"
codesign --force --sign - "$src"

run() {
    "$tool" "$1" --source "$src" --dir "$dest"
}

expect_fail() {
    local reason=$1 result
    shift
    if result=$("$@" 2>&1); then
        print -u2 "本应拒绝：$*"
        exit 1
    fi
    [[ "$result" == *"$reason"* ]] || { print -u2 "$result"; exit 1; }
}

key() { plutil -extract "$1" raw "$copy/Contents/Info.plist"; }

run check
[[ ! -e "$copy" && ! -e "$dest/.wechat-duo" ]]
run install
codesign --verify --deep --strict "$copy"
[[ $(key CFBundleIdentifier) == com.tencent.xinWeChat.dual.gray ]]
[[ $(key CFBundleDisplayName) == WeChat2 ]]
[[ $(key CFBundleIconFile) == AppIcon ]]
if key CFBundleIconName >/dev/null 2>&1; then exit 1; fi
[[ $(plutil -extract CFBundleDisplayName raw "$copy/$strings") == WeChat2 ]]
[[ $(plutil -extract NSCameraUsageDescription raw "$copy/$strings") == 保留 ]]
cmp assets/WeChat2-Gray.icns "$copy/Contents/Resources/AppIcon.icns"
expect_fail '不会覆盖' run install
expect_fail '来源不是主微信' "$tool" install --source "$copy" --dir "$root/extra"
expect_fail '嵌套' "$tool" install --source "$src" --dir "$src/Contents"
expect_fail '只能回滚' "$tool" rollback "$src" --dir "$dest"

# 模拟早期副本的数字 ID；重建必须继续使用它。
plutil -replace CFBundleIdentifier -string com.tencent.xinWeChat.dual.12345 "$copy/Contents/Info.plist"
codesign --force --sign - "$copy"
plutil -replace CFBundleShortVersionString -string 4.1.11 "$info"
expect_fail 'codesign' run update
[[ $(key CFBundleShortVersionString) == 4.1.10 ]]
codesign --force --sign - "$src"
run update
[[ $(key CFBundleShortVersionString) == 4.1.11 ]]
[[ $(key CFBundleIdentifier) == com.tencent.xinWeChat.dual.12345 ]]
saved=("$dest/.wechat-duo/"*.backup)
[[ $#saved -eq 1 ]]
plutil -replace CFBundleShortVersionString -string 4.1.9 "$info"
codesign --force --sign - "$src"
expect_fail '拒绝降级' run update
"$tool" rollback "$saved[1]" --dir "$dest"
[[ $(key CFBundleShortVersionString) == 4.1.10 ]]
[[ $(key CFBundleIdentifier) == com.tencent.xinWeChat.dual.12345 ]]
[[ $(plutil -extract CFBundleShortVersionString raw "$saved[1]/Contents/Info.plist") == 4.1.11 ]]
codesign --verify --deep --strict "$copy"
codesign --verify --deep --strict "$src"
[[ $(plutil -extract CFBundleDisplayName raw "$src/$strings") == 微信 ]]
[[ $(plutil -extract CFBundleIdentifier raw "$info") == com.tencent.xinWeChat ]]
ln -s "$src" "$root/Wechat2.app"
expect_fail '符号链接' "$tool" update --source "$src" --dir "$root"
print "PASS: 创建、签名、灰色图标、本地化、更新、旧 ID、回滚和拒绝路径"
