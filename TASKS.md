# Implementation Tasks: TextBuffer — Rope

**Source:** [SPEC.md](SPEC.md) §7
**Date:** 2026-03-11

---

## Milestone 1: Operation Log — Complete (0.3.0)

Shipped in 0.3.0. Implemented `BufferOperation`, `UndoGroup`, `OperationLog` value types; `TransferableUndoable<Base>` with auto-grouping, `undoGrouping`, and `modifying(affectedRange:_:)`; `PuppetUndoManager` for AppKit integration; `snapshot()`/`represent(_:)` transfer API; `assertUndoEquivalence` test infrastructure; undo equivalence drift tests; transfer integration tests. See CHANGELOG.md.

---

## Milestone 2: Rope

### Phase 6: Rope Foundation

**TASK-010: TextRope target and package structure**
- Depends on:  —
- Size:        S
- Description: Add TextRope target (zero dependencies) and
               TextRopeTests to Package.swift. Add
               `@_exported import TextRope` in TextBuffer.
- Spec:        SPEC.md §3.1 (Package Structure)
- Files:       Package.swift
               Sources/TextRope/TextRope.swift (placeholder)
               Sources/TextBuffer/Exports.swift
               Tests/TextRopeTests/TextRopeTests.swift (placeholder)
- Acceptance:  `swift build` succeeds. `swift test` runs.

**TASK-011: Summary and Node types**
- Depends on:  TASK-010
- Size:        M
- Description: Implement `TextRope.Summary` (utf8, utf16, lines with
               add/subtract/of). Implement `TextRope.Node` as internal
               final class: summary, height, chunk (String), children
               (ContiguousArray<Node>), named constants, shallowCopy(),
               emptyLeaf(), ensureUniqueChild(at:).
               TextRope struct with `nonisolated(unsafe) var root: Node`,
               always-rooted (empty leaf).
- Spec:        SPEC.md §4.3 (Summary, Node, TextRope)
- ADR:         ADR-005, ADR-006, ADR-007
- Files:       Sources/TextRope/Summary.swift
               Sources/TextRope/Node.swift
               Sources/TextRope/TextRope.swift
               Tests/TextRopeTests/SummaryTests.swift
- Acceptance:  Summary arithmetic correct. Node creation works.
               shallowCopy produces independent node. emptyLeaf
               has zero summary.

**TASK-012: COW infrastructure**
- Depends on:  TASK-011
- Size:        M
- Description: Implement COW path-copying: `ensureUnique()` on TextRope,
               `ensureUniqueChild(at:)` on Node (extract → check →
               write back). Verify copy independence and shared subtree
               preservation.
- Spec:        SPEC.md §4.3 (TextRope — COW)
- ADR:         ADR-005
- Files:       Sources/TextRope/TextRope+COW.swift
               Tests/TextRopeTests/TextRopeCOWTests.swift
- Acceptance:  - Copy shares root (identity)
               - Mutating copy doesn't affect original
               - Path copying creates new nodes only along mutation path

**TASK-013: Leaf construction and content materialization**
- Depends on:  TASK-011
- Size:        M
- Description: Implement `TextRope.init(_ string:)` — split into
               chunks, build balanced tree. Enforce `\r\n` split
               invariant. Implement `content: String` (concatenate
               leaves), `utf16Count`, `utf8Count`, `isEmpty`.
- Spec:        SPEC.md §4.3 (TextRope)
- Files:       Sources/TextRope/TextRope+Construction.swift
               Sources/TextRope/TextRope+Content.swift
               Tests/TextRopeTests/TextRopeConstructionTests.swift
- Acceptance:  Round-trip: `TextRope(s).content == s` for empty,
               single char, multi-chunk, emoji, `\r\n` sequences.
               `utf16Count` matches `s.utf16.count`. `\r\n` never
               split across chunks.

### Phase 7: Rope Core Operations

**TASK-014: UTF-16 offset navigation**
- Depends on:  TASK-013
- Size:        L
- Description: Implement O(log n) findLeaf(utf16Offset:) and
               `content(in utf16Range: NSRange)`. Within leaf: translate
               UTF-16 offset to String.Index via utf16 view walk.
