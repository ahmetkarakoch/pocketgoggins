#!/usr/bin/env zsh
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"

SDK="$(DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun --sdk iphoneos --show-sdk-path)"
mkdir -p build

echo "Compiling fat (arm64 + arm64e) PocketGogginsSnitch.dylib..."
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer clang \
  -arch arm64 -arch arm64e \
  -dynamiclib \
  -fobjc-arc \
  -isysroot "$SDK" \
  -miphoneos-version-min=16.0 \
  -framework Foundation \
  -install_name /var/jb/usr/lib/TweakInject/PocketGogginsSnitch.dylib \
  -o build/PocketGogginsSnitch.dylib \
  PocketGogginsSnitch.m
ldid -S build/PocketGogginsSnitch.dylib

echo "Compiling fat (arm64 + arm64e) PocketGogginsShorts.dylib..."
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer clang \
  -arch arm64 -arch arm64e \
  -dynamiclib \
  -fobjc-arc \
  -isysroot "$SDK" \
  -miphoneos-version-min=16.0 \
  -framework Foundation \
  -framework UIKit \
  -install_name /var/jb/usr/lib/TweakInject/PocketGogginsShorts.dylib \
  -o build/PocketGogginsShorts.dylib \
  PocketGogginsShorts.m
ldid -S build/PocketGogginsShorts.dylib

echo "Built both tweaks in build/"
