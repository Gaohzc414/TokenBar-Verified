#!/bin/bash
set -eu
umask 022
cd "$(dirname "$0")"
ZSTD_ROOT="$PWD/Vendor/zstd"
test -f "$ZSTD_ROOT/lib/zstd.h"
target="${1:-$PWD/build-$(uuidgen)}"
mkdir "$target"
out="$(cd "$target" && pwd)"
mkdir "$out/intermediate" "$out/tmp" "$out/modules"
export TMPDIR="$out/tmp"
obj="$out/intermediate"
mod="$out/modules"
# Documents 可自动赋予 .app FinderInfo。先在独立的空目录生成签名。
stage="$(mktemp -d /private/tmp/TokenBarVerified.XXXXXXXX)"
app="$stage/TokenBar Verified.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp -n Resources/Info.plist "$app/Contents/Info.plist"
cp -n "$ZSTD_ROOT/LICENSE" "$app/Contents/Resources/zstd-LICENSE.txt"
mkdir "$obj/zstd"
for source in "$ZSTD_ROOT"/lib/{common,decompress}/*.c; do
    clang -O2 -target arm64-apple-macosx14.0 -I"$ZSTD_ROOT/lib" -c "$source" -o "$obj/zstd/$(basename "$source").o"
done
base=(-swift-version 6 -O -whole-module-optimization -parse-as-library -target arm64-apple-macosx14.0 -module-cache-path "${TB_MODULE_CACHE:-$mod}" -I "$obj" -I "$PWD/Bridge" -Xcc "-I$ZSTD_ROOT/lib" -save-temps)
swiftc "${base[@]}" -module-name TokenBarCore -emit-module-path "$obj/TokenBarCore.swiftmodule" -emit-object Sources/TokenBarCore/*.swift Sources/TokenBarCore/*/*.swift -o "$obj/Core.o"
swiftc "${base[@]}" -module-name TokenBar -emit-object Sources/TokenBar/*.swift Sources/TokenBar/Views/*.swift -o "$obj/App.o"
swiftc -target arm64-apple-macosx14.0 -save-temps "$obj/App.o" "$obj/Core.o" "$obj"/zstd/*.o -lsqlite3 -Xlinker -no_adhoc_codesign -o "$obj/UnsignedTokenBar"
# Only new artifacts in a freshly created build directory are signed.
cp -n "$obj/UnsignedTokenBar" "$app/Contents/MacOS/TokenBar"
codesign --sign - "$app"
codesign --verify --strict "$app"
if test -f Tests/Regression.swift; then
    swiftc "${base[@]}" -module-name Tests -emit-object Tests/Regression.swift -o "$obj/Test.o"
    swiftc -target arm64-apple-macosx14.0 -save-temps "$obj/Test.o" "$obj/Core.o" "$obj"/zstd/*.o -lsqlite3 -o "$out/Regression"
    "$out/Regression" "$out"
fi
cp -RnX "$app" "$out/TokenBar Verified.app"
printf '%s\n' "$out/TokenBar Verified.app" "$app"