- Spec:        SPEC.md §4.3 (TextRope — UTF-16 navigation)
- ADR:         ADR-004
- Files:       Sources/TextRope/TextRope+Navigation.swift
               Tests/TextRopeTests/TextRopeNavigationTests.swift
- Acceptance:  content(in:) correct for single-leaf, multi-leaf,
               boundary, multi-byte/emoji/surrogate-pair, empty range,
               full range.

**TASK-015: Insert operation**
- Depends on:  TASK-012, TASK-014
- Size:        L
- Description: Implement `mutating insert(_:at:)`:
               ensureUnique → navigate → COW path → insert in leaf →
               split if oversized (respecting `\r\n`) → propagate
               splits → update summaries bottom-up.
- Spec:        SPEC.md §4.3 (TextRope — core operations)
- Files:       Sources/TextRope/TextRope+Insert.swift
               Sources/TextRope/Node+Split.swift
               Tests/TextRopeTests/TextRopeInsertTests.swift
- Acceptance:  Insert at start/middle/end. Leaf split. Cascading
               splits. Multi-byte boundaries. Summaries correct.
               COW: insert on shared rope doesn't affect copies.

**TASK-016: Delete operation**
- Depends on:  TASK-012, TASK-014
- Size:        L
- Description: Implement `mutating delete(in:)`:
               ensureUnique → navigate start/end → COW path → remove
               content → merge undersized leaves → propagate merges →
               update summaries.
- Spec:        SPEC.md §4.3 (TextRope — core operations)
- Files:       Sources/TextRope/TextRope+Delete.swift
               Sources/TextRope/Node+Merge.swift
               Tests/TextRopeTests/TextRopeDeleteTests.swift
- Acceptance:  Delete within leaf, spanning leaves. Leaf merge.
               Cascading merges. Delete all → empty leaf root.
               Summaries correct.

**TASK-017: Replace operation**
- Depends on:  TASK-015, TASK-016
- Size:        M
- Description: Implement `mutating replace(range:with:)`.
               Start with delete + insert composition. Optimize later
               if benchmarks warrant.
- Spec:        SPEC.md §4.3 (TextRope — core operations)
- Files:       Sources/TextRope/TextRope+Replace.swift
               Tests/TextRopeTests/TextRopeReplaceTests.swift
- Acceptance:  Replace within leaf, spanning leaves. Shorter/longer
               replacement. Empty string = delete. Empty range = insert.
               Summaries correct.

### Phase 8: Rope Verification

**TASK-018: Rope comprehensive test suite**
- Depends on:  TASK-013 through TASK-017
- Size:        L
- Description: Comprehensive tests: construction (various sizes),
               content round-trip (ASCII, multi-byte, emoji, CJK),
               insert/delete/replace edge cases, COW independence,
               summary correctness, `\r\n` invariant, surrogate pairs,
               rebalancing, stress test (10K random operations vs
               equivalent String operations).
- Files:       Tests/TextRopeTests/TextRopeStressTests.swift
- Acceptance:  All tests pass. Stress test produces no mismatches.

### Phase 9: Buffer Integration

**TASK-019: RopeBuffer — Buffer conformance wrapper**
- Depends on:  TASK-017
- Size:        M
- Description: Implement `RopeBuffer` in TextBuffer target per
               SPEC.md §4.3. Wraps TextRope + selectedRange. Conforms
               to Buffer. Selection adjustment logic identical to
               MutableStringBuffer. TextAnalysisCapable via content
               extraction.
- Spec:        SPEC.md §4.3 (RopeBuffer)
- Files:       Sources/TextBuffer/Buffer/RopeBuffer.swift
               Tests/TextBufferTests/RopeBufferTests.swift
- Acceptance:  Compiles. Basic operations work. Selection adjustment
               matches MutableStringBuffer.

**TASK-020: RopeBuffer drift tests**
- Depends on:  TASK-019
- Size:        M
- Description: Port `BufferBehaviorDriftTests` to run RopeBuffer
               against MutableStringBuffer. Same scenarios: insert
               before/at/after cursor, selection interactions,
               sequential operations, mixed insert/delete.
