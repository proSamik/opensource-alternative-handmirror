#!/bin/zsh
# Makes the sandboxed package for the Mac App Store. See docs/APP_STORE.md.
#   ./appstore.sh             build and sign build/appstore/<App>.pkg
#   ./appstore.sh --validate  also let Apple check it (the app must exist in App Store Connect)
#   ./appstore.sh --upload    also send it to App Store Connect. Raise CFBundleVersion before every upload.
# Needs "Apple Distribution" and "3rd Party Mac Developer Installer" certificates, a Mac App Store profile at
# ~/.appstoreconnect/<bundle ID>.provisionprofile (PROFILE to change), and for Apple's check the same API key as release.sh.
set -e -o pipefail
cd "${0:A:h}"
PB=/usr/libexec/PlistBuddy
NAME=$($PB -c "Print CFBundleExecutable" Info.plist) ID=$($PB -c "Print CFBundleIdentifier" Info.plist)
PROFILE=${PROFILE:-$HOME/.appstoreconnect/$ID.provisionprofile}
[[ -f $PROFILE ]] || { echo "No profile at $PROFILE"; exit 1 }
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
OUT=build/appstore APP="build/appstore/$NAME.app" PKG="build/appstore/${NAME// /-}.pkg"

ARCHS="arm64 x86_64" ./build.sh
rm -rf "$OUT"; mkdir -p "$OUT"
ditto "build/$NAME.app" "$APP"

# Xcode writes these; App Store Connect uses them to see which SDK the app was built with.
P="$APP/Contents/Info.plist" X=$(xcode-select -p)/../Info.plist SDK=$(xcrun --show-sdk-version) SDKBUILD=$(xcrun --show-sdk-build-version)
for kv in "DTPlatformName macosx" "DTPlatformVersion $SDK" "DTPlatformBuild $SDKBUILD" "DTSDKName macosx$SDK" "DTSDKBuild $SDKBUILD" \
          "DTCompiler com.apple.compilers.llvm.clang.1_0" "DTXcode $($PB -c 'Print DTXcode' $X)" "DTXcodeBuild $(xcodebuild -version | awk 'END {print $NF}')" \
          "BuildMachineOSBuild $(sw_vers -buildVersion)"; do
  $PB -c "Add :${kv%% *} string ${kv#* }" "$P"
done
$PB -c "Add :CFBundleSupportedPlatforms array" -c "Add :CFBundleSupportedPlatforms:0 string MacOSX" "$P"

cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
xattr -cr "$APP"
security cms -D -i "$PROFILE" > "$WORK/profile.plist"
cp AppStore.entitlements "$WORK/ent.plist"
for k in com.apple.application-identifier com.apple.developer.team-identifier; do
  $PB -c "Add :$k string $($PB -c "Print :Entitlements:$k" "$WORK/profile.plist")" "$WORK/ent.plist"
done
codesign --force --options runtime --timestamp --entitlements "$WORK/ent.plist" --sign "Apple Distribution" "$APP"
codesign --verify --strict "$APP"
productbuild --component "$APP" /Applications --sign "3rd Party Mac Developer Installer" "$PKG"
pkgutil --check-signature "$PKG" | head -2
echo "Built $PWD/$PKG"

[[ -z $1 ]] && exit 0
ENV_FILE=${RELEASE_ENV:-$HOME/.appstoreconnect/release.env}
[[ -f $ENV_FILE ]] && . "$ENV_FILE"
AUTH=(--api-key "${ASC_KEY_ID:?Set ASC_KEY_ID}" --api-issuer "${ASC_ISSUER_ID:?Set ASC_ISSUER_ID}")
xcrun altool --validate-app -f "$PKG" --type macos $AUTH
[[ $1 == --upload ]] && xcrun altool --upload-app -f "$PKG" --type macos $AUTH
exit 0
