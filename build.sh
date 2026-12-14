#!/bin/zsh
set -eu
export MACOSX_DEPLOYMENT_TARGET=26.0
cd "$(dirname "$0")"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/iFan Control.app"
d="$app/Contents"
mkdir -p "$d/MacOS"
cat > "$d/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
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
partial="$stage/icons.plist"
swiftc -target arm64-apple-macosx26.0 SMC.swift Profiles.swift ProfileTests.swift -o "$stage/tests"
"$stage/tests"
xcrun actool "$PWD/Fan.icon" --compile "$d/Resources" --app-icon Fan --platform macosx --minimum-deployment-target 26.0 --output-partial-info-plist "$partial"
swiftc -target arm64-apple-macosx26.0 -O SMC.swift Control.swift -o "$d/MacOS/control"
"$d/MacOS/control" test
swiftc -target arm64-apple-macosx26.0 -O SMC.swift Profiles.swift Login.swift IFan.swift -o "$d/MacOS/iFan Control"
codesign --force --deep -s - "$app"
codesign --verify --strict --deep "$app"
ditto "$app" "iFan Control.app"
xattr -cr "iFan Control.app"
