#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# 生成可以公开发布的安装包：编译、签名、公证、打包，并生成 Homebrew 配置。
# 只在本机生成文件并提交给 Apple 公证，不会上传到 GitHub。
#
# 需要先设置：
#   SIGN_IDENTITY    "Developer ID Application: 名字 (团队编号)"
#   NOTARY_PROFILE   公证凭据的名称，用 xcrun notarytool store-credentials 保存
#   BUNDLE_ID        正式的应用标识
#   GITHUB_REPO      用户名/仓库名
#
# DRY_RUN=1 用本机签名走一遍流程，跳过公证，产物不能发布。
set -euo pipefail
cd "$(dirname "$0")/.."

APP="dist/KeepSome.app"
if [[ "${DRY_RUN:-}" == 1 ]]; then
    SIGN_IDENTITY="-"
    GITHUB_REPO="${GITHUB_REPO:-example/keepsome}"
    BUNDLE_ID="${BUNDLE_ID:-local.keepsome.app}"
else
    for name in SIGN_IDENTITY NOTARY_PROFILE BUNDLE_ID GITHUB_REPO; do
        if [[ -z "${!name:-}" ]]; then echo "缺少 $name，用法见脚本开头。" >&2; exit 2; fi
    done
    if [[ "$SIGN_IDENTITY" != "Developer ID Application:"* ]]; then
        echo "公开发布要用 Developer ID Application 证书，其他证书签名的应用会被拦截。" >&2; exit 2
    fi
    if [[ "$BUNDLE_ID" == local.* ]]; then echo "请换成正式的应用标识。" >&2; exit 2; fi
fi
export SIGN_IDENTITY BUNDLE_ID

swift test
swift run keepsome rules check Sources/KeepSomeCore/Resources/rules.json
UNIVERSAL=1 ./scripts/build-app.sh

VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
ZIP="dist/KeepSome-$VERSION.zip"
rm -f dist/KeepSome-*.zip dist/keepsome.rb

if [[ "${DRY_RUN:-}" == 1 ]]; then
    echo "试运行：跳过公证，这个安装包不能发布。"
else
    # 公证没通过时脚本会停在这里，不会留下看似可用的安装包。
    UPLOAD="$(mktemp -d)/KeepSome.zip"
    ditto -c -k --keepParent "$APP" "$UPLOAD"
    xcrun notarytool submit "$UPLOAD" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    spctl --assess --type execute --verbose "$APP"
fi
ditto -c -k --keepParent "$APP" "$ZIP"

SHA="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
cat > dist/keepsome.rb <<CASK
cask "keepsome" do
  version "$VERSION"
  sha256 "$SHA"

  url "https://github.com/$GITHUB_REPO/releases/download/v#{version}/KeepSome-#{version}.zip"
  name "KeepSome"
  name "去留"
  desc "See which AI tools are installed and clean up the ones you no longer use"
  homepage "https://github.com/$GITHUB_REPO"

  depends_on macos: :sonoma

  app "KeepSome.app"

  zap trash: [
    "~/Library/Application Support/KeepSome",
    "~/Library/Preferences/$BUNDLE_ID.plist",
  ]
end
CASK
echo "安装包：$ZIP"
echo "Homebrew 配置：dist/keepsome.rb"
