# 015 Whole-character editor commands

Accepted 2026-12-29. A headless editor lacks AppKit's command handling.
Provide opt-in commands on memory buffers and their undo owners. Compute
Swift Character ranges in UTF-16 coordinates and use the same primitive
mutations as programmatic clients. Reject partial selections unless a caller
explicitly expands a scalar-aligned range. Keep exact inverse payloads even
when an edit joins adjacent characters. Resolve the visible caret toward
the command direction after the edit. AppKit retains native composition
and movement. Raw TextRope retains its nonthrowing contract.

## Character positions

Accepted 2026-12-29. Character queries, `replaceCharacter` and `CharacterCommand.replaceCharacter` take a `UTF16Offset`. A bare integer does not say whether it counts code units or Characters, so there is no `Int` overload or literal conformance. Results and selections remain `NSRange`, and primitive edits keep their `NSRange` parameters.

The type names a unit only. The receiving buffer checks bounds and Character boundaries against its current text. An offset kept across an edit can address different text, so callers recompute it. Conversion from a `String.Index` requires an index of that exact, unmodified source, and matching UTF-16 contents in the buffer. For a Substring the offset is relative to the slice.

An index from a flattened document cannot identify a rope leaf. Conversion gives callers a document offset. Native rope cursors remain outside this API. Lookup measures a Character by the distance between its indices and omits redundant boundary probes for selections. The spike at 3695976 (`docs/spikes/typed-offsets/README.md`) holds the measurements. The type alone showed mixed small differences, and the gains came from the lookup changes.
