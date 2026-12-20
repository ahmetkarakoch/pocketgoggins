#!/usr/bin/env zsh
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$APP_DIR"

if [[ ! -d "/Applications/Xcode.app" ]]; then
  echo "Xcode.app is required in /Applications."
  exit 1
fi

export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"

if [[ ! -d "Shared/Assets.xcassets" && -d "Shared/Assets.default" ]]; then
  echo "Copying Assets.default -> Assets.xcassets..."
  cp -R "Shared/Assets.default" "Shared/Assets.xcassets"
fi

echo "1) Generating PocketGoggins.xcodeproj..."
xcodegen generate

echo "2) Building universal macOS app (Pocket Goggins: arm64 + x86_64)..."
xcodebuild \
  -project PocketGoggins.xcodeproj \
  -scheme PocketGogginsMac \
  -configuration Release \
  -derivedDataPath build/DerivedData \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  build

MAC_APP="build/DerivedData/Build/Products/Release/Pocket Goggins.app"
xattr -cr "$MAC_APP"
codesign --force --deep --sign - "$MAC_APP"
codesign --verify --deep --strict --verbose=2 "$MAC_APP"
echo "Built macOS app: $MAC_APP"

echo "3) Building iOS app (Pocket Goggins)..."
xcodebuild \
  -project PocketGoggins.xcodeproj \
  -scheme PocketGogginsIOS \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath build/DerivedData \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  build

IOS_APP="build/DerivedData/Build/Products/Release-iphoneos/Pocket Goggins.app"
rm -rf build/Payload build/PocketGoggins.ipa
mkdir -p build/Payload
cp -R "$IOS_APP" build/Payload/
ldid -SiOS/iOS.entitlements "build/Payload/Pocket Goggins.app"
(cd build && zip -qry PocketGoggins.ipa Payload)

echo "Built IPA: $APP_DIR/build/PocketGoggins.ipa"
