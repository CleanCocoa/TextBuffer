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
