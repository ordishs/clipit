#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?Usage: scripts/release.sh <version> [--publish]}"
PUBLISH="${2:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-prreview-notary}"
TAP_DIR="${TAP_DIR:-$(brew --repository ordishs/tap)}"
ZIP="build/ClipIt-$VERSION.zip"

export VERSION RELEASE=1
./build.sh

echo "==> Notarizing"
ditto -c -k --keepParent build/ClipIt.app "build/notarize.zip"
xcrun notarytool submit build/notarize.zip --keychain-profile "$NOTARY_PROFILE" --wait
rm build/notarize.zip
xcrun stapler staple build/ClipIt.app
spctl --assess --type execute --verbose build/ClipIt.app

ditto -c -k --keepParent build/ClipIt.app "$ZIP"
SHA="$(shasum -a 256 "$ZIP" | awk '{print $1}')"

CASK="build/clipit.rb"
cat > "$CASK" <<CASK
cask "clipit" do
  version "$VERSION"
  sha256 "$SHA"

  url "https://github.com/ordishs/clipit/releases/download/v#{version}/ClipIt-#{version}.zip"
  name "ClipIt"
  desc "Clipboard history popup on Shift-Command-V"
  homepage "https://github.com/ordishs/clipit"

  depends_on macos: :sonoma

  app "ClipIt.app"

  zap trash: "~/Library/Application Support/ClipIt"
end
CASK

echo "zip:    $ZIP"
echo "sha256: $SHA"
echo "cask:   $CASK"

if [ "$PUBLISH" = "--publish" ]; then
    git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null || git tag "v$VERSION"
    git push origin master "v$VERSION"

    if gh release view "v$VERSION" --repo ordishs/clipit >/dev/null 2>&1; then
        gh release upload "v$VERSION" "$ZIP" --repo ordishs/clipit --clobber
    else
        gh release create "v$VERSION" "$ZIP" --repo ordishs/clipit --title "v$VERSION" --notes "ClipIt $VERSION"
    fi

    mkdir -p "$TAP_DIR/Casks"
    cp "$CASK" "$TAP_DIR/Casks/clipit.rb"
    git -C "$TAP_DIR" add Casks/clipit.rb

    if git -C "$TAP_DIR" diff --cached --quiet; then
        echo "tap already up to date"
    else
        git -C "$TAP_DIR" commit -q -m "clipit $VERSION"
    fi

    git -C "$TAP_DIR" push
fi
