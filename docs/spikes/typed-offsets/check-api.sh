#!/bin/sh
# Run from the package root after a release build.
set -eu
bin=$(swift build -c release --show-bin-path)
check() {
    printf 'import TextBuffer\nfunc call(_ b: RopeBuffer) throws { %s }\n' "$1" |
        swiftc -typecheck -I "$bin" -I "$bin/Modules" -
}
check 'try b.replaceCharacter(at: .utf16(4), with: "x")'
for expression in \
    'try b.replaceCharacter(at: 4, with: "x")' \
    'let n = 4; _ = try b.characterRange(at: n)' \
    'try b.perform(.replaceCharacter(at: 4, with: "x"))' \
    '_ = try b.characterRange(after: "a".startIndex)'
do
    if diagnostic=$(check "$expression" 2>&1); then
        echo "Unexpectedly accepted $expression" >&2
        exit 1
    fi
    echo "$diagnostic" | grep 'error:.*UTF16Offset' >/dev/null || {
        echo "$diagnostic" >&2
        exit 1
    }
    echo "Rejected $expression"
done
