#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# 把图形界面打包成可以双击打开的应用，输出到 dist/。
#
# 可选的环境变量（公开发布由 release.sh 设置）：
#   UNIVERSAL=1      同时支持 Apple 芯片和 Intel
#   SIGN_IDENTITY    开发者证书名称，不填就用本机签名
#   BUNDLE_ID        应用标识
set -euo pipefail
cd "$(dirname "$0")/.."

NAME="LANY"
# 内部标识、代码模块和数据目录沿用旧名 keepsome，改了会丢掉已有的设置和授权。
BUNDLE_ID="${BUNDLE_ID:-local.keepsome.app}"
VERSION="1.0.0"
BUILD="23"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP="dist/$NAME.app"

BUILD_ARGS=(-c release)
if [[ "${UNIVERSAL:-}" == 1 ]]; then BUILD_ARGS+=(--arch arm64 --arch x86_64); fi
swift build "${BUILD_ARGS[@]}" --product KeepSomeApp
BIN="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/KeepSomeApp" "$APP/Contents/MacOS/KeepSomeApp"
cp Sources/KeepSomeCore/Resources/rules.json LICENSE Assets/AppIcon.icns "$APP/Contents/Resources/"
# 界面字体和它的许可协议，协议要求两样放在一起。应用打开时从这里启用，见 Typeface.swift。
cp -R Assets/Fonts "$APP/Contents/Resources/Fonts"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundleDisplayName</key><string>$NAME</string>
    <key>LSHasLocalizedDisplayName</key><true/>
    <key>CFBundleExecutable</key><string>KeepSomeApp</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>zh-Hans</string><string>en</string></array>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>GPL-3.0</string>
    <key>NSAppleEventsUsageDescription</key><string>用来查看哪些 AI 工具会开机自启，并在你确认后停用或恢复。</string>
</dict>
</plist>
PLIST
# 应用名和系统授权提示的两种语言。
strings() {
    mkdir -p "$APP/Contents/Resources/$1.lproj"
    printf 'CFBundleDisplayName = "%s";\nCFBundleName = "%s";\nNSAppleEventsUsageDescription = "%s";\n' "$2" "$2" "$3" \
        > "$APP/Contents/Resources/$1.lproj/InfoPlist.strings"
}
strings zh-Hans "$NAME" "用来查看哪些 AI 工具会开机自启，并在你确认后停用或恢复。"
strings en "$NAME" "Used to see which AI tools open at login, and to turn them off or back on after you confirm."
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# 本机签名只能在自己的 Mac 上直接打开。公开发布需要开发者证书和公证，见 release.sh。
SIGN_ARGS=(--force --options runtime --entitlements scripts/KeepSome.entitlements --sign "$SIGN_IDENTITY")
if [[ "$SIGN_IDENTITY" == "Developer ID"* ]]; then SIGN_ARGS+=(--timestamp); fi
codesign "${SIGN_ARGS[@]}" "$APP"
codesign --verify --strict "$APP"
echo "已生成：${APP}（${VERSION}，$(lipo -archs "$APP/Contents/MacOS/KeepSomeApp")）"
