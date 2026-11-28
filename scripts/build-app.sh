#!/bin/sh
# Builds "dist/Baryon Sweeper.app", ad-hoc signed.
set -eu
cd "$(dirname "$0")/.."

VERSION=${VERSION:-1.0.0}

# Universal binaries (Apple Silicon and Intel). One build per architecture, then lipo: building
# both at once needs Xcode's build system, which the Command Line Tools lack.
for arch in arm64 x86_64; do
  swift build -c release --triple "$arch-apple-macosx14.0"
done
BIN_ARM=$(swift build -c release --triple arm64-apple-macosx14.0 --show-bin-path)
BIN_X86=$(swift build -c release --triple x86_64-apple-macosx14.0 --show-bin-path)
universal() { lipo -create "$BIN_ARM/$1" "$BIN_X86/$1" -output "$2"; }
mkdir -p dist

# make_icon SOURCE_IMAGE APP: converts any image sips can read into the app's AppIcon.icns.
make_icon() {
  ICONSET=$(mktemp -d)/AppIcon.iconset
  mkdir -p "$ICONSET"
  sips -s format png "$1" --out "$ICONSET/base.png" >/dev/null
  for size in 16 32 128 256 512; do
    sips -z $size $size "$ICONSET/base.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z $double $double "$ICONSET/base.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
  done
  rm "$ICONSET/base.png"
  iconutil -c icns "$ICONSET" -o "$2/Contents/Resources/AppIcon.icns"
}

# make_app NAME EXECUTABLE BUNDLE_ID ICON [EXTRA_PLIST_KEYS]
make_app() {
  APP="dist/$1.app"
  rm -rf "$APP"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  universal "$2" "$APP/Contents/MacOS/$2"
  make_icon "$4" "$APP"
  cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$1</string>
  <key>CFBundleDisplayName</key><string>$1</string>
  <key>CFBundleIdentifier</key><string>$3</string>
  <key>CFBundleExecutable</key><string>$2</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>${5:-}
</dict>
</plist>
PLIST
}

make_app "Baryon Sweeper" BaryonSweeper local.psp.baryonsweeper Resources/sweeper.png
plutil -lint -s "dist/Baryon Sweeper.app/Contents/Info.plist"
codesign --force --sign - "dist/Baryon Sweeper.app"
echo "Built dist/Baryon Sweeper.app"
