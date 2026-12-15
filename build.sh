#!/bin/bash
set -eu
cd "$(dirname "$0")"
minimum=13.0
app=build/Zapret.app
mkdir -p "$app/Contents/"{MacOS,Resources}
engine=${UTUNWS_PATH:-"/Library/Application Support/Zapret/bin/utunws"}
if [ ! -f "$engine" ]; then
    echo "Укажите UTUNWS_PATH для сборки с локальным utunws" >&2
    exit 1
fi
if [ "$(lipo -archs "$engine")" = arm64 ]; then
    cp "$engine" build/utunws
else
    lipo "$engine" -thin arm64 -output build/utunws
fi
test "$(shasum -a 256 build/utunws | cut -d' ' -f1)" = a9661969ff6fe401f764559102d13a58f04d226633080a080067510f946a9ef0 || { echo "Неизвестная версия utunws" >&2; exit 1; }
install -m 755 build/utunws "$app/Contents/MacOS/utunws"
cp Resources/LICENSE.txt "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Zapret</string>
<key>CFBundleIdentifier</key><string>local.zapret.mac</string>
<key>CFBundleName</key><string>Zapret</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0.0</string>
<key>CFBundleVersion</key><string>13</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>$minimum</string>
<key>CFBundleIconFile</key><string>Zapret.icns</string>
</dict></plist>
PLIST
swiftc -parse-as-library -module-cache-path build/cache Icon.swift -o build/icon
build/icon
cp build/Zapret.icns "$app/Contents/Resources/"
bash embed.sh
flags=(-module-cache-path build/cache -target "arm64-apple-macos$minimum" -Osize Service.swift Command.swift Strategy.swift build/Embedded.swift)
swiftc "${flags[@]}" Helper.swift -o "$app/Contents/MacOS/ZapretEngine"
swiftc "${flags[@]}" Engine.swift Setup.swift Updates.swift App.swift -o "$app/Contents/MacOS/Zapret"
codesign --force --options runtime -s - "$app/Contents/MacOS/ZapretEngine"
codesign --force --options runtime -s - "$app"
codesign --verify --deep --strict --all-architectures "$app"
