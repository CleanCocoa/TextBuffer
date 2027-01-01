# Defect Tracker

Defects filed against 0.9.1 (`5cf2638`; found at 0.9.0 by the 2026-07-29 four-agent review of the M2 gap-closure fold `0.8.2..0.9.0`). **Resolved in 0.10.0** (2026-08-04) except the two explicitly deferred halves — DEF-011's read fast path and DEF-012's O(log n) queries — both since resolved on the 0.11.0 train (see below); nothing remains deferred. Line references in the defect bodies describe the 0.9.1 code they were filed against.

DEF-015 and DEF-016 were filed against the not-yet-pushed 0.10.0 (`438c041`) by the 2026-08-04 post-release review; both repros verified against that tag; both **resolved in 0.10.1** (2026-08-04). Their line references describe 0.10.0 code. DEF-017, discovered during the DEF-016 fix, was **fixed on the 0.11.0 train** (2026-08-04, change `fix-delete-merge-starvation`); DEF-011's read fast path followed on the same train (2026-08-04, change `perf-read-fast-path`), and DEF-012's O(log n) queries closed last on the same train (2026-08-04, change `rope-log-queries`). DEF-018 (equality-contract hybrid) was filed 2026-08-06 against 0.11.0 and **fixed on the same day** (change `fix-equality-contract`); nothing is open.

Status values: `open`, `in-progress`, `fixed`, `wontfix`.

## Triage (2026-07-31)

| Defect | Disposition |
|---|---|
| DEF-001, DEF-007, DEF-014 | Specced: `fix-rope-split-point` (35 tasks). Exception: DEF-014's round-trip-chaining bullet is unassigned. |
| DEF-002, DEF-009 | Specced: `fix-composed-sequence-reads` (23 tasks) |
| DEF-003, DEF-005, DEF-008 | Specced: `fix-rope-cow-and-equality-coverage` (25 tasks) |
| DEF-010, DEF-011 (quadratic insert) | Specced: `perf-rope-equality-and-bulk-insert` (17 tasks) |
| DEF-013, DEF-012 (docs half) | Specced: `docs-rope-disclosure` (22 tasks) |
| DEF-004 | Decided 2026-08-01: enforce the trap. Tasks join `fix-composed-sequence-reads` (owns the navigation spec delta). |
| DEF-006 | Decided 2026-08-01: (a) NSRange → ADR-013, `foundation-free-textrope` change to be authored, lands last; (b) replace spec amended to observable behavior, rides that change; (c) `Node+Merge.swift` extracted in `fix-rope-split-point`, disclosed; Purpose-TBD headers fold into `docs-rope-disclosure`. |
| DEF-011 (read fast path) | ~~Deferred — benchmark-driven; interacts with `fix-composed-sequence-reads`~~ Resolved 2026-08-04 by `perf-read-fast-path` |
| DEF-012 (O(log n) queries) | ~~Deferred — M3 Rope Queries~~ Resolved 2026-08-04 by `rope-log-queries` |

Implementation order constraint: `fix-rope-cow-and-equality-coverage` before `perf-rope-equality-and-bulk-insert` (both touch the Equatable requirement and `TextRopeEqualityTests.swift`; the perf change's spec delta rebases on the former's archive).

## Decisions (2026-08-01 grilling)

Recorded here for traceability; architectural detail in ADR-012 (grapheme-first chunk bounds) and ADR-013 (Foundation-free TextRope).

- **Release**: one combined **0.10.0** (no interim 0.9.2). Order: fix-rope-split-point → fix-composed-sequence-reads → fix-rope-cow-and-equality-coverage → perf-rope-equality-and-bulk-insert → docs-rope-disclosure → foundation-free-textrope → release. Push held until proposals reflect these decisions.
- **DEF-004**: trap enforced; preconditions precede the empty-range early returns in `content(in:)` and the composed-sequence APIs.
- **Chunk bounds**: grapheme-first per ADR-012; DEF-009's fallback graduates to a precondition; `NodeTests`' 1023 renamed as the reasoned minimal-shortfall case; no scalar-boundary escape.
- **CHANGELOG**: retro-disclosures amend the released `0.9.0` section in place (historical accuracy over append-only); `findLeaf` fixes stay undisclosed (internal, unreachable at 0.8.2).
- Minor calls: composed-read window cap fixed at 4096 UTF-16 units with silent full-document fallback; TSan remains a documented developer-local gate; DEF-008 uses a height-3 template; DEF-007 adds a dedicated 2,000-op per-operation-validated seed alongside the four sampled 10k seeds; balanced (not greedy) redistribution; `repairCRLFSeam` returns siblings; archived foundation tasks.md gets a disclosed correction note for the false Equatable tick; DEF-014's round-trip-chaining bullet joins `fix-rope-cow-and-equality-coverage`; equal-summary allocation-free equality deferred pending a TheArchive2 profile.

## Decisions (2026-08-06 grilling)

Equality contract, decided with a codex CLI consult and a four-juror Opus tribunal (app-developer, API-design, Unicode-pipeline, maintenance lenses; unanimous, high confidence):

- **`TextRope.==` is code-unit (UTF-8 byte) equality.** Rationale, strongest first: (1) equality must be a congruence for the offset-addressed API — canonical `==` admits pairs with different `utf16Count` that diverge under identical operations, poisoning echo suppression and convergence checks; (2) precedent — swift-collections gives `BigString.UTF16View` code-unit equality (tested: `"Café".utf16 != "Cafe\u{301}".utf16`) and `TextRope`'s public surface *is* the UTF-16 view; every surveyed editor rope (ropey, crop, xi, VS Code, CodeMirror) is code-unit or non-Equatable; (3) canonical `==` has no normalization-invariant summary field, so it deletes the O(1) early-out and forecloses streaming comparison (normalization is not chunk-local — swift-foundation documents this in `AttributedString`); (4) reversibility — widening to canonical later is cheap, narrowing away from it is not; (5) the transfer-convergence spec already demands byte-identical. Rejected: canonical equivalence (silent-late failure modes: dropped edits, blessed divergence), documented hybrid (unstatable contract, breaks buffer interchangeability at the app's 16 KB rope threshold).
- Tier 3 becomes a code-unit comparison (`utf8` lockstep); tiers 1–2 stay, the tier-2 soundness proof now genuinely valid. Streaming leaf-pair zipper remains the later perf slice (DEF-010 ledger), unblocked by this ruling.
- **One dialect package-wide**: op-log types get explicit code-unit `==`; drift assertions and `assertUndoEquivalence` harden to byte-exact content comparison.
- **New named surface**: `isCanonicallyEquivalent(to:)` (the render-equality question, deliberate at the call site) and `isTriviallyIdentical(to:)` (tier 1 exposed under the SE-0494 spelling; O(1) primitive for app-side dirty tracking). The spec's normalization requirement routes callers: render-equality → canonical predicate; ingress policy → Foundation normalization with the CJK-compatibility-ideograph caveat (NFC singleton-decomposes U+F900-range — blanket ingress normalization is a policy choice); range derivation → the existing composed-sequence/word/line expansion APIs.
- **Normalization policy stated as a spec requirement**: TextRope stores and compares bytes exactly and never normalizes on any operation; normalization is a caller-boundary policy. NFC/NFD and CCC-reorder pairs become named *unequal* scenarios.
- **Hashable: not added.** The spec records the constraint that any future conformance must hash exactly the bytes `==` compares (byte hashing is compositional over leaves; canonical hashing is not).
- App-side note (for the announcement, not this repo): no surveyed editor uses content equality for dirty tracking — version counters are the norm; `isTriviallyIdentical(to:)` gives TheArchive2 the O(1) primitive to move toward that.