- Files:       Tests/TextBufferTests/RopeBufferDriftTests.swift
- Acceptance:  All drift tests pass. RopeBuffer ≡ MutableStringBuffer.

---

## Convergence

**TASK-021: TransferableUndoable\<RopeBuffer\> integration**
- Depends on:  TASK-018, TASK-020
- Size:        M
- Description: Verify `TransferableUndoable<RopeBuffer>`:
               - Undo/redo on rope-backed buffer
               - snapshot() from RopeBuffer to MutableStringBuffer
               - represent() from MutableStringBuffer into RopeBuffer
               - Undo equivalence across buffer types
               Proves both milestones compose correctly.
- Spec:        SPEC.md §4.2, §4.3
- Files:       Tests/TextBufferTests/RopeTransferIntegrationTests.swift
- Acceptance:  All tests pass. Three buffer types interchangeable
               via snapshot/represent.

---

## Dependency Graph

```
Milestone 2 (Rope):

TASK-010 ──► TASK-011 ──┬──► TASK-012 ──┐
                        └──► TASK-013 ──┼──► TASK-014 ──┬──► TASK-015
                                        │               └──► TASK-016
                                        │                      │
                                        │               TASK-015 + 016
                                        │                   ──► TASK-017
                                        │                         │
                                        └──► TASK-018 ◄──────────┘
                                                │
                                        TASK-017 ──► TASK-019 ──► TASK-020

Convergence:

TASK-018 + TASK-020 ──► TASK-021

Critical path: 010 → 011 → 013 → 014 → 015 → 017 → 018 → 019 → 020 → 021
```

## Risk-Ordered Priorities

| Risk | Severity | Mitigating Task |
|---|---|---|
| COW path-copying bugs in rope | High | TASK-012, TASK-018 (stress tests) |
| UTF-16 ↔ UTF-8 offset translation | Medium | TASK-014 (surrogate pair edge cases) |
| Rope rebalancing correctness | High | TASK-015, 016, 018 |

## Whole-character editing · 2026-12-29

- [x] Implement ADR-015 on in-memory buffers and undo owners. Cover UTF-16 rejection, transfer, exact selection replay and rope invariants (DEF-025 through DEF-028).
- [x] Add release benchmarks and seeded reference-model checks. See the December editor journal.
- [ ] Keep live input-method commit and cancellation in the existing T2 IME end-to-end work. Native commands remain with AppKit.

## Accepted 2026-12-29

Restore the 0.12.0 subclass surface before release. Adopt explicit `UTF16Offset` and the spike's lookup optimizations for unpublished character commands. Keep primitive NSRange APIs unchanged. See ADR-015. Track delivery below.

## Follow-ups for the next lead

- [x] Restore the `NSTextViewBuffer` subclass surface and keep the in-place word search (DEF-029). `sh Tests/CompileFixtures/check.sh` rejected the external client before the fix and accepts both 0.12.0 and the corrected API.
- [x] **Before release**, full tests in debug and release and the journal's release benchmark on 94793b5. Word lookup in a 50 MB text view takes 8.8 µs (7.9 at d62bd11, ten rounds each, order A B B A).
- [x] **Character offsets**, port the API and lookup changes from 86b6480, f5ece2a and 5675093 with the benchmark from dbddfad in migrated form. ADR-015, SPEC, OpenSpec, README and changelog describe the adopted API. `CharacterEditingTests` checks generated String and Substring indices.
- [x] **Character offsets, before release**, port reviewed, full tests, compile probes and paired benchmarks done on 94793b5. Against bare integers, 28 samples per case and order A B B A: lookup takes 10 to 19% less time, replacement 16 to 27% less. The original measurements remain on the spike branch and in `~/Coding/_proof-of-concepts/archive/2026-12-29-textbuffer-typed-offsets/`.
- **Evidence.** Release medians over 42 samples per case at 10 KB, 1 MB and 50 MB. Rope lookup took 8.5–15.3% less time. Rope replacement varied from 0.6% faster to 0.6% slower. Mutable replacement took 15.6–18.2% less time. At 50 MB rope replacement went from 26.05 to 26.22 µs. The type alone had mixed results. Keep the lookup changes. Source indices require the same unmodified source and matching UTF-16 contents. Substring positions are relative to the slice. No stale-index protection or native rope cursor was established.
- [ ] **Primitive performance.** The spike measured character commands. The separate [journal](docs/journal/2026-12-28-editor-performance-and-resilience.textbundle/text.markdown) records slower primitive rope typing after scalar and flag checks. Investigate sharing one descent for endpoint and indicator inspection. Retain the safety checks and compare against the journal controls.

