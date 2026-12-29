#!/bin/bash
# Builds the Steam Cloud screens as a small simulator app with a made-up Steam Cloud, and starts one case.
# usage: test_cloud_screens.sh <booted simulator UDID> <case>
#   first, conflict, download, slow, offline, again; signin talks to the real Steam (nothing is approved);
#   password approves by itself after a while, or takes the code GOOD1;
#   saves shows the list of older saves, saves-none the same without any, saves-cloud with Steam Cloud in step
set -euo pipefail
cd "$(dirname "$0")"
app="${TMPDIR:-/tmp}/CloudScreens.app"
rm -rf "$app"; mkdir -p "$app"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>CloudScreens</string>
<key>CFBundleIdentifier</key><string>local.cloudscreens</string>
<key>CFBundleName</key><string>CloudScreens</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>MinimumOSVersion</key><string>17.0</string>
<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
<key>UILaunchScreen</key><dict/>
<key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationLandscapeRight</string><string>UIInterfaceOrientationLandscapeLeft</string></array>
<key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/><key>UISceneConfigurations</key><dict>
<key>UIWindowSceneSessionRoleApplication</key><array><dict><key>UISceneConfigurationName</key><string>Default</string><key>UISceneDelegateClassName</key><string>Scene</string></dict></array></dict></dict>
<key>SHIMBlockNetwork</key><true/>
<key>SHIMSteamCloud</key><dict><key>app</key><integer>1875580</integer><key>game</key><string>Test game</string><key>folder</key><string>Library/Saves</string>
<key>files</key><array><string>save.yc</string><string>save.bak.yc</string></array><key>starts</key><string>[YCD</string><key>ends</key><string>};
</string></dict>
<key>SHIMSaveHistory</key><dict><key>app</key><integer>1875580</integer><key>game</key><string>Test game</string><key>folder</key><string>Library/Saves</string>
<key>files</key><array><string>save.yc</string><string>save.bak.yc</string></array><key>starts</key><string>[YCD</string><key>ends</key><string>};
</string><key>playtime</key><string>fPlayTime</string></dict>
</dict></plist>
PLIST
ent="${TMPDIR:-/tmp}/CloudScreens.ent"
echo '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>application-identifier</key><string>LOCAL.local.cloudscreens</string><key>keychain-access-groups</key><array><string>LOCAL.local.cloudscreens</string></array></dict></plist>' > "$ent"
xcrun -sdk iphonesimulator clang -fobjc-arc -target arm64-apple-ios17.0-simulator -I ../shim/overrides -Wall -o "$app/CloudScreens" test_cloud_screens.m \
  ../shim/overrides/AppKit_SteamCloud.m ../shim/overrides/AppKit_SteamCloudCore.m ../shim/overrides/AppKit_SaveHistory.m ../shim/overrides/AppKit_SaveHistoryCore.m ../shim/overrides/AppKit_NetworkBlock.m -framework UIKit -framework Foundation -framework CoreImage \
  -framework Security -framework QuartzCore -framework CoreGraphics -lz -Wl,-sectcreate,__TEXT,__entitlements,"$ent"
codesign -f -s - "$app" 2>/dev/null
xcrun simctl install "$1" "$app"
SIMCTL_CHILD_CASE="$2" xcrun simctl launch --terminate-running-process "$1" local.cloudscreens
