#!/bin/zsh
set -euo pipefail

PROJECT_DIR="${0:A:h:h}"
cd "$PROJECT_DIR"
BUILD_DIR="$PROJECT_DIR/build"
APP_DIR="$BUILD_DIR/Lumen.app"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources" "$BUILD_DIR/module-cache"

cargo build --manifest-path engine/Cargo.toml --release --offline --locked
xcrun swiftc -swift-version 5 -O \
    -module-cache-path "$BUILD_DIR/module-cache" \
    -target "$(uname -m)-apple-macosx26.0" \
    -import-objc-header native/Engine.h \
    native/Models.swift native/FolderBrowser.swift native/MessageContent.swift native/LogTable.swift native/Inspector.swift native/Views.swift native/Main.swift \
    engine/target/release/liblumen_engine.a \
    -framework SwiftUI -framework AppKit -framework UniformTypeIdentifiers \
    -o "$APP_DIR/Contents/MacOS/Lumen"

cp resources/Info.plist "$APP_DIR/Contents/Info.plist"
cp examples/sample.log "$APP_DIR/Contents/Resources/sample.log"
if [[ -f resources/Lumen.icns ]]; then
    cp resources/Lumen.icns "$APP_DIR/Contents/Resources/Lumen.icns"
fi
codesign --force --sign - "$APP_DIR"
touch "$APP_DIR"
print "Built $APP_DIR"
