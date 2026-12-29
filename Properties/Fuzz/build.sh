#!/bin/bash
# Build the control and the editing target: build.sh [package-root] [output].
# Xcode's toolchain has no libFuzzer, so supply a swift.org compiler and an SDK it can read.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
root=$(cd "${1:-$here/..}" && pwd)
out=${2:-$here/.build/fuzz}
swiftc=${SWIFTC:-"$HOME/Library/Developer/Toolchains/swift-6.2.3-RELEASE.xctoolchain/usr/bin/swiftc"}
sdk=${SDKROOT:-/Applications/Xcode-26.3.0.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk}
flags=(-sdk "$sdk" -target "$(uname -m)-apple-macosx13.0" -swift-version 6 -package-name textbuffer -parse-as-library -j 4)
mkdir -p "$out"
module() {
    local name=$1
    shift
    "$swiftc" "${flags[@]}" -O -wmo -enable-testing -I "$out" -module-name "$name" \
        -emit-module -emit-module-path "$out/$name.swiftmodule" -c -o "$out/$name.o" "$@"
}
"$swiftc" "${flags[@]}" -sanitize=fuzzer "$here/Fuzz/Control.swift" -o "$out/control"
module TextRope -sanitize=fuzzer $(find "$root/Sources/TextRope" -name '*.swift')
module TextBuffer -sanitize=fuzzer $(find "$root/Sources/TextBuffer" -name '*.swift')
module EditingRules "$here"/Sources/EditingRules/*.swift
"$swiftc" "${flags[@]}" -sanitize=fuzzer -I "$out" "$here/Fuzz/Editing.swift" "$out"/{TextRope,TextBuffer,EditingRules}.o -o "$out/editing"
