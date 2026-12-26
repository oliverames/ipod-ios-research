#!/bin/bash
# Builds "iPod Simulator.app" into .build, signed for this Mac only.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build ${JOBS:+-j "$JOBS"} -c release --product iPodSimulator
bin="$(swift build -c release --show-bin-path)/iPodSimulator"
app="$PWD/.build/iPod Simulator.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
xcrun actool "$PWD/Resources/AppIcon.icon" --compile "$app/Contents/Resources" --platform macosx --minimum-deployment-target 27.0 \
    --app-icon AppIcon --output-partial-info-plist "$PWD/.build/icon.plist" >/dev/null
cp "$bin" "$app/Contents/MacOS/iPodSimulator"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>iPod Simulator</string>
    <key>CFBundleIdentifier</key><string>com.oliverames.ipodsimulator</string>
    <key>CFBundleExecutable</key><string>iPodSimulator</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIconName</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>27.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSExceptionDomains</key>
        <dict>
            <key>appldnld.apple.com</key>
            <dict><key>NSExceptionAllowsInsecureHTTPLoads</key><true/></dict>
        </dict>
    </dict>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
echo "$app"