## Critical

### DEF-001: `balancedSplitPoint` fallback ignores its legal window — `fixed`

Fixed 2026-08-03 (`16ce570`, `1e6a6aa`): grapheme-first bidirectional boundary search with balanced 1-3-way redistribution (`rebalancedChunks`), minimal-shortfall starved splits, whole-cluster oversized leaves per ADR-012; `repairCRLFSeam` returns siblings. The exact validator additionally caught and `1e6a6aa` fixed a fifth manifestation not in the original report: insert-overflow and construction splits starved in isolation without consulting adjacent leaves. All four original repros re-verified via `NodeSplitPointTests` (manifestations 1/2 now yield `[1365, 1365, 1366]`).

`Sources/TextRope/Node+Split.swift:72`. When `[low, high]` contains no `Character` boundary, the fallback walks backward from the midpoint unbounded, violating chunk-size invariants. One root cause, four manifestations:

1. **Insert CRLF seam repair → oversized leaf (deterministic, ASCII-only).** `repairCRLFSeam` (`TextRope+Insert.swift:78`) on a 4096-byte combination has a 1-byte window that is exactly the CR/LF interior; fallback yields `[2047, 2049]`.
   ```swift
   let base = String(repeating: "a", count: 2047) + "\r" + String(repeating: "b", count: 2047)
   var rope = TextRope(base)          // leaves [2048, 2047]
   rope.insert("\n", at: 2048)        // leaves [2047, 2049]  — 2049 > maxChunkUTF8
   ```
2. **Delete CRLF rejoin of two 2048-byte leaves → same `[2047, 2049]`, every time.** `TextRope+Delete.swift:131-141` → `combinedLeaf:156`.
   ```swift
   let a = String(repeating: "a", count: 2047) + "\r"
   let m = String(repeating: "m", count: 2048)
   let b = "\n" + String(repeating: "b", count: 2047)
   var rope = TextRope(a + m + b)
   rope.delete(in: NSRange(location: 2048, length: 2048))   // leaves [2047, 2049]
   ```
3. **Delete redistribution → undersized leaf that is a stable fixed point.** At `count = 2049` the window is 2 bytes wide; a 4-byte character straddling it yields `[1023, 1026]`, and re-running the merge reproduces the same split, so it never self-heals (persisted 300+ ops under fuzzing, seed 2 op 983).
   ```swift
   let part2 = String(repeating: "c", count: 1022) + "\u{1F600}" + String(repeating: "d", count: 1022)
   var rope = TextRope(String(repeating: "a", count: 2048) + String(repeating: "b", count: 2048) + part2)
   rope.delete(in: NSRange(location: 1000, length: 4095))   // leaves [1023, 1026]
   ```
4. **`leafSplitPoint` backward-only walk → sub-minimum chunk on multi-byte midpoint.** `Node+Split.swift:42` + `:75-89`; a single emoji straddling the midpoint of a 2048-byte leaf plus a 1-char ASCII insert yields a 1022-byte leaf. `Tests/TextRopeTests/NodeTests.swift:42-48` currently pins the buggy value (asserts 1023).

**Fix direction:** clamp the fallback into `[low, high]` with bidirectional search; when the window holds no boundary, split three ways or (for `count <= 2 * minChunkUTF8`) emit a single leaf. One site fixes all four manifestations. Update `NodeTests.swift:42-48` expectation.

### DEF-002: Regional-indicator pairing breaks in composed-sequence reads — `fixed`

Fixed 2026-08-03 (`03ebba7`, change `fix-composed-sequence-reads`): `windowStart` snaps back over the contiguous RI run (leaf-chunk walk, one descent, no added descents on non-RI reads), capped at 4,096 UTF-16 units with silent full-document fallback. Repro and 400-offset sweep pinned at rope and buffer-drift levels.

`Sources/TextRope/TextRope+ComposedSequences.swift:32-51` (`expandingWindow`), introduced by `9570025`. UAX #29 GB12/GB13 pairs regional indicators counting from text start; a ±128-unit window whose start lands on an odd RI boundary flips pairing parity, and the mispaired result sits strictly inside the window so the edge-touch retry never fires. **Content-visible divergence** from `MutableStringBuffer` — the only defect that returns wrong text:

```swift
let text = String(repeating: "\u{1F1E9}\u{1F1EA}", count: 40)   // 🇩🇪 × 40
MutableStringBuffer(text).unsafeCharacter(at: 130)  // "🇩🇪"
RopeBuffer(text).unsafeCharacter(at: 130)           // "🇪🇩"  — wrong
```

Affects any document > 129 UTF-16 units containing an RI run (136/400 offsets wrong at 100 flags); `SendableRopeBuffer` identical. Combining marks and ZWJ chains verified unaffected.

**Fix direction:** walk `windowStart` backward over the contiguous RI run (`U+1F1E6...U+1F1FF`) to a parity-correct anchor, capped with fallback to full materialization.

### DEF-003: Single-owner delete always path-copies — `fixed`

Fixed 2026-08-03 (`46ee53f`, change `fix-rope-cow-and-equality-coverage`): the descent captures `children[i].summary.utf16` instead of aliasing the node. Pinned by on-path identity tests `testDeleteOnSingleOwnerRopeMutatesInPlace` (strengthened), `testDeleteOnSingleOwnerMultiLevelRopeKeepsOnPathNodeIdentity`, and insert/replace twins.

`Sources/TextRope/TextRope+Delete.swift:56`: `let child = node.children[i]` holds a second strong reference still live when `ensureUniqueChild(at:)` runs, so `isKnownUniquelyReferenced` is always false and every delete path-copies even with one owner. Violates `openspec/specs/rope-delete/spec.md:63-65`. `testDeleteOnSingleOwnerRopeMutatesInPlace` (`TextRopeDeleteTests.swift:396-406`) passes because it checks the root and an off-path child only.

**Fix direction:** capture `node.children[i].summary.utf16` instead of the node; strengthen the test to assert identity of the on-path child.

## Medium

### DEF-004: Empty-range reads bypass out-of-bounds preconditions — `fixed`

