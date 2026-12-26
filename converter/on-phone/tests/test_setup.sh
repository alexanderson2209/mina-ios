#!/bin/bash
# Builds the setup screens (Setup.m) and a stand-in for SideStore as simulator apps, with made-up certificates, and
# starts the first. usage: [FORGET=1] [AS=other] [PICK=rsa.p12|ec.p12|nokey.p12] test_setup.sh <booted simulator UDID>
# AGAIN=1 only starts it. PICK is the file that "Choose a file" gives; the password of all of them is "test".
set -euo pipefail
cd "$(dirname "$0")"
start() { SIMCTL_CHILD_FORGET="${FORGET:-}" SIMCTL_CHILD_AS="${AS:-rsa}" SIMCTL_CHILD_PICK="${PICK:-}" xcrun simctl launch --terminate-running-process "$1" local.setuptest; }
[ -z "${AGAIN:-}" ] || { start "$1"; exit; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
. ./make_test_certs.sh
app="$W/SetupTest.app"; store="$W/StandIn.app"; mkdir -p "$app" "$app/Mac/Contents/MacOS" "$store"
plist() {  # app folder, name, scheme
cat > "$1/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$2</string><key>CFBundleIdentifier</key><string>local.$(echo "$2" | tr A-Z a-z)</string><key>CFBundleName</key><string>$2</string>
<key>CFBundlePackageType</key><string>APPL</string><key>CFBundleVersion</key><string>1</string><key>MinimumOSVersion</key><string>17.0</string>
<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array><key>UILaunchScreen</key><dict/>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>local</string><key>CFBundleURLSchemes</key><array><string>$3</string></array></dict></array>
<key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationLandscapeRight</string><string>UIInterfaceOrientationLandscapeLeft</string><string>UIInterfaceOrientationPortrait</string></array>
<key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/><key>UISceneConfigurations</key><dict>
<key>UIWindowSceneSessionRoleApplication</key><array><dict><key>UISceneConfigurationName</key><string>Default</string><key>UISceneDelegateClassName</key><string>Scene</string></dict></array></dict></dict>
</dict></plist>
P
}
plist "$app" SetupTest setup-test; plist "$store" StandIn sidestore
cp "$W/rsa.p12" "$W/ec.p12" "$W/nokey.p12" "$app/"; cp "$W/rsa.p12" "$store/"
# the game, and "this app" signed by two different people
echo 'int main(void) { return 42; }' > "$W/tiny.c"
xcrun -sdk macosx clang -arch arm64 -mmacosx-version-min=11.0 "$W/tiny.c" -o "$app/Mac/Contents/MacOS/tiny"
python3 -I - "$app" <<'P'
import hashlib, plistlib, sys
b = open(sys.argv[1] + '/Mac/Contents/MacOS/tiny', 'rb').read()
plistlib.dump({'files': [{'path': 'Contents/MacOS/tiny', 'program': True, 'sha256': hashlib.sha256(b).hexdigest(), 'minos': 17 << 16, 'sdk': 27 << 16 | 1 << 8, 'libraries': {}, 'patches': []}]}, open(sys.argv[1] + '/recipe.plist', 'wb'))
P
cat > "$W/sign.m" <<'M'
#import "LocalSign.m"
int main(int argc, char **argv) { @autoreleasepool {
    NSString *w = @(argv[1]); NSData *(^in)(NSString *) = ^(NSString *n) { return [NSData dataWithContentsOfFile:[w stringByAppendingPathComponent:n]]; };
    for (NSString *n in @[@"rsa", @"ec"]) {
        LocalIdentity *i = [LocalIdentity identityWithP12:in([n stringByAppendingString:@".p12"]) password:@"test" error:NULL];
        i.issuers = @[in(@"middle.der"), in(@"root.der")];
        if (![LocalSign(in(@"plain.dylib"), @"me", i, NULL) writeToFile:[w stringByAppendingPathComponent:[@"signed-" stringByAppendingString:[n isEqual:@"ec"] ? @"other" : n]] atomically:YES]) return 1;
    }
    return 0;
} }
M
echo 'int answer(void) { return 42; }' > "$W/small.c"; xcrun -sdk macosx clang -arch arm64 -dynamiclib -Wl,-no_adhoc_codesign "$W/small.c" -o "$W/plain.dylib"
xcrun -sdk macosx clang -fobjc-arc -I .. "$W/sign.m" ../LocalConvert.m -framework Foundation -framework Security -o "$W/sign"
"$W/sign" "$W"; cp "$W/signed-rsa" "$W/signed-other" "$app/"
echo '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>application-identifier</key><string>LOCAL.local.setuptest</string><key>keychain-access-groups</key><array><string>LOCAL.local.setuptest</string></array></dict></plist>' > "$W/ent"
cc=(xcrun -sdk iphonesimulator clang -fobjc-arc -target arm64-apple-ios17.0-simulator -I ../../shim/overrides -Wall -framework UIKit -framework Foundation)
"${cc[@]}" -o "$app/SetupTest" test_setup.m ../Setup.m ../LocalConvert.m ../LocalSign.m ../../shim/overrides/AppKit_SteamCloud.m ../../shim/overrides/AppKit_SteamCloudCore.m ../../shim/overrides/AppKit_NetworkBlock.m \
  -framework CoreImage -framework Security -framework QuartzCore -framework CoreGraphics -framework UniformTypeIdentifiers -lz -Wl,-sectcreate,__TEXT,__entitlements,"$W/ent" &
"${cc[@]}" -o "$store/StandIn" test_setup_sidestore.m & wait
codesign -f -s - "$app" "$store" 2>/dev/null
xcrun simctl install "$1" "$store"; xcrun simctl install "$1" "$app"
start "$1"
