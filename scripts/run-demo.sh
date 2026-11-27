#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")/.."

./scripts/build.sh Debug

APP="$PWD/dist/DroidBridge.app"
echo "==> 启动演示模式（仅 Debug 构建包含演示数据）"
echo "    按 Control-C 退出"
exec env DROIDBRIDGE_DEMO=1 "$APP/Contents/MacOS/DroidBridge"
