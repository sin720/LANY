#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# 生成可以公开发布的安装包：编译、签名、公证、打包，并生成 Homebrew 配置。
# 只在本机生成文件并提交给 Apple 公证，不会上传到 GitHub。
#
# 可选：
#   BUNDLE_ID        正式的应用标识，默认 io.github.sin720.lany
#   GITHUB_REPO      用户名/仓库名，默认 sin720/LANY
#
# 正式发布（经过 Apple 公证，下载后可以直接打开）还需要：
#   SIGN_IDENTITY    "Developer ID Application: 名字 (团队编号)"
#   NOTARY_PROFILE   公证凭据的名称，用 xcrun notarytool store-credentials 保存
#
# UNNOTARIZED=1 没有 Developer ID 证书时用：本机签名，不公证。产物可以发布，
#               但别人第一次打开会被 macOS 拦截，要到“系统设置 › 隐私与安全性”里点“仍要打开”；
#               每次更新后签名都不一样，用户要重新授权。
# DRY_RUN=1     用本机签名和本机标识走一遍流程，产物不能发布。
set -euo pipefail
cd "$(dirname "$0")/.."

APP="dist/LANY.app"
GITHUB_REPO="${GITHUB_REPO:-sin720/LANY}"
NOTARIZE=0
if [[ "${DRY_RUN:-}" == 1 ]]; then
    SIGN_IDENTITY="-"
    BUNDLE_ID="${BUNDLE_ID:-local.keepsome.app}"
else
    BUNDLE_ID="${BUNDLE_ID:-io.github.sin720.lany}"
    if [[ "$BUNDLE_ID" == local.* ]]; then echo "请换成正式的应用标识。" >&2; exit 2; fi
    if [[ "${UNNOTARIZED:-}" == 1 ]]; then
        # 不用 Apple Development 证书：它过不了门禁，还会把开发者的姓名写进安装包。
        SIGN_IDENTITY="-"
    else
        NOTARIZE=1
        for name in SIGN_IDENTITY NOTARY_PROFILE; do
            if [[ -z "${!name:-}" ]]; then echo "缺少 ${name}，用法见脚本开头。" >&2; exit 2; fi
        done
        if [[ "$SIGN_IDENTITY" != "Developer ID Application:"* ]]; then
            echo "正式发布要用 Developer ID Application 证书。没有的话用 UNNOTARIZED=1。" >&2; exit 2
        fi
    fi
fi
export SIGN_IDENTITY BUNDLE_ID

swift test
swift run keepsome rules check Sources/KeepSomeCore/Resources/rules.json
UNIVERSAL=1 ./scripts/build-app.sh

VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
# 文件名不带版本号，README 里的下载链接 releases/latest/download/LANY.zip 才能一直指向最新版。
ZIP="dist/LANY.zip"
rm -f dist/LANY.zip dist/LANY-*.zip dist/lany.rb

if [[ "${DRY_RUN:-}" == 1 ]]; then
    echo "试运行：跳过公证，这个安装包不能发布。"
elif [[ "$NOTARIZE" == 0 ]]; then
    echo "未公证：别人第一次打开时要到“系统设置 › 隐私与安全性”里点“仍要打开”。"
else
    # 公证没通过时脚本会停在这里，不会留下看似可用的安装包。
    UPLOAD="$(mktemp -d)/LANY.zip"
    ditto -c -k --keepParent "$APP" "$UPLOAD"
    xcrun notarytool submit "$UPLOAD" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    spctl --assess --type execute --verbose "$APP"
fi
ditto -c -k --keepParent "$APP" "$ZIP"

SHA="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
cat > dist/lany.rb <<CASK
cask "lany" do
  version "$VERSION"
  sha256 "$SHA"

  url "https://github.com/$GITHUB_REPO/releases/download/v#{version}/LANY.zip"
  name "LANY"
  desc "See which AI tools are installed and clean up the ones you no longer use"
  homepage "https://github.com/$GITHUB_REPO"

  depends_on macos: :sonoma

  app "LANY.app"

  zap trash: [
    "~/Library/Application Support/KeepSome",
    "~/Library/Preferences/$BUNDLE_ID.plist",
  ]
end
CASK
echo "安装包：$ZIP"
echo "Homebrew 配置：dist/lany.rb"
