#!/bin/zsh
set -eu
cd "$(dirname "$0")"
d="iFan Control.app/Contents"
mkdir -p "$d/MacOS"
cat > "$d/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.eduardoruisjbv.iFanControl</string>
<key>CFBundleExecutable</key><string>iFan Control</string>
<key>CFBundleName</key><string>iFan Control</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconName</key><string>Fan</string>
<key>CFBundleIconFile</key><string>Fan</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
mkdir -p "$d/Resources"
partial=$(mktemp)
trap 'rm -f "$partial"' EXIT
xcrun actool Fan.icon --compile "$d/Resources" --app-icon Fan --platform macosx --minimum-deployment-target 26.0 --output-partial-info-plist "$partial"
swiftc -O SMC.swift Control.swift -o "$d/MacOS/control"
"$d/MacOS/control" test
swiftc -O SMC.swift IFan.swift -o "$d/MacOS/iFan Control"
xattr -cr "iFan Control.app"
codesign --force --deep -s - "iFan Control.app"
