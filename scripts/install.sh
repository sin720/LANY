#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# 编译并安装到这台 Mac 的“应用程序”，已经装过就更新。
#
# 有 Apple Development 证书时用它签名：签名身份不变，更新后不用重新授权。
# 没有就用本机签名，每次更新后 macOS 可能要你重新允许“App 管理”等权限。
set -euo pipefail
cd "$(dirname "$0")/.."

TARGET="/Applications/LANY.app"
BUILT="dist/LANY.app"

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: .*\)"/\1/p' | head -1)"
    export SIGN_IDENTITY="${SIGN_IDENTITY:--}"
fi
./scripts/build-app.sh

ID="$(plutil -extract CFBundleIdentifier raw "$BUILT/Contents/Info.plist")"
if [[ -e "$TARGET" ]]; then
    OLD="$(plutil -extract CFBundleIdentifier raw "$TARGET/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$OLD" != "$ID" ]]; then echo "$TARGET 是另一个应用（${OLD:-无法识别}），没有覆盖。" >&2; exit 1; fi
fi

# 清理进行到一半时不能换掉应用，所以只请你退出，不强制结束。
if pgrep -xq KeepSomeApp; then echo "“LANY”（旧名“去留”）正在运行，请先退出，再运行一次。" >&2; exit 1; fi

# 先完整复制到旁边再替换，中途失败也不会留下半个应用。
STAGED="/Applications/.LANY-installing.app"
rm -rf "$STAGED"
ditto "$BUILT" "$STAGED"
codesign --verify --strict "$STAGED"
rm -rf "$TARGET"
mv "$STAGED" "$TARGET"
# 只留一份，免得聚焦搜索里出现两个“LANY”。
rm -rf "$BUILT"
# 改名前装的是 KeepSome.app，标识相同才移走，放进废纸篓。
LEGACY="/Applications/KeepSome.app"
if [[ "$(plutil -extract CFBundleIdentifier raw "$LEGACY/Contents/Info.plist" 2>/dev/null || true)" == "$ID" ]]; then
    mv "$LEGACY" "$HOME/.Trash/KeepSome-$(date +%Y%m%d%H%M%S).app" || echo "旧版没有移走，请手动删除：$LEGACY" >&2
fi
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET" || true
echo "已安装：$TARGET"
