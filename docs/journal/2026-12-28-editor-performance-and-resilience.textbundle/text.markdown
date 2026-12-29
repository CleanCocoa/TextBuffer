# TextBuffer night journal · 28 December 2026

**Editor performance and resilience**

Baseline `43fe9ee` · Benchmark harness `e4aa026` · Final measurements `c63f4d9`

The biggest gain depended on what happened before the query. A fresh 50 MB text view already found a word in about 7 µs. After typing, pasting and deleting, the same search took 5.67 ms. Searching the backing storage brought it back to 7.50 µs. Rope typing improved 1.26–8.83× across nine cases. Six reproducible faults surfaced in range handling and undo.

The investigation used 20× speed and 10× resilience as goals. It kept the public editing API, the selection and replay contract in ADR-009, grapheme boundaries in ADR-012 and Foundation-free rope storage in ADR-013. The baseline already included the rope and undo-log branches.

## Results

Compare [baseline](assets/baseline.csv) and [final](assets/final.csv). Each contains 81 workload rows and nine controls. Values below are release medians in microseconds per operation. History numbers divide total time by operation count. The other CSV files are intermediate trials. The final gate also enabled EDITOR_MEMORY=1.

| Case | Before | After | Before / after |
|---|---:|---:|---:|
| View word, 10 KB | 4.46 | 4.18 | 1.07× |
| View word, 1 MB | 63.36 | 6.28 | 10.09× |
| View word, 50 MB | 5666.71 | 7.50 | 755.56× |
| Rope type end, 10 KB | 4.51 | 0.51 | 8.83× |
| Rope type start, 50 MB | 4.33 | 1.74 | 2.49× |
| Rope type middle, 50 MB | 4.68 | 3.72 | 1.26× |
| Rope type end, 50 MB | 4.83 | 1.93 | 2.50× |
| Rope paste, 50 MB | 6490 | 4489 | 1.45× |
| Rope group, 10 KB | 3.63 | 2.76 | 1.32× |
| Rope undo / redo, 10 KB | 5.08 / 4.02 | 4.15 / 3.27 | 1.22× / 1.23× |
| Rope line / word, 50 MB | 3.09 / 12.56 | 3.12 / 12.85 | 0.99× / 0.98× |
| Mutable word, 50 MB | 5.88 | 5.78 | 1.02× |

Only the 50 MB view word search cleared 20×. The final view range was 7.31–8.16 µs against 5468–7331 µs. A newly assigned view can already be fast, and this result depends on the preceding edit sequence. The largest median increase was mutable 1 MB end typing (52 → 55 ns). Changes in unrelated controls such as mutable middle typing (1302 → 901 µs at 50 MB) caution against attributing every difference to these patches. Full selection, UI layout and user latency need application traces.

Six distinct faults were reproduced and fixed (DEF-019 through DEF-024). No random failure seed surfaced. The new history runs cover 13,824 state transitions plus 120 exhaustive mixed UTF-16 replacement spans with undo/redo. Existing tree checks remain independent. Final post-history RSS after the large benchmark was 875855872 then 875872256 bytes for five cycles (+16 KiB). Absolute RSS depends on preceding workloads. No 10× resilience claim follows from these counts. Release passed with three pre-existing scaling checks skipped below their timing noise floor and existing expected undo-selection differences.

The final debug gate passed 688 XCTest and 108 Swift Testing cases with zero unexpected failures and no skips. All 450 final benchmark observations passed the result and completeness checks. The baseline ran 675 XCTest and 108 Swift Testing cases.

## Night log

### Baseline

[Five rounds](assets/baseline.csv), arm64 macOS 27.2, Swift 6.4.4 release. Debug and release gates passed. To reproduce the negative controls, pipe grep '^BENCH' output through sed '1d', sed '1p' or sed '1s/,0$/,1/' and pass /dev/stdin to report.py. All three failed as required. 50 MB word medians were 5.67 ms (view), 12.56 µs (rope), 5.88 µs (mutable). First candidate after resilience is the view's default full-content conversion.

### Resilience

Run the locked release suite with EDITOR_MEMORY=1. EditorResilienceTests uses seeds 28, 20261228 and 3735928559, a plain token array, exact UTF-16 snapshots, range, cursor and selection checks after each edit and replay. Across three bases 4,608 edits + 4,608 undos + 4,608 redos passed. The existing independent TextRopeStressTests seed 0xDEF007 checks tree structure every step for another 2,000 operations. A real AppKit change delegate appended during notification and both edits undid separately. Six fresh 10,000-group rope histories after undo and release gave process RSS bytes 128450560, 128614400, 128614400, 128794624, 128794624, 128794624. Allocator retention and unrelated test state are included. This short plateau cannot exclude leaks. Next probe rejected edits, partial Unicode ranges and throwing groups.

DEF-019 left an undo group open when a mutation failed or a block threw. Fourteen assertions failed before the fix. The log now preserves completed edits and keeps redo available after a rejected edit. Next investigate partial UTF-16 ranges.

