#!/bin/bash
set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"

sdk_version="$(xcrun --show-sdk-version)"
swift build --configuration release -Xswiftc -warnings-as-errors \
    -Xlinker -platform_version -Xlinker macos -Xlinker 26.0 -Xlinker "$sdk_version"
binary_directory="$(swift build --configuration release --show-bin-path)"
otool -l "$binary_directory/LaunchDeck" | grep -q "sdk $sdk_version" || {
    echo "error: expected LaunchDeck to link against macOS SDK $sdk_version" >&2
    exit 1
}
output="$project_root/build/swift"
bundle="$output/LaunchDeck.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$binary_directory/LaunchDeck" "$bundle/Contents/MacOS/LaunchDeck"

icon_directory="$(mktemp -d)"
trap 'rm -rf "$icon_directory"' EXIT
iconset="$icon_directory/AppIcon.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" resources/icon.png --out "$iconset/icon_${size}x${size}.png" > /dev/null
    retina_size="$((size * 2))"
    sips -z "$retina_size" "$retina_size" resources/icon.png --out "$iconset/icon_${size}x${size}@2x.png" > /dev/null
done
iconutil --convert icns --output "$bundle/Contents/Resources/AppIcon.icns" "$iconset"
cp resources/Info.plist "$bundle/Contents/Info.plist"
printf 'APPL????' > "$bundle/Contents/PkgInfo"
plutil -lint "$bundle/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$bundle"
codesign --verify --deep --strict "$bundle"

staging="$icon_directory/dmg"
mkdir -p "$staging"
ditto "$bundle" "$staging/LaunchDeck.app"
ln -s /Applications "$staging/Applications"
hdiutil create -ov -format UDZO -volname LaunchDeck -srcfolder "$staging" "$output/LaunchDeck-0.2.0-arm64.dmg"
printf '\nApplication: %s\nDisk image: %s\n' "$bundle" "$output/LaunchDeck-0.2.0-arm64.dmg"
