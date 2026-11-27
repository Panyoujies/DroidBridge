#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIGURATION="${1:-Release}"
case "$CONFIGURATION" in
  Debug|Release) ;;
  *)
    echo "用法: $0 [Debug|Release]" >&2
    exit 2
    ;;
esac

echo "==> 构建 DroidBridge（$CONFIGURATION）"
xcodebuild \
  -project DroidBridge.xcodeproj \
  -scheme DroidBridge \
  -configuration "$CONFIGURATION" \
  -derivedDataPath build \
  -destination "platform=macOS,arch=arm64" \
  -quiet \
  build

APP="build/Build/Products/$CONFIGURATION/DroidBridge.app"
if [[ ! -d "$APP" ]]; then
  echo "构建产物不存在: $APP" >&2
  exit 1
fi

mkdir -p dist
rm -rf "dist/DroidBridge.app"
ditto "$APP" "dist/DroidBridge.app"

codesign --verify --deep --strict "dist/DroidBridge.app"

echo "==> 完成: $PWD/dist/DroidBridge.app"
echo "    运行: open \"$PWD/dist/DroidBridge.app\""
