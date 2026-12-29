#!/bin/sh
# Usage: check.sh [package-root]
# Builds the package's debug modules, then type-checks the external client against them.
# Exit status: 0 compatible, 1 client rejected, 2 inconclusive.
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "${1:-$here/../..}" && pwd) || exit 2

swift build --package-path "$root" -j 4 >&2 || { echo "INCONCLUSIVE: build failed in $root"; exit 2; }
bin=$(swift build --package-path "$root" --show-bin-path) || exit 2

typecheck() {
    swiftc -swift-version 6 -typecheck -I "$bin" -I "$bin/Modules" "$@"
}

if ! printf 'import AppKit\nimport TextBuffer\nfinal class Control: NSTextViewBuffer {}\n' | typecheck -; then
    echo "INCONCLUSIVE: a plain subclass does not compile against $bin"
    exit 2
fi
if typecheck "$here/ExternalWordRangeSubclass.swift"; then
    echo "COMPATIBLE: $root"
else
    echo "INCOMPATIBLE: $root"
    exit 1
fi
