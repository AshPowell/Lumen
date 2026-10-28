#!/bin/zsh
set -euo pipefail

PROJECT_DIR="${0:A:h:h}"
cd "$PROJECT_DIR"
BUILD_DIR="$PROJECT_DIR/build"
APP_DIR="$BUILD_DIR/Lumen.app"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/lumen-build.XXXXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources" "$WORK_DIR/module-cache"

# Keep machine-specific compiler metadata out of the project and personal paths
# out of the executable, including paths embedded by Rust dependencies.
if [[ -n "${CARGO_ENCODED_RUSTFLAGS:-}" ]]; then
    RUST_BUILD_FLAGS=("${(@ps:\x1f:)CARGO_ENCODED_RUSTFLAGS}")
else
    RUST_BUILD_FLAGS=(${=RUSTFLAGS:-})
fi
RUST_BUILD_FLAGS+=(
    "--remap-path-prefix=$HOME=/build/home"
    "--remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=/build/cargo"
    "--remap-path-prefix=$PROJECT_DIR=/build/lumen"
    "--remap-path-prefix=$WORK_DIR=/build/cache"
)
CARGO_ENCODED_RUSTFLAGS="${(pj:\x1f:)RUST_BUILD_FLAGS}" \
    cargo build --manifest-path engine/Cargo.toml --release --offline --locked --target-dir "$WORK_DIR/rust"
xcrun swiftc -swift-version 5 -O \
    -module-cache-path "$WORK_DIR/module-cache" \
    -file-prefix-map "$HOME=/build/home" \
    -file-prefix-map "$PROJECT_DIR=/build/lumen" \
    -file-prefix-map "$WORK_DIR=/build/cache" \
    -file-compilation-dir /build/lumen \
    -target "$(uname -m)-apple-macosx26.0" \
    -import-objc-header native/Engine.h \
    native/Models.swift native/FolderBrowser.swift native/MessageContent.swift native/SourceLocation.swift native/Minimap.swift native/LogTable.swift native/Inspector.swift native/Views.swift native/Main.swift \
    "$WORK_DIR/rust/release/liblumen_engine.a" \
    -framework SwiftUI -framework AppKit -framework UniformTypeIdentifiers \
    -o "$APP_DIR/Contents/MacOS/Lumen"

cp resources/Info.plist "$APP_DIR/Contents/Info.plist"
cp examples/sample.log "$APP_DIR/Contents/Resources/sample.log"
if [[ -f resources/Lumen.icns ]]; then
    cp resources/Lumen.icns "$APP_DIR/Contents/Resources/Lumen.icns"
fi
if LC_ALL=C grep -aFq -e "$HOME/" -e "$PROJECT_DIR/" "$APP_DIR/Contents/MacOS/Lumen"; then
    print -u2 "Build failed: executable contains a personal or source-directory path."
    exit 1
fi
codesign --force --sign - "$APP_DIR"
touch "$APP_DIR"
print "Built build/Lumen.app"