## Property tests and fuzzing · evening lead, 2026-12-29

Start from main in a fresh lease. Use ADR-015, DEF-019 through DEF-028 and the existing fixtures as the contract. Begin with `swift test -j 4 --filter 'CharacterEditingTests|EditorResilienceTests|testRegionalIndicator'`. Extend the seeded reference model before coverage-guided fuzzing. Existing command seeds 29, 20261229 and 0xDEADBEEF cover 900 steps. Seed 20261229 also covers 120 scalar edits on 4,096 flags. These counts are starting points.

### Settled properties

1. **Coordinates and atomic rejection.** Generate arbitrary UTF-16 ranges, including zero-length, negative, overflowing, NSNotFound and split-surrogate endpoints. Check bounds before arithmetic. Built-in throwing mutations and wrappers reject invalid endpoints with BufferAccessFailure before callbacks or changes to exact text, selection or history. Include a setup with redo available. Keep raw TextRope precondition violations out of this oracle.
2. **Two editing contracts.** Model primitive replacement by splicing UTF-16 units at scalar boundaries, even inside a Character. For command ranges, enumerate a whole Swift String independently. Every interior unit maps to its containing Character. Before uses the preceding unit, after uses the current one. Missing neighbors yield nil. Expansion is idempotent and contains the original nonempty selection. Empty scalar-aligned carets stay empty. Partial-character edits fail until explicitly expanded. Public composed reads are a separate Foundation contract.
3. **Selections and history.** Movement collapses a selection toward the requested edge. A backward delete joining CR and LF places the caret at 0, forward delete at 2 in the resulting CRLF. Movement, edge no-ops and identical character replacements preserve redo. Compare UTF-16 elements, since Swift equality accepts canonical equivalence. Exercise edit → move → undo → move → redo, nested groups, thrown groups, transfer and full rewind. Require exact before/after command selections. Primitive Foundation undo has separate selection settings. A group that throws retains completed edits.
4. **Rope and snapshots.** Call `verifyTreeInvariants` after every valid raw edit. Compare contents and counts with the independent model and assert old copies remain unchanged. Vary tree depth and edit near seams. Include lone indicators before long flag pastes, oversized clusters, combining marks, emoji modifiers, ZWJ and CRLF.
5. **AppKit.** A vetoed staged edit must leave history usable. Unrecordable committed divergence must invalidate stale history. Replay must not recursively record itself. Keep main-actor bridge tests separate from the pure fuzz loop. Live IME remains a separate T2 check.

### Unproven targets and stopping criteria

- Probe Prepend scalars next to regional indicators across subtrees, ZWJ joins after deleting a separator, caret changes after regrouping, nested delegate edits and veto → composition → cancellation. These are hypotheses. No additional Unicode failure is confirmed.
- Check source conversion against `index.utf16Offset(in: source)` for valid String and Substring indices. Run `sh docs/spikes/typed-offsets/check-api.sh` after a release build for invalid client spellings. Never manufacture foreign String indices.
- Preserve each failure's seed, initial UTF-16, operation stream, revision and minimized replay. Shrink the text and operations while preserving the failure class. Add a red regression and DEFECTS entry before a fix. Report steps, distinct failures, fixes and coverage. Verify the fuzzer actually executes instrumented edits with a known failing control. Bound artifacts, stop workers with their parent and use the shared conductor lock for heavy runs.

### Property testing progress

