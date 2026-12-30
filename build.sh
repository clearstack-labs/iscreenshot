#!/bin/sh
# Tests, builds and signs iScreenshot.app, installs it in /Applications and relaunches it.
# A stable signing identity keeps the Screen Recording permission across rebuilds.
#
# ./build.sh release   makes build/iScreenshot-<version>.zip for download instead: Intel and Apple silicon,
#                      signed with Developer ID and notarized by Apple. Installs and publishes nothing.
set -eu
cd "$(dirname "$0")"
version=1.1.0
identity="Apple Development"
archs= timestamp=
if [ "${1:-}" = release ]; then
    team=NDT2UUV6J6 # Clearstack Labs. The keychain may also hold other companies' Developer ID certificates.
    identity=$(security find-identity -v -p codesigning | grep "Developer ID Application: .*($team)" | awk 'NR == 1 { print $2 }')
    if [ -z "$identity" ]; then
        echo "No Developer ID Application certificate for team $team. The account holder makes one in" >&2
        echo "Xcode > Settings > Accounts > Manage Certificates." >&2
        exit 1
    fi
    archs="--arch arm64 --arch x86_64" timestamp=--timestamp # Apple requires it for notarizing
fi
swift test
swift build -c release $archs
app=build/iScreenshot.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp AppIcon.icns "$app/Contents/Resources/"
cp "$(swift build -c release $archs --show-bin-path)/iScreenshot" "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.clearstacklabs.iscreenshot</string>
<key>CFBundleName</key><string>iScreenshot</string>
<key>CFBundleExecutable</key><string>iScreenshot</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --options runtime $timestamp --sign "$identity" "$app"
codesign --verify --strict "$app"

if [ "${1:-}" = release ]; then
    zip="build/iScreenshot-$version.zip"
    rm -f "$zip"
    ditto -c -k --keepParent "$app" "$zip"
    xcrun notarytool submit "$zip" --keychain-profile iscreenshot --wait
    xcrun stapler staple "$app" # fails if Apple did not accept the app
    spctl --assess --type execute --verbose "$app"
    rm "$zip"
    ditto -c -k --keepParent "$app" "$zip" # again, now with Apple's ticket inside
    echo "Ready to publish: $zip"
    exit
fi

# Ask the running copy to quit normally, so it can still warn about unsaved screenshots.
osascript -l JavaScript -e 'ObjC.import("AppKit")
$.NSRunningApplication.runningApplicationsWithBundleIdentifier("com.clearstacklabs.iscreenshot").js.forEach(a => a.terminate)' >/dev/null
tries=0
while pgrep -xq iScreenshot; do
    tries=$((tries + 1))
    if [ $tries -gt 60 ]; then
        echo "iScreenshot is still open, so nothing was installed. Quit it and run ./build.sh again." >&2
        exit 1
    fi
    sleep 0.5
done

installed=/Applications/iScreenshot.app
rm -rf "$installed"
ditto "$app" "$installed"
open "$installed"
echo "Installed and launched $installed"