DEF-020 covers invalid reads and deletes, including NSNotFound and an overflowing end. Both single-unit reads of the split emoji must return the entire emoji on all three bases. Next profile view word lookup.

DEF-021 caused undo to duplicate the base letter after deleting only a combining accent. The inverse now records the exact removed units. The slow fallback can copy a whole non-rope String for a partial cluster. Split-surrogate mutation policy remains a separate question because Swift String cannot store isolated halves.

### Word search on the view

The 50 MB standalone fixture measured ~7 µs both freshly assigned and after one insert/delete. Repeating inside the actual benchmark after all edits reproduced the cost. Temporary release instrumentation ran eight queries per mode in each round. Public lookup took 5.39–6.42 ms per call. Bridging content to NSString and reading length alone took 5.46–6.17 ms. Running computeWordRange directly on the storage proxy took 9.11–10.94 µs. The source of the cost is the full-content conversion in that state. Use the existing wordRange requirement directly on the view, preserving the previous content path for subclasses. Check the full matrix before retaining.

[Always use storage](assets/view.csv) rejected. 50 MB word lookup improved 710×, 1 MB improved 9.4×, but 10 KB regressed from 4.46 to 6.59 µs. A provisional threshold of 32,768 UTF-16 units keeps small snapshots. Measure intermediate documents.

At 20/40/80/160 KB, five rounds × 128 calls on the same edited views gave snapshot medians 4.83/5.77/7.57/12.17 µs and proxy medians 6.44/6.46/6.22/6.30 µs. Both returned length 5 throughout. Reject 32,768 units because it slows 40 KB. Choose 65,536 UTF-16 units (about 74 KB here). This is a crossover on this machine and corpus. The regression test uses a projected subclass above the threshold.

[Threshold matrix](assets/threshold.csv) passed the full release gate. Retain the existing wordRange signature with a concrete implementation. 10 KB 4.47 µs (flat), 1 MB 6.57 µs (9.6×), 50 MB 8.13 µs (697×). Rope 1 MB delete varied by 20% with overlapping ranges and no change in its code path. Recheck on the next matrix.

### Rope insertion and deletion

A temporary release probe spliced alternating a/b at the end of a 1,890-byte mixed leaf (3 rounds × 5,000). Control length 14–15 ns, splice 142–181 ns, splice and full summary 4,226–5,273 ns, splice and inserted summary 154–170 ns. The leaf rescan dominates. Count only inserted content. LF bytes and both encoded lengths compose even when graphemes join. Check all existing summary, seam, stress and COW tests and the whole matrix.

[Delta matrix](assets/insert.csv) versus threshold. All nine typing medians improved 1.22–1.36× with non-overlapping spreads, group 1.22×, redo 1.21×. Keep. The isolated leaf result overpredicted the gain. The splice also reads chunk.utf16.count for an end comparison even though the node already stores this number. Test that independently.

[Cached count](assets/count.csv) compared with insert. Start 2.05–2.58× faster, end 1.98–6.64× faster with disjoint ranges. Middle is flat because it still traverses UTF-16 for the insertion index. Keep. Undo remains 4.84 µs per step. The symmetric delete path still scans an entire leaf to summarize it after a one-unit edit. Try subtracting a single BMP scalar, retaining the general path for surrogate halves and larger edits.

[Single-scalar delete](assets/scalar.csv) versus cached count. Undo 4.84 → 4.45 µs (1.09×), disjoint rounds, unchanged larger deletion path. Retain. A separate duplicate traversal remains in delete: start and end both advance from the beginning of the leaf. Try advancing from the already located start.

[Advancing from start](assets/advance.csv) rejected. Undo 4.45 → 4.49 µs and no material improvement. Reverted. Next check replay of insert inside a surrogate pair against the scalar-boundary behavior in TextRopeInsertTests.

### Surrogate pairs and undo

DEF-022 fixes insert replay between surrogate halves. Check the same matrix to bound the cost of scalar detection.

[Insertion replay matrix](assets/pairfix.csv) passed. Rope typing moved by at most 5.5% compared with scalar, all nine spreads overlap. Next exercise half-surrogate deletes and replacements.

DEF-023 resolves the previously trapping terminal case by inserting at the remaining end. A separate failing replay test on a🎉b returned ab🎉 after undo. Next handle non-terminal inverse placement.

DEF-024 records a scalar-aligned inverse while preserving the original forward mutation. Extra boundary lookups apply to logged rope deletes/replacements. Next verify mixed replay and the final full gate.

## Waits for Christian

Decide the shared policy for edits that cut through a surrogate. Swift ropes round to scalar boundaries. Foundation storage can retain unpaired units which a Swift String history payload cannot faithfully hold. The exact-length promise in rope-delete and the delete-then-insert order in rope-replace cannot both describe every half-pair request. Recommend requiring scalar-aligned edits at the application boundary and deciding how to reject invalid ones across all conformers before changing public behavior. The implementation preserves successful forward edits, corrects their rope inverses and uses the surviving end for the previously trapping terminal case.

