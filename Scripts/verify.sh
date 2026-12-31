#!/bin/zsh -f
set -euo pipefail
cd "${0:A:h:h}"
app="$HOME/Applications/栖居.app"
cli="$HOME/.local/bin/qiju"
verify_args=()
case "${1:-}" in
    --build) app="$PWD/.build/栖居.app"; cli="$app/Contents/Resources/qiju" ;;
    --codex) verify_args=(--codex) ;;
    '') ;;
    *) echo "用法 ./Scripts/verify.sh [--build|--codex]" >&2; exit 2 ;;
esac
[[ -d "$app" && ! -L "$app" && -x "$cli" ]]
[[ "${cli:A}" == "${app:A}/Contents/Resources/qiju" ]]
[[ -x "$app/Contents/MacOS/Qiju" ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == org.devicehub.qiju ]]
codesign --verify --strict --deep "$app"
cmp Scripts/Info.plist "$app/Contents/Info.plist"
res="$app/Contents/Resources"
cmp LICENSE "$res/DeviceHub-LICENSE.txt"
cmp THIRD_PARTY_NOTICES.md "$res/THIRD_PARTY_NOTICES.md"
cmp Vendor/MijiaCore/LICENSE "$res/MijiaCore-LICENSE.txt"
cmp Vendor/MijiaCore/UPSTREAM.md "$res/MijiaCore-SOURCE.md"
for name in qiju hub.py qiju_mcp.py; do cmp "CLI/$name" "$res/$name"; done
[[ "$("$cli" --version)" == "栖居 $(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" ]]
/usr/bin/python3 -IB Scripts/verify_mcp.py "$cli" "${verify_args[@]}"
echo "栖居签名、许可、应用与命令行核验通过"