Fixed 2026-08-03 (`03ebba7`, change `fix-composed-sequence-reads`): preconditions moved ahead of the empty-range early returns in `content(in:)` and both composed-sequence APIs; six process-exit tests pin past-end, negative, and `NSNotFound` locations. 0.10.0 behavior tightening.

`TextRope+Navigation.swift:30` and `TextRope+ComposedSequences.swift:9`: `length == 0` early-returns before the preconditions, so `content(in: NSRange(location: 500, length: 0))` (also negative / `NSNotFound` locations) silently returns `""` on a 5-char rope. Violates `openspec/specs/rope-utf16-navigation/spec.md:75-77`. Flagged in the 2026-07-28 audit; not fixed by the fold and copied into the new API. Contained at the buffer layer (RopeBuffer guards with `contains(range:)`).

### DEF-015: Empty-operand mutations bypass out-of-bounds preconditions — `fixed`

Fixed 2026-08-04 (`3f67a1c`, change `fix-empty-operand-oob-mutations`): the DEF-004 decision applied identically to the mutation side — preconditions moved ahead of the empty-operand early returns in `delete(in:)` and `insert(_:at:)`, so empty out-of-bounds operands trap; in-bounds empty operations remain no-ops (the early returns still precede `ensureUnique()`, so no path copy). The `NSRange` delete wrapper inherits the fix through forwarding, untouched. Five process-exit tests pin the traps (`Range<Int>` delete pair, empty-string insert pair, `NSRange` wrapper forward); no-op pins cover the in-bounds boundary offsets. 0.10.1 behavior tightening.

The delete/insert sibling of DEF-004, which fixed only the read APIs. Both mutation primitives early-return on an empty operand *before* their bounds preconditions:

- `TextRope+Delete.swift:6`: `if utf16Range.isEmpty { return }` precedes both preconditions, so `TextRope("hello").delete(in: 500..<500)` silently succeeds. Violates the canonical trap requirement (`openspec/specs/rope-delete/spec.md` "Out-of-bounds range traps": `upperBound > utf16Count` MUST trap — an empty range at 500 has `upperBound == 500`). Verified 2026-08-04.
- `TextRope+Insert.swift:4`: `if string.isEmpty { return }` precedes the offset precondition, so `TextRope("hello").insert("", at: 500)` silently succeeds. The insert spec states the offset "MUST be in the range `0...utf16Count`" but has no trap scenario; its empty-string no-op scenario uses an in-bounds offset only.

The `NSRange` wrapper (`Sources/TextBuffer/TextRope+NSRange.swift:28-33`) validates only `NSNotFound`/negative encodings and forwards `location ..< location + length`, its doc stating the primitive "owns the bounds checks against `utf16Count`" — so `delete(in: NSRange(location: 500, length: 0))` silently succeeds too. `replace(range:with:)` is unaffected (its own preconditions run before composing). Buffer layer contained as with DEF-004 (`contains(range:)` guards throw first).

### DEF-016: Insert and delete create leaf seams inside grapheme clusters — `fixed`

Fixed 2026-08-04 (`ceeeda6`, change `fix-grapheme-seam-repair`): the predicate generalized per the root-cause note — the CRLF machinery was the special case. `crlfSeam(between:)` became `graphemeSeam(between:)` (left subtree's last `Character` + right subtree's first `Character` concatenate to fewer than two `Character`s, Swift stdlib segmentation only per ADR-013), in producer/validator agreement with `leafSeamViolations`; `repairCRLFSeam` renamed `repairGraphemeSeam` unchanged in body; the seam checks run unconditionally at the insert post-splice site and the delete merge gate (`hasGraphemeSeam` or-term), plus both merge loops. Both repros re-verified by hand: insert now yields `[1537, 1536, 1025]`, delete `[2047, 2048]`, both seam-violation-free; regression suite `GraphemeSeamRepairTests` (11 cases incl. ZWJ/variation-selector boundary cases, RI-parity pins, CRLF non-regression). The stress-alphabet half of the coverage gap was deferred here (adding lone extenders exposed the distinct pre-existing DEF-017) and landed with the DEF-017 fix (2026-08-04, change `fix-delete-merge-starvation`): `stressCharset` now carries `\u{301}`/`\u{200D}`/`\u{FE0F}` and all five pinned seeds run green over the extended pool.

ADR-012 enforces `Character` boundaries at *split points*, but a seam-spanning cluster can also form by *adjacency change*, and seam repair handles only the CRLF case. Two verified repros (2026-08-04, both flagged by the test-side `leafSeamViolations` validator, suite otherwise green):

- **Insert** (`TextRope+Insert.swift:90-91`): inserting a grapheme extender at an existing leaf boundary — `"\u{301}"` at offset 2048 in 4,096 ASCII `a`s — splices at leaf-local offset 0 of the right leaf. The overflow re-chunk yields leaves `[2048, 1025, 1025]`; no edge chunk is undersized, so `redistributeStarvedEdge` skips, and the seam check covers only `crlfSeam`. The cluster `a\u{301}` spans the seam after leaf 0.
- **Delete**: deleting a base character whose extender starts the next leaf exposes a new adjacency — `TextRope("a"×2048 + "b\u{301}" + "c"×2045)`, `delete(in: 2048..<2049)` removes the `b`, leaving the right leaf starting with `\u{301}` next to leaf 0's trailing `a`. The delete path's seam handling is likewise `crlfSeam`-only, and the right leaf is not undersized, so no merge fires.

