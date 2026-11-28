#!/bin/sh
# Builds the app and publishes it as a GitHub release. Usage: scripts/release.sh 1.0.0
set -eu
cd "$(dirname "$0")/.."
VERSION=${1:?usage: scripts/release.sh VERSION, for example 1.0.0}

if [ -n "$(git status --porcelain)" ]; then echo "Commit your changes first." >&2; exit 1; fi
git fetch -q origin
if [ "$(git rev-parse HEAD)" != "$(git rev-parse origin/main)" ]; then
  echo "Push main first: the release is tagged on origin/main." >&2; exit 1
fi

VERSION=$VERSION scripts/build-app.sh
OUT=dist/release
rm -rf "$OUT" && mkdir -p "$OUT"
# Without extended attributes, the zip holds no ._ metadata files. The code signature does not use them.
ditto -c -k --norsrc --noextattr --noqtn --noacl --keepParent "dist/Baryon Sweeper.app" "$OUT/Baryon-Sweeper-$VERSION.zip"
(cd "$OUT" && shasum -a 256 *.zip > SHA256SUMS.txt)
sed "s/@VERSION@/$VERSION/g" scripts/release-notes.md > "$OUT/notes.md"
gh release create "v$VERSION" --target main --title "Baryon Sweeper $VERSION" \
  --notes-file "$OUT/notes.md" "$OUT"/*.zip "$OUT/SHA256SUMS.txt"
