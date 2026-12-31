#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p .build/AppIcon.iconset
app=".build/栖居.app"
if [[ -L "$app" ]]; then echo '构建路径是软链接，停止。' >&2; exit 1; fi
if [[ -d "$app" ]]; then
    previous="$(mktemp -d "$PWD/.build/build.XXXXXXXX")"
    mv "$app" "$previous/last-build.bundle"
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
flags=(-swift-version 5 -target "$(uname -m)-apple-macosx14.0")
swiftc "${flags[@]}" Scripts/Icon.swift Sources/Artwork.swift -o .build/icon
.build/icon
iconutil -c icns .build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
./Scripts/core.sh
swiftc "${flags[@]}" -O -file-prefix-map "$PWD=." -debug-prefix-map "$PWD=." -I .build/Core -L .build/Core -lMijiaCore Sources/*.swift -o "$app/Contents/MacOS/Qiju"
cp Vendor/MijiaCore/LICENSE "$app/Contents/Resources/MijiaCore-LICENSE.txt"
cp Vendor/MijiaCore/UPSTREAM.md "$app/Contents/Resources/MijiaCore-SOURCE.md"
cp LICENSE "$app/Contents/Resources/DeviceHub-LICENSE.txt"
cp THIRD_PARTY_NOTICES.md "$app/Contents/Resources/THIRD_PARTY_NOTICES.md"
cp CLI/qiju CLI/hub.py CLI/qiju_mcp.py "$app/Contents/Resources/"
cp Scripts/Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
# Optional personal signing identity. No team ID or provisioning profile is bundled.
identity="${SIGN_IDENTITY:--}"
codesign --force --sign "$identity" --timestamp=none --identifier org.devicehub.qiju "$app"
codesign --verify --deep --strict "$app"
echo "已构建 $app"