- [x] Isolate the generator in [Properties](Properties/README.md). Against 7b7e7bd a planted caret error shrank from 18 edits to one in 17 iterations. The fixed seed reproduced the same error. Normal control passed.
- [x] The editor and raw-rope rules drive libFuzzer natively on macOS ([how to run](Properties/README.md#fuzz-with-coverage)). The control finds a planted crash with growing coverage. Reverting DEF-021, DEF-036 and DEF-039 is found within 80 seconds each. The driver also exposed DEF-038 through its low speed.
- [x] Generated scalar splices with per-edit undo, redo and full rewind across five history owners. Restoring DEF-021's old payload capture on 7b7e7bd in a disposable copy failed and shrank to one edit ([replay](Properties/README.md#check-def-021)).
- [x] Generated rejection with redo, nested and thrown groups, transfer, exact command selections and every interior unit on two bare stores and five history owners. The caret after flag regrouping survived 128 separator deletions per configuration, both directions across runs of one to eight indicators on each side.
- [x] Main-actor staging. Two nested edits reproduced DEF-030, now fixed. 32 veto → composition → cancellation sequences passed with undo and redo (four marked strings, eight starting lengths, with and without a final notification). This uses delegate forwarding and marked text in memory. Live IME remains T2.
- [x] Generated seam cases found DEF-031 through DEF-035. After repair, all 11 literal and byte replays passed. The height 1–3 sweeps completed 144 Prepend + indicator edits, 108 Prepend + separator edits, 180 lone-indicator paste/run edits, 108 ZWJ separator edits, 108 ZWJ context edits and 180 oversized-cluster edits. Also 200 random byte streams. See `ContextualSeamTests` and `Properties/Tests/EditingTests/Rope.swift`.
- [x] Reviews of the changes since d62bd11 found DEF-039 through DEF-041 and gaps in the rules. The AppKit bridge now compares the view with a copy of its text ([ADR-016](docs/adr/adr-016--bridge-compares-text.md)). `textViewHistory` generates nested, refused, composed and undone edits on a real view, 60,000 scripts passed.
- [ ] **Damaged text in undo buffers.** Low. In a text view holding a lone leading surrogate, insert the matching trailing one through `TransferableUndoable` and undo. The replay throws and `OperationLog.undo` traps, because the range now splits a pair. Already so at d62bd11. Rope buffers cannot hold lone surrogates. A check of the joined result in `validateEdit` would refuse the edit.
- [ ] **Several ranges in one undo step.** The AppKit bridge discards the history for Replace All and multiple insertion points. With its copy of the text it could record the smallest replacement that covers all ranges (`difference()`), at the cost of keeping that much text.
- [ ] **U+FFFD in place of a lone surrogate.** Low. In a `MutableStringBuffer` with the units 61 D83D 62, `replaceCharacter(at: .utf16(1), with: "\u{FFFD}")` changes nothing, because `String.utf16` shows both alike. Comparing as `NSString` in `CharacterEditing.replacement` fixed it in a trial. Assert the stored units, not `content`.
- [ ] **Exact reads for undo payloads.** `contentForUndo(in:)` first makes the expanded read and then copies the whole document for `MutableStringBuffer` when a cluster was expanded. In a debug build that took 47 ms per command at 9.6 M units. Read `storage.substring(with:)` and `rope.content(in:)` directly for the two known buffers and keep the fallback for custom storage.
- **First long run, 2026-12-29.** On 5ef2430, 21 minutes with six rules at once: 2.6 million inputs, no failure in `rope` (45,620), `seams` (133,365), `scalars` (418,768), `groups` (745,131) and `rejection` (1,276,913). `commands` found DEF-043 after 1,292.
- **Rope typing against d62bd11**, same runs. In 1 MB and 50 MB, insertions take 2 to 35% less time in the middle and at the end and 17 to 19% more at the start (2.7 µs in 50 MB). At 10 KB they take 9 to 14% more.
- **Second long run, 2026-12-29.** On 7ac8e1a, 25 minutes from the first corpus with another seed: 2.3 million inputs over all six rules, no failure. Coverage stayed level in all rules (`rope` gained one counter), so more time on the same rules promises little. New kinds of edits or text would.