Violates `openspec/specs/rope-core-types/spec.md:222-224` ("no grapheme cluster SHALL span a chunk seam"). Reads remain code-unit-faithful — `content(in:)` slices by UTF-16 offsets and concatenation preserves counts, so no wrong content is observable and DEF-009's window-length precondition never fires — but the structural invariant that precondition's justification (and ADR-012's reasoning generally) rests on is broken. Coverage gap: the stress alphabet never inserts lone extenders, so the per-operation validator (DEF-007) never sees the shape. Root-cause note: `\r\n` is just one grapheme cluster — the CRLF-only seam machinery is the special case of the repair this defect requires.

### DEF-017: Delete-path merge starves a leaf in isolation without consulting the other-side neighbor — `fixed`

Fixed 2026-08-04 (`4a9cfbb`, change `fix-delete-merge-starvation`): other-side consultation at the merge's starved-emission site — `combinedLeaf` makes a single redistribution attempt between an undersized emitted chunk and `merged.last`, gated by the shared `Node.isBoundaryStarved` (producer/validator agreement with `isStarvationJustified`), preserving the no-retry discipline — plus the `absorbableStarvedEdge(between:and:)` gate at the deletion path's ancestor levels (`deleteFromInner`'s merge-gate or-term and `mergeUndersizedInnerNodes`' combine disjunct, funneling cross-parent pairs through `combinedInner` into the same-parent repair). Adjacency is defined document-order over the flattened leaf sequence, in producer/validator agreement (rope-core-types clarification). The repro shape now resolves to `[1049, 1048, 1027]` (cross-parent variant identically at the common ancestor); the two-sided-starved trio remains an accepted fixed point. Stress alphabet extended with the three lone extenders (`\u{301}`, `\u{200D}`, `\u{FE0F}`) and all five pinned seeds run green over it, per-op seed `0xDEF007` validated byte-exactly every operation.

Filed 2026-08-04 during `fix-grapheme-seam-repair` task 5.3 (discovered by extending the stress alphabet with lone grapheme extenders; reproduced byte-identically on pre-change 0.10.x sources, so it is not introduced by that change). The delete-path analogue of DEF-001's fifth manifestation, which was fixed for insert-overflow and construction only (`redistributeStarvedEdge`).

`Node+Merge.swift` (`mergeUndersizedLeaves` → `combinedLeaf` → `rebalancedChunks`): when an undersized leaf combines rightward and the combination is boundary-starved, the minimal-shortfall split's undersized output is accepted against *that pair* — but the merge never checks whether the *other-side* neighbor could absorb it, violating ADR-012's per-adjacent-leaf starvation predicate (`openspec/specs/rope-core-types/spec.md`: undersized only when starved against **each** adjacent sibling). Deterministic shape from stress seed `0xDEF007` + extender alphabet, iteration 48: leaves `[…, 1074, 1024, 1034, …]`, a delete across the 1024|1034 seam leaves `[1024→1023, 1034→1027]`; the pair's 2050-byte combination is starved (a `U+1F389` spans its `[1024, 1026]` window — no extender involved) and re-splits to the same `[1023, 1027]` fixed point, while the left neighbor's 2097-byte combination has boundaries throughout its `[1024, 1073]` window, so `chunkSizeViolations` reports "Leaf has 1023 UTF-8 bytes … redistribution with leaf (combined 2097 bytes) would conform". All five pinned stress seeds hit the class once the alphabet includes extenders (the RNG stream reshuffle exposes it; the mechanism needs only old-alphabet emoji). Blocks the stress-alphabet extension DEF-016's coverage gap calls for. Likely fix: consult the other-side neighbor after a starved combination, mirroring the insert path's `redistributeStarvedEdge` — a merge-path mechanism change deliberately out of `fix-grapheme-seam-repair`'s scope.

### DEF-018: Equality is an accidental hybrid — canonical-equivalence leakage in `==`, the op log, and the drift oracle — `fixed`

Fixed 2026-08-06 (`876a8a4`, change `fix-equality-contract`): all three manifestations closed in one dialect. (1) `TextRope.==` tier 3 is now `lhs.content.utf8.elementsEqual(rhs.content.utf8)` — tiers 1 and 2 untouched, and the tier-2 soundness proof is now genuinely valid rather than accidentally safe; the CCC-reorder pair is red-first pinned by `testCanonicallyReorderedCombiningMarksAreNotEqual`, the NFC/NFD pair by the labelled early-out pin. The cross-buffer drift is gone: `testEqualityDialectAgreesWithOracleOnCanonicallyReorderedContent` pins `RopeBuffer` against the `MutableStringBuffer` oracle on the exact pair they used to disagree on. (2) `BufferOperation.Kind` has an explicit `==` comparing every text payload with `utf8.elementsEqual`; `BufferOperation`, `UndoGroup`, and `OperationLog` inherit it through their synthesized conformances (`UndoGroup.actionName` stays a Swift `String` comparison by decision — it is a menu label, not recorded text), and `testEveryPayloadOfEveryKindParticipatesInEquality` guards the hand-written comparison's field coverage. (3) `assertDriftMatch` and both `assertUndoEquivalence` overloads (and `assertSendableUndoEquivalence` by delegation) now assert `Array(content.utf8)` alongside the readable `String` assertion. `isCanonicallyEquivalent(to:)` and `isTriviallyIdentical(to:)` land as named predicates for the two questions the canonical dialect was silently answering, and the never-normalize storage guarantee is pinned by `TextRopeNormalizationTests`. The allocation-free leaf-streaming zipper is unblocked by this ruling but stays on the DEF-010 ledger.

Filed 2026-08-06 after the equality-contract analysis (codex consult + 4-Opus tribunal, unanimous verdict; decisions recorded in the "Decisions (2026-08-06 grilling)" section below). Three related manifestations, all verified:

- **`TextRope.==` (`TextRope.swift:50-54`) is a hybrid relation**: summary early-out (code-unit-flavored), then `content ==` (canonical). Verified both ways: `TextRope("é") != TextRope("e\u{301}")` though `String ==` says equal; `TextRope("e\u{301}\u{323}") == TextRope("e\u{323}\u{301}")` though byte-different (equal summaries, CCC reorder). The canonical fallback breaks congruence: two `==` ropes can report different `utf16Count` and diverge under the identical operation at the identical offset — poison for the offset-addressed API and the echo-suppression/convergence consumers (`RopeBuffer.==`, `SendableRopeBuffer.comparator(.content)`). Cross-buffer drift TODAY: `MutableStringBuffer.==` (`NSString.isEqual`) says unequal on the CCC pair where `RopeBuffer` says equal. The spec is internally inconsistent: `rope-core-types/spec.md:106` mandates `content` equality (canonical) while `:114`'s tier-2 soundness proof holds only for code-unit semantics.
- **Operation-log types** (`BufferOperation`, `UndoGroup`, `OperationLog`) use synthesized `Equatable` over `String` members — canonical — so `comparator(.content, .undoHistory)` mixes dialects in one call.
- **Drift-oracle hole**: `RopeBufferDriftTests` (and `assertUndoEquivalence`) compare `content` via `XCTAssertEqual` on `String` — canonical — so a rope-side normalization divergence would pass the oracle suite undetected.

Underlying gap: the repo has no normalization policy anywhere (the word appears in no source, spec, or doc). Ruling (2026-08-06): **code-unit equality** across the package; see Decisions for the full obligation list.

### DEF-005: `TextRope: Equatable` has zero tests — `fixed`

`TextRope.swift:39`. Archived task `2026-07-29-m2-rope-foundation/tasks.md:36` is ticked naming Equatable coverage in `TextRopeConstructionTests.swift`; no rope-to-rope equality assertion exists anywhere. Spec: `openspec/specs/rope-core-types/spec.md:102-113`.

Fixed 2026-08-03 (`46ee53f`): `TextRopeEqualityTests.swift` covers the six spec cases, including equal-content/different-shape (leaf shapes asserted to differ) and equal-summary/different-content; the archived task's tick carries a disclosed correction note.

### DEF-006: Canonical spec contradictions and silent task rewrites — `fixed`

- ~~`openspec/specs/rope-target-setup/spec.md:7` says TextRope "MUST NOT depend on ... Foundation's NSRange"; three sibling canonical specs mandate NSRange and four source files use it publicly. Decide and amend one side.~~ Fixed 2026-08-04 (`9ef3750`, `9d36811`, change `foundation-free-textrope` per ADR-013): the code moved — TextRope is Foundation-free with `Range<Int>` primitives, the NSRange surface lives in TextBuffer extensions, and the MUST-NOT clause is grep-checkably true.
- ~~`openspec/specs/rope-replace/spec.md:34,45` ("No insert/delete operation SHALL occur" in degenerate cases) is false as written — replace composes unconditionally; correctness rests on the primitives' undocumented pre-precondition early returns.~~ Fixed 2026-08-04 (same change, DEF-006b): the replace spec states observable equivalences (result equals `delete(in:)` / `insert(_:at:)` alone), pinned by equivalence tests.
- ~~`openspec/specs/rope-insert/spec.md:87,95` says an overflowing inner node splits "into two"; implementation is n-way.~~ Superseded during the train: the canonical insert spec now describes the n-way `splitInner`/sibling-batch behavior (promoted by `fix-rope-split-point` and `perf-rope-equality-and-bulk-insert`).
- ~~`m2-rope-delete` tasks 1.3/2.4 had the mandated `Node+Merge.swift` path rewritten to `TextRope+Delete.swift` inside fix commits `8e7ec0c`/`2abfd52` without disclosure (contrast the split seam, which got the spec-named `Node+Split.swift`).~~ Done 2026-08-03 (`6386e45`): merge machinery extracted to `Node+Merge.swift` as pure movement (DEF-006c).
- ~~All 11 promoted canonical specs still carry `## Purpose / TBD`.~~ Fixed 2026-08-03 (`3997670`, change `docs-rope-disclosure`).

### DEF-007: Stress suite validates invariants at 1% sampling — `fixed`

`TextRopeStressTests.swift:532,681`; `TextRopeInsertTests.swift:238`. `verifyTreeInvariants` runs every 100th op; DEF-001's manifestations are transient and slipped through 40,000 ops. Add at least one seed run validating every operation.

Fixed 2026-08-03 (`1e6a6aa`): `testPerOperationInvariantValidation` (seed `0xDEF007`, 2,000 ops, validated after every operation) alongside the four sampled 10k seeds, judged by the exact ADR-012 predicates (per-adjacent-leaf starvation, whole-cluster exception, unconditional seam check) — it caught a real producer gap on its first run. Sampled runs keep sampling with an explanatory comment.

### DEF-008: No concurrent-COW test on multi-level ropes — `fixed`

`SendableRopeBufferConcurrencyTests.testTaskGroupParallelReplace` fans 1000 parallel mutations over a single-leaf template, so concurrent path-copying below the root is never exercised. `TextRope: Sendable` (`nonisolated(unsafe) var root` over non-Sendable `Node`) rests entirely on the COW discipline this would verify. (Raised by ta2-speccer.)

Fixed 2026-08-03 (`46ee53f`): height-3 template (72×2047+`\n`, height pinned) exercised concurrently at rope level (`TextRopeConcurrentCOWTests`) and buffer level (`testTaskGroupParallelReplaceOnMultiLevelRope`); developer-local TSan run clean, invocation documented at the test.

### DEF-009: `expandingWindow` assumes returned window length equals requested — `fixed`

Fixed 2026-08-03 (`03ebba7`, change `fix-composed-sequence-reads`): the structural fix is ADR-012's grapheme-first chunk bounds, landed by `fix-rope-split-point` — a chunk seam can no longer fall inside a `Character`, so the desync is unreachable; the enforcing hard `precondition` on the materialized window length landed here.

`TextRope+ComposedSequences.swift:37-41`: `local` is computed assuming `content(in:)` returns exactly `windowEnd - windowStart` units; false when a chunk boundary falls mid-`Character` (the documented degenerate fallback at `Node+Split.swift:87-88`). Surrogate guards cover window edges only. Add a length assertion or handle the desync.

## Low

### DEF-010: `TextRope.==` materializes full content on mismatch — `fixed`

`TextRope.swift:39-43` reached from `SendableRopeBuffer.==`. TheArchive2's echo suppression compares content per edit event, making this a per-keystroke O(n) path. Consider summary-based early-out (utf8/utf16/lines mismatch ⇒ not equal) before materializing.

Fixed 2026-08-03 (`3f4b8e4`, change `perf-rope-equality-and-bulk-insert`): three-tier `==` with an O(1) root-summary early-out; soundness guarded by equal-summary/different-content tests. The equal-summary tier-3 path still materializes — allocation-free streaming comparison stays deferred pending a TheArchive2 profile.

### DEF-011: Read/insert performance regressions — `fixed`

- ~~`unsafeCharacter(at:)` ~5× slower post-`9570025` (window materialization + NSString bridge + two descents per call); no fast path for the common non-surrogate/non-mark case. Deferred — benchmark-driven.~~ Resolved 2026-08-04 (`fd7f2c0`, change `perf-read-fast-path`): conservative printable-ASCII simple-cluster fast path in `composedCharacterSequence(at:)` — one 3-unit block read; when the offset and both existing neighbors are in `0x20...0x7E`, the single-unit string is returned with no window materialization and no `NSString` bridge; anything else (including CR/LF) falls through to the windowed path unchanged. Measured (release, min-of-3, 20k-call batch): ASCII ~1 MiB per-call 1,492 → 289 ns (5.2× faster; vs `MutableStringBuffer` 10.52× → 2.81×); emoji-heavy and regional-indicator documents unchanged within variance (3,012 → 2,887 and 8,808 → 7,767 ns/call). Pinned by the `RopeReadPerformanceTests` size-independence ratio (1 MiB vs 4 MiB batch, measured 1.11×, bound 2×) and the mixed-content every-offset drift sweep.
- ~~Huge inserts into a non-root leaf are quadratic: repeated `splitLeaf` copies the whole tail each round (`TextRope+Insert.swift:37-44`); the root-leaf path already re-chunks in one pass — mirror it.~~ Resolved 2026-08-03: dissolved by `fix-rope-split-point`'s single-pass re-chunk; pinned linear by `3f4b8e4`'s perf-ratio test (1 MiB → 4 MiB ratio 4.01).

### DEF-012: `lineRange`/`wordRange` O(n) vs public large-document claim — `fixed`

Tagged `[M3 Rope Queries]` at `RopeBuffer.swift:44` and `TextAnalysisCapable.swift:46`, but the default `lineRange` at `TextAnalysisCapable.swift:51-55` (the one `SendableRopeBuffer` inherits) is untagged, and `RopeBuffer.swift:6-7` DocC still claims superiority for "very large documents" without caveat.

Docs half fixed 2026-08-03 (`8158875`, change `docs-rope-disclosure`): third marker on the inherited default; DocC recommendation scoped to editing with the materialization exception named on both rope buffers. ~~The O(log n) implementations remain M3 Rope Queries.~~

Queries half fixed 2026-08-04 (`544d811`, change `rope-log-queries`): both queries now run as windowed `TextRope` extensions in the TextBuffer target — `lineRange` via bidirectional 128-unit block-walks over `utf16CodeUnits(in:)` with exact `NSString.lineRange(for:)` delimiter semantics (LF, CR, CRLF longest-match, NEL, LS, PS), `wordRange` via the unchanged `computeWordRange` over an expanding window that doubles on edge-touch or an inconclusive whitespace scan. Explicit overrides on **both** `RopeBuffer` and `SendableRopeBuffer` (the latter previously inherited the O(n) defaults); per-call cost O(log n + result length); all three `[M3 Rope Queries]` markers and both DocC O(n) caveats removed. Results pinned observation-identical to `MutableStringBuffer` by the text-analysis drift zoo; size independence pinned by the 1 MiB vs 4 MiB ratio tests (`RopeBufferQueryPerformanceTests`, measured before → after: `lineRange` 3.99× → 1.06×, `wordRange` 2.19× → 1.02×, bound 2.0×).

### DEF-013: CHANGELOG 0.9.0 gaps — `fixed`

Fixed 2026-08-03 (`f657657`, change `docs-rope-disclosure`): the released 0.9.0 section amended in place with the Added section and seven Fixed disclosures; findLeaf fixes deliberately undisclosed.

No `Added` section: `RopeBuffer: CustomStringConvertible` (`98b5a35`) and the public composed-sequence API are undisclosed; the seven behavior-changing structural fixes are summarized as test work. Amend under the upcoming patch release notes.

### DEF-014: Test hygiene — `fixed`

- ~~`NodeTests.swift:42-48` pins DEF-001(4)'s buggy split point (fix together).~~ Fixed 2026-08-03 (`135457d`): reframed as the reasoned minimal-shortfall case, value asserted from ADR-012's reasoning.
- ~~`testDeleteLeafMergeDoesNotSplitCRLF` (`TextRopeDeleteTests.swift:306`) still executes no merge; `testDeleteSpanningLeaves` (`:108`) spans but never merges — rename or reshape.~~ Fixed 2026-08-03 (`135457d`): both reshaped so the merge genuinely fires; exact shapes asserted.
- ~~`testDeleteCausingLeafMerge` (`:130-131`) assertions don't discriminate merged from un-merged shapes; assert `[1050, 1050]`.~~ Fixed 2026-08-03 (`135457d`).
- ~~`testConsecutiveRoundTripsAreIdempotent` (`RopeTransferIntegrationTests.swift:126-143`) round-trips the same unmutated buffer thrice instead of chaining receiver into the next pass (spec `rope-transfer-convergence/spec.md:74-76`). Assigned to `fix-rope-cow-and-equality-coverage` per the 2026-08-01 decisions.~~ Fixed 2026-08-03 (`46ee53f`): each pass now chains the previous receiver; green on HEAD as predicted, plus redo/undo on the final receiver.
- `Node+Split.swift:71` doc comment misstates the fallback's trigger (fires on plain `\r\n` at width-1 windows, not just degenerate ZWJ chains) and omits the oversized-right-chunk residue.
- `RopeBufferDriftTests.swift:49` `MARK: - Delete` sits above the insert-with-selection tests.

## Editor stress review (2026-12-28)

### DEF-019: Errors strand undo groups — `fixed`

At 4f23168, reject an out-of-range auto-edit after undo, then type and undo again. The rejected operation left grouping open, redo survived the new edit and undo left "ok?" instead of "ok". Throwing after inserting "a" also stranded that edit in both log owners. EditorResilienceTests reproduced 14 assertion failures across two tests. Finish automatic groups on every exit and preserve completed operations when an explicit group throws. Discard empty failed groups to preserve redo. Successful explicit empty groups keep their prior behavior.

### DEF-020: An overflowing NSRange traps at the throwing buffer boundary — `fixed`

At dfa3260, testRange_HalfSurrogateReadsAndInvalidBounds exited with signal 5 on extreme bounds. Containment added location and length, and the error description independently repeated the addition. Reject an unrepresentable end before arithmetic and print start and length when the end cannot be represented. Keep TextRope's deliberate preconditions.

### DEF-021: Undo duplicates the base of a combining sequence — `fixed`

At 9e5f33, deleting only U+0301 from a decomposed e and undoing returned UTF-16 [101, 101, 769] instead of [101, 769]. Reproduced in both Undoable and TransferableUndoable. The old payload came from a composed-sequence read. When the read expands, extract the requested span for replay, leaving public reads unchanged. See testInverse_PartialCluster_RestoresOnlyRemovedUnits.

### DEF-022: Insertion inside a surrogate pair records the wrong undo location — `fixed`

At 8c89aaa, insert x at offset 2 in a🎉b. The rope correctly rounds down to 1 (TextRopeInsertTests), but undo removes 2..<3, leaving ax🎉b, and redo yields axx🎉b. Four failed assertions in testInsert_BetweenSurrogates_UndoUsesActualLocation across the Foundation, transferable and sendable paths. Return the actual offset internally from the leaf splice and record it in each inverse. Public insert and selection semantics remain unchanged.

### DEF-023: Replacing the final trail surrogate traps — `fixed`

At c63f4df, replace 2..<3 in a🎉 with x. Swift removes both units, then the insert precondition traps with offset 2 out of range 0...1. After checking the original bounds, use the post-delete end when the original position no longer exists. testTrailingSurrogateAtEnd_ReplacementCanComplete now expects ax. All previously successful placements are unchanged.

### DEF-024: Split-surrogate deletes and replacements replay at the requested offset — `fixed`

At c63f4df, delete the trailing half of 🎉 in a🎉b. Undo yielded ab🎉. Replacing the same span with x produced abx by the specified delete-then-insert order, but redo gave abx🎉. An empty replacement range between the halves duplicated x on redo. Six red assertions in testHalfSurrogateEdits_ReplayActualRopeSpan. ReplaySpan rounds both ends down as the rope does and preserves the intervening BMP scalar when the subsequent insert steps past it.

## Editing boundaries (2026-12-29)

**Implemented in ADR-015 and CharacterEditing.** Ordinary editor commands operate on whole Swift Characters. A skin tone picker replaces the complete emoji. Deliberate lower-level edits may address individual Unicode scalars inside a Character. Reject a text mutation through the throwing buffer API if either UTF-16 endpoint splits a surrogate pair, including a zero-length insertion point. Throw `BufferAccessFailure` before changing text, selection, undo or redo. Keep composed reads and exact undo payloads separate. This settles the direction raised in the 28 December journal. The nonthrowing TextRope API retains its raw splice behavior. AppKit continues to handle marked text.

### DEF-025: Deleting half a surrogate can strand the caret beyond the document — `fixed`

Reproduced at `48b99e5` with this failing check.

```swift
let buffer = RopeBuffer("a🎉")
buffer.setInsertionLocation(3)
try buffer.delete(in: NSRange(location: 2, length: 1))
assert(buffer.range.contains(buffer.selectedRange))
```

Actual selection was {2, 0} in document {0, 1}. The rope removed both units. RopeBuffer subtracted the requested one unit from the caret. The rejection test now expects unchanged a🎉 and caret 3, with redo still available.

DEF-025 verification. The new rejection test failed on all four entry points before the fix. Validate original ranges before capture and callbacks. The exhaustive 120-span fixture now distinguishes scalar boundaries from rejected endpoints. Discard invalid AppKit staging only at commit.

**Separate editor concern.** Deleting X from `\rX\n` with the caret at 2 produced CRLF and caret 1, inside the new Character. Removing the first regional indicator from 🇩🇪🇫🇷 with the caret at 4 produced caret 2 with boundaries 0, 4, 6. Both edits were scalar-aligned and undo restored the original UTF-16 and caret. Resolve visible selections against the resulting text with the editor's movement direction. Preserve exact scalar ranges for inverse operations. Check marked text and cancellation in a live input method before applying any caret adjustment during composition.

### DEF-026: Regional indicator edits split flags across leaves — `fixed`

At ff178a6, testRegionalIndicatorParityAcrossLeaves failed twice. Inserting or deleting one indicator before 4096 flags shifted pairing across leaf boundaries. Two adjacent Characters can still count as two after their boundary moves. Repartition the affected indicator run together.

### DEF-027: Indicator repair misses pasted runs and moves raw suffixes — `fixed`

At 59dc7b3, testFlagPasteAfterUnpairedIndicator failed twice. A paste of 512 paired flags following a single indicator at a seam left the next seam invalid. Include the leading unpaired indicator in the splice. Raw deletion of 1..<2 in 🎉🇩🇪x plus padding yielded x🇩🇪. Reinsert at the actual deletion start derived from the removed length.

### DEF-028: Choosing the same skin tone clears redo — `fixed`

testChoosingCurrentSkinTonePreservesRedo failed in the first command implementation. An identical replacement registered a new operation. Compare exact UTF-16 content and only collapse the selection for an unchanged replacement.

## Release compatibility review (2026-12-29)

### DEF-029: External text view subclasses can lose source compatibility — `fixed`

An external Swift 6 client subclassing `NSTextViewBuffer` with its own `wordRange(for:)` compiled against 0.12.0. Against af84715 the same declaration fails with “overriding non-open instance method outside of its defining module”. The word-search optimization had introduced a concrete public class method. The old protocol default allowed a subclass to define its own same-named method. Adding `override` alone could not fix this.

A constrained main-actor extension fixed that declaration but broke another 0.12.0 client. At 7b7e7bd a subclass inheriting the default to satisfy its own nonisolated protocol failed with ConformanceIsolation. Both clients are now in the external fixture. The original protocol default remains the only public entry point. It searches storage on the main actor only for large, exact NSTextViewBuffer instances. Subclasses keep searching their own `content`.

Check the unchanged client against any checkout, for example one of 0.12.0. The script exits with 0 for compatible, 1 for rejected and 2 for inconclusive.

```sh
sh Tests/CompileFixtures/check.sh [package-root]
```

Regression tests are `testWordRange_SubclassDeclaresItsOwn` and `testWordRange_ViewAndCustomContent`, which covers direct and generic calls. They check results and cannot detect a lost speedup. The journal's release benchmark covers that and is still to be repeated for this fix.

### DEF-030: Nested delegate edits leave the inner history on different text — `fixed`

Reproduced on 0164c36 by `nestedDelegateEdits` on the main actor. Start empty. Stage b at zero, stage and commit a at zero, then commit b at zero. UTF-16 is [98, 97]. The second stage overwrote the first. Its commit consumed the only pending change, so the outer commit went unnoticed. Undo replayed the inverse of a against b, leaving [97]. A second commit for overlapping stages must invalidate history. A veto has no second commit and must keep history usable.

The bridge remembers overlapping forwards until the next commit. An additional commit without another forward invalidates the log. A marked-text callback transfers responsibility to the composition baseline. The first attempted fix kept the discard armed and lost history on 16 of 32 cancellation cases. Both callback variants now pass, with undo and redo verified.

### DEF-031: Prepend hides a lone indicator before a paste — `fixed`

At f5fc85f start with 2042 ASCII a, U+0600, 🇩 and 2048 ASCII b. Insert 513 🇪 at UTF-16 offset 2045. The seam at byte 4096 splits a flag. Counts 1 through 512 passed. The DEF-027 prefix check assumed every indicator inside a Character was the second of a pair. A Prepend scalar also joins the first one. Inspect the preceding scalar inside that Character to distinguish them. See `testPrependBeforeIndicatorPaste`.

### DEF-032: Insertion repairs only the preceding grapheme seam — `fixed`

On 15bbb8e insert 👩 at UTF-16 position 2045 in 2045 a + U+200D + 💻 + 2044 b. The seam at byte 2052 splits 👩‍💻. Inserting a pictograph changes the context of the trailing joiner. Inspect both neighbors of the changed run. See `testInsertingPictographBeforeTrailingJoiner`.

### DEF-033: Insertion leaves mergeable chunks outside the split — `fixed`

On 15bbb8e insert e followed by 600 U+0301 at 11240 in 18432 a. The 1000-byte chunk could borrow from its neighbor across a parent boundary. Insert 513 U+0301 at 2048 in 4096 a and a 1022-byte chunk left after seam repair could merge with its right neighbor. Insertion previously consulted only same-parent neighbors before repairing a seam. Use the same recursive redistribution as deletion. See both `testStarvedEdge` cases.

### DEF-034: A deletion can increase node fan-out — `fixed`

On 2994071, delete 16379..<16380 in 16376 a + 👩 + U+200D + hyphen + 💻 + 16380 b. The new grapheme forces a three-way split of two leaves. The merged parents hold 17 children and halving emits a node of nine (limit eight). The same error occurs inside one full root or child. Use the existing multi-way split for combined parents and propagate overflow after deletion up to the root. See both `testJoinedEmojiExpandsFull` cases.

### DEF-035: Rebalancing assumes a cluster fits the split window — `fixed`

On 2541653 insert U+0301 at offset 2048 of 4096 ASCII a, repeated 1000 or 1025 times. The three-way split at 1000 marks yielded a mergeable 682-byte leaf and a 2049-byte leaf holding multiple Characters. At 1025 marks, the joined leaves exceed 4096 bytes and forming the two-way search range traps. Search only feasible windows, check all three chunk sizes and carve whole clusters when a balanced split is impossible. See `testCombiningPasteAtSeam`.

### DEF-036: Merge decisions go stale when either neighbor changes — `fixed`

Two red cases on ff4bb54. In 1901 a + e + 900 combining acute accents + 99 a insert 74 combining acutes at 1901. The middle chunk has 149 bytes and could borrow from its left neighbor. In 800 a + e + 600 combining acutes + 300 a, append 1347 a and delete 2647..<3048. The 800-byte chunk can now merge with its 1224-byte neighbor. The one-way scan finalized both edges too early. Recheck all new adjacencies, including across inner nodes. See `testCombiningPasteLeavesMergeableMiddleChunk` and `testPreviouslyStarvedLeafCanMergeAfterRightNeighborShrinks`.

### DEF-037: A second outer delegate commit can survive the first reset — `fixed`

On e6e03b4 start empty, stage b, stage a, insert c, commit a, insert d, commit b, all at zero. The first reset forgot the still-outstanding b. Undo changed bdac into dac instead of leaving bdac alone. Count superseded forwards across intervening edits, including plural staging. AppKit does not report vetoes separately. A forward with no matching commit leaves a possible outer edit, so hosts must forward each real change exactly once. See `nestedEditsWithInterveningCommand`.

### DEF-038: Splitting beside a long Character takes quadratic time — `fixed`

On d80c2bf put e followed by 1500 combining acute accents after 4096 a and insert one more accent. Each insertion took 56 ms in a release build, against 2 µs in plain text. The coverage-guided fuzzer exposed it by running only 12 inputs per second. The split-point search tested every byte in its window, and each test rescanned the whole Character. No boundary lies inside a Character, so its two edges answer the search in one lookup. The same insertion now takes 0.6 ms. `BoundarySearchTests` compares both searches with an enumeration of all boundaries. It passed before and after the change and does not measure time.

### DEF-039: Deleting inside an oversized Character leaves an oversized leaf — `fixed`

Found by review on d80c2bf, already present at d62bd11. Join 601 👩 with U+200D (4204 bytes, one Character) and delete the 300th joiner. The leaf keeps 4201 bytes but now holds two Characters, although a leaf may exceed 2048 bytes only as a single one. Text, counts and seams stayed right. Deletion reported only undersized leaves. It now divides an oversized leaf again, also when the root is that leaf. See `testDeletingInsideOversizedCharacterSplitsItsLeaf`. The generated rope edits missed it because no fragment held a Character that long with a joiner in the middle. With such a fragment, the fuzzer finds the fault on the old deletion within a minute.

### DEF-040: The history bridge guesses edits from the order of callbacks — `fixed`

Found by review on d80c2bf. All but the last case also occur on d62bd11. The delegate forwards every callback once. Expected texts are in `BridgeCallbackOrderTests`.

- Insert a at 0, then bb at 0. Refuse an attribute change inside that callback. Undo gives ba, not a.
- In ab replace all with zc. Inside that callback refuse z for the first unit. Undo gives ac, a text that never existed.
- Call undo inside a `shouldChange` callback, or while text is marked. The recorded offsets no longer fit.
- Edit elsewhere during a composition, or begin one inside another edit's callback. Undo removes text the user typed before.
- Refuse an edit, then change attributes and insert inside that callback. The history is gone. DEF-037 introduced this.

DEF-030 and DEF-037 each added rules for one callback order. They shared a premise: the order tells which edit happened. It does not, because AppKit reports no refusal. The bridge now keeps a copy of the text. Where the text storage reports a change, it compares the view with that copy. A forward is recorded when it turns the copy into the view's text, and the history is discarded when none does (ADR-016). This replaces the count of superseded forwards.

The `textViewHistory` property generates nested, refused, composed and undone edits on a real view. It also requires that every edit is recorded and that undo and redo produce the predicted text and selection. It fails on the previous bridge and when recording or replay is disabled. The new bridge passed 60,000 scripts of up to 60 bytes (`count` in `Properties/Tests/EditingTests/TextView.swift`, committed with 2,000). AppKit raises its own exceptions when marked text changes inside a composing callback, so the rule does not nest there. The tests of DEF-030 and DEF-037 now expect both edits to be undone instead of a discarded history. Live input methods remain T2.

### DEF-041: Undo traps when the view refuses the replay — `fixed`

On d80c2bf insert a, set `isEditable` to false and call `undo()` on the bridge, or refuse the replayed edit in the delegate. `OperationLog.undo` turned the refusal into a precondition failure. The bridge now replays with errors. It keeps the history when nothing changed and discards it when a later edit of the group was refused. The menu item is disabled for a read-only view. See `a read-only view refuses undo and keeps the history` and the three tests after it.

### DEF-042: Building a rope from an NSString takes quadratic time — `fixed`

On d62bd11 pass `NSTextStorage(string: text).string` to `TextRope(_:)`. In a debug build 1, 2 and 4 MB took 0.7, 3.2 and 9.7 s, against 0.01 to 0.06 s for the same native string. The string of a text view is bridged, so buffers and snapshots made from large views were affected. Each lookup of a UTF-8 offset in such a string starts over. The initializer now copies the string to contiguous UTF-8 first, and 4 MB take 0.2 s. No test measures time.

### DEF-043: Replacing a Character with itself can become an undo step — `fixed`

Found by the first long coverage-guided run on 5ef2430, minimized by hand. In e + U+0301 + U+200D + é call `replaceCharacter(at: .start, with:)` with the first Character itself. The text stayed right, but an empty step was recorded and redo was lost, against ADR-015. The comparison used `content(in:)`, which expands to Foundation's composed sequences and returned the é as well. It now reads exactly the replaced range. The input `[18,51,14,81,249,51,14,125,121,35]` for the rule `commands` failed the same way. See `testIdenticalReplacementBesideJoinerPreservesRedo`.

## Contract shared by all buffers (2027-01-01)

`BufferContractTests` runs one table against the plain buffers, both undo wrappers around each of them and `SendableRopeBuffer`.

### DEF-044: TransferableUndoable records an edit inside modifying twice — `fixed`

In `abcd` call `modifying(affectedRange: {0, 2})` on a `TransferableUndoable` and insert `XY` at 1 through the same wrapper inside the block. Undo gave `ad`, redo `aXYbYd`. The insertion recorded itself and `modifying` recorded the whole range again, so undo removed the text twice. `modifying` now keeps individual operations when replay on the original span accounts for the complete change, including the text removed and every Unicode scalar boundary. Otherwise it records the span once. A block that leaves text unchanged adds no operation. Direct writes must stay inside the announced range. Wrapper writes can extend it before the mutation. See `MixedHistoryTests`. Counting operations alone failed in review: a nested `modifying` without a change hid a direct edit of the base. See `testEditsInsideModifyingUndoAsOneStep` and `testBaseEditBesideOperationsThatChangeNothingIsUndone`.

### DEF-045: Selecting through Undoable traps without an undo manager — `fixed`

`Undoable(NSTextViewBuffer)` asks the text view for its undo manager, which is nil outside a window. Setting `selectedRange` stopped the process, also in release builds, although it records nothing unless selection changes are being recorded. It now asks for the manager only then. Edits still require one. See `testSelectingInAViewWithoutAnUndoManager`.