Further work should use real editor traces before adding a leaf index or cache. Measure logged large-range deletion and replacement separately (the harness times raw paste/delete). ReplaySpan does extra boundary lookups there. Longer memory soaks, nested delegate mutations during replay, and system UndoManager history timing remain outside these measurements. The last two delete trials returned 9% and no gain.

## Reproducing the measurements

The [report script](assets/report.py) checks the workload counts and results, then emits nanoseconds per operation for each of the five rounds, their median and their minimum and maximum. The table above uses microseconds. The historical CSVs are attached at each step of the log.

On this shared Mac check df -h ~ first (stop below 25 GB), then from the repository root run

    mkdir -p .build
    /usr/bin/lockf -k ~/.local/state/conductor/heavy.lock env EDITOR_BENCH=full swift test -c release -j 4 --filter EditorBenchmarks > .build/editor.log
    python3 docs/journal/2026-12-28-editor-performance-and-resilience.textbundle/assets/report.py .build/editor.log

Use EDITOR_BENCH=smoke for a single small round. Each full round constructs fresh buffers outside timing, in fixed order. NSTextView is detached, with no display or event loop. Sizes are decimal UTF-8 bytes rounded down to whole line pairs. The repeating line includes an emoji, a decomposed accent and CRLF. Each position gets 16 advancing inserts and untimed cleanup. Paste and delete use 1.2 MB. Queries repeat at one hot midpoint, substring covers 23 UTF-16 units. Group and history use TransferableUndoable on 10 KB. Each round includes an empty timer control. Compare per-call medians with the full min–max spread and raw rounds, including first-use costs. Treat noisy differences as inconclusive.

Two attempts assumed XCTest output and buffered print used separable streams. Both logs split the fourth round at the test completion message even with separate stderr. Emit complete rows directly and reject incomplete, duplicate and incorrect results.

## 29 December follow-up · Character editing

ADR-015 settles the editor policy. Use whole Swift Characters for ordinary headless editing and scalar-aligned UTF-16 ranges for primitive changes. The raw rope remains nonthrowing. Native composition stays with AppKit.

**What failed.** DEF-025 through DEF-028 cover the stranded caret, flag pairing across leaves, regrouping a paste after an unpaired indicator, preserving raw splice order and an unchanged skin-tone choice clearing redo. Adversarial review prompted the last three regression cases. A change to flag pairing can propagate across multiple subtrees. Include the affected run when splicing. Even when the character count stays constant, the original boundary can move.

**Checks.** Three deterministic seeds (29, 20261229 and 0xDEADBEEF) survived 900 command edits with exact UTF-16 and caret-boundary checks, then undid to the initial text. Seed 20261229 also drove 120 scalar edits on a 4,096-flag rope with tree invariants after every step. The 120-range matrix separately tests accepted and rejected surrogate endpoints. The AppKit bridge tests simulate staging and cancellation. A live input method remains unverified.

**Release measurements.** Five rounds, median µs, nominal 50 MB. New command columns compare the first working version at 4f51742 with c87ce09. Primitive rows compare the prior journal's final run with c87ce09. These are separate runs and small timing differences can be noise.

| Workload | Earlier | Current | Current min–max |
|---|---:|---:|---:|
| Mutable string, find character | 194388 | 3.31 | 1.94–6.31 |
| Mutable string, insert then backspace | 975271 | 1829 | 1432–2864 |
| Rope, find character | 0.57 | 0.56 | 0.51–1.21 |
| Rope, forward then backward | 2.31 | 1.70 | 1.68–1.90 |
| Rope, insert then backspace | 17.28 | 16.21 | 16.09–16.34 |
| Rope, primitive typing at start | 1.74 | 2.35 | 2.15–2.56 |
| Rope, primitive typing in middle | 3.72 | 4.45 | 4.26–4.66 |
| Rope, primitive typing at end | 1.93 | 2.05 | 1.96–2.09 |
| Rope, primitive large delete | 102.25 | 132.92 | 128.83–156.92 |

The first mutable implementation bridged the entire string. The revised one segments between proven breaks, falling back to the full string if necessary. After a few boundary probes it scans the window once, avoiding quadratic backward probing on long combining sequences. The fixture repeats ASCII, emoji, decomposed accents and CRLF. Each round measures 32 actions or pairs, except the 50 MB mutable case with only two. These results do not predict timings on an uninterrupted flag run.

Direct endpoint reads cut some rope validation overhead. The extra scalar and flag checks still cost time. In the 50 MB test primitive typing took 35%, 20% and 6% longer at the start, middle and end than on 28 December. Keep the correctness fixes. Next measure combining the endpoint and indicator checks with one tree descent. Neither project-wide performance nor resilience multipliers are established.

Run `EDITOR_BENCH=full swift test -c release -j 4 --filter EditorBenchmarks` under the conductor lock and capture stdout. Pass the log path to [characters.py](assets/characters.py) and [report.py](assets/report.py). The raw rounds, minima, medians and maxima in ns are attached for [initial commands](assets/characters-first.csv), [current commands](assets/characters.csv), [initial primitives](assets/character-primitives-first.csv) and [current primitives](assets/character-primitives.csv).
