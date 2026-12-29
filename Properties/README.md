# Editing properties

Run `swift test --package-path Properties -j 4` from the repository root.
This separate package keeps the root package and its clients dependency-free.
[PropertyBased](https://github.com/x-sheep/swift-property-based/tree/2.1.0)
generates and shrinks arrays in Swift Testing and reports a seed per failure.
We chose it over SwiftQC's state machine because a plain array can also drive
the coverage target. No custom shrinker is needed.

## Check the shrinker

Run `swift test --package-path Properties -j 4 --filter insertionCaret -Xswiftc -DPLANT_CARET`.
Expect failure with `caret 3, expected 4` and input `[3]` after shrinking 18 edits
to one. The test starts empty and appends 👍🏽. The flag perturbs the observed
caret only in the test. Omit the flag for the passing control.

## Check DEF-021

In a disposable copy, replace `base.contentForUndo(in:` with `base.content(in:`
in `Sources/TextBuffer/Buffer/TransferableUndoable.swift` (the change undone
by d52d940). Run `swift test --package-path Properties -j 4 --filter partialClusterReplay`.
Expect `scalar undo 0 6..<8` with an extra [55356, 56810]. Run on unmodified
sources for the passing control. The original property was `scalarSplices`,
seed `F669dVWg+KTb7fdl0YOW/der1Z5ODfsPWaoXmafsZyo=`, input
`[28,232,138,28,10,92,141,200,205,138,226,44]` reduced to `[16]` in 19 iterations.
The initial UTF-16 for this check is
`[101,769,55356,57225,13,10,55356,56809,55356,56810,55357,56425,8205,55357,56507]`.
Byte 16 replaces the first regional indicator with é. Undo must restore only
the two removed code units.
