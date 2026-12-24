#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product FrameNote
bin="$(swift build -c release --show-bin-path)"
app="dist/FrameNote.app"
icons=".build/FrameNote.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
swiftc -parse-as-library Scripts/Icon.swift Sources/FrameNote/Landscape.swift -o .build/generate-icon
.build/generate-icon "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/FrameNote.icns"
cp Resources/Info.plist "$app/Contents/Info.plist"
if [[ -d Resources/Art ]]; then
    ditto Resources/Art "$app/Contents/Resources/Art"
fi
# 替换可执行文件时保留旧进程已映射的内容。
cp "$bin/FrameNote" "$app/Contents/MacOS/FrameNote.new"
mv -f "$app/Contents/MacOS/FrameNote.new" "$app/Contents/MacOS/FrameNote"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf '应用已生成 %s/%s\n' "$PWD" "$app"
