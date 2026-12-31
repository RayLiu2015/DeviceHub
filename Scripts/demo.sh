#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
demo="$PWD/.build/ui-test/栖居测试.app"
mkdir -p "$demo/Contents/MacOS" "$demo/Contents/Resources"
cp Scripts/Info.plist "$demo/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string org.devicehub.qiju.Demo "$demo/Contents/Info.plist"
plutil -remove CFBundleURLTypes "$demo/Contents/Info.plist"
plutil -replace CFBundleName -string 栖居测试 "$demo/Contents/Info.plist"
plutil -replace CFBundleDisplayName -string 栖居测试 "$demo/Contents/Info.plist"
plutil -replace CFBundleExecutable -string QijuTest "$demo/Contents/Info.plist"
cp .build/栖居.app/Contents/MacOS/Qiju "$demo/Contents/MacOS/QijuTest"
cp .build/栖居.app/Contents/Resources/AppIcon.icns "$demo/Contents/Resources/"
cp .build/栖居.app/Contents/Resources/{DeviceHub-LICENSE.txt,MijiaCore-LICENSE.txt,MijiaCore-SOURCE.md,THIRD_PARTY_NOTICES.md} "$demo/Contents/Resources/"
cp Tests/demo_cli.py "$demo/Contents/Resources/"
cat > "$demo/Contents/Resources/qiju" <<'STUB'
#!/bin/zsh
exec /usr/bin/python3 -IB "${0:A:h}/demo_cli.py" "$@"
STUB
chmod +x "$demo/Contents/Resources/qiju"
echo '{"on":0,"humidity":45,"writes":0}' > "$PWD/.build/ui-test/simulation.json"
codesign -f -s - "$demo"
codesign --verify --strict "$demo"
[[ ! -e "$demo/Contents/Resources/hub.py" ]]
"$demo/Contents/Resources/qiju" list --json
echo "$demo"
