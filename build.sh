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
<key>CFBundleShortVersionString</key><string>0.3.0</string>
<key>CFBundleVersion</key><string>3</string>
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
mkdir -p "$d/Resources" "$d/Library/LaunchDaemons"
cat > "$d/Library/LaunchDaemons/io.github.eduardoruisjbv.iFanControl.daemon.plist" <<'DAEMON'
<plist version="1.0"><dict>
<key>Label</key><string>io.github.eduardoruisjbv.iFanControl.daemon</string>
<key>BundleProgram</key><string>Contents/MacOS/control</string>
<key>ProgramArguments</key><array><string>control</string><string>daemon</string></array>
<key>AssociatedBundleIdentifiers</key><array><string>io.github.eduardoruisjbv.iFanControl</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
<key>ProcessType</key><string>Interactive</string>
</dict></plist>
DAEMON
plutil -lint "$d/Library/LaunchDaemons/io.github.eduardoruisjbv.iFanControl.daemon.plist"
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
