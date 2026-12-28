# Editor measurements, 2026-12-28

Christian's targets of 20× speed and 10× resilience guide this investigation. Keep the public API, UTF-16 semantics, grapheme boundaries (ADR-012), Foundation-free storage (ADR-013), and inverse replay including selection (ADR-009). Gate each slice with swift test. Count distinct reproducible faults and successful steps separately. No composite score.

The rope and undo-log branches are ancestors of 43fe9ee. Their TASK-021 convergence tests and later OpenSpec fixes already apply. Baseline debug suite passed (675 XCTest and 108 Swift Testing, including existing expected failures). Next run the release matrix, then stress undo and boundaries before changing hot paths.

## Protocol

On this shared Mac check df -h ~ first (stop below 25 GB), then from the repository root run

    /usr/bin/lockf -k ~/.local/state/conductor/heavy.lock env EDITOR_BENCH=full swift test -c release -j 4 --filter EditorBenchmarks > .build/editor.log
    python3 docs/night/report.py .build/editor.log

Use EDITOR_BENCH=smoke for a single small round. Each full round constructs fresh buffers outside timing, in fixed order. NSTextView is detached, with no display or event loop. Sizes are decimal UTF-8 bytes rounded down to whole line pairs. The repeating line includes an emoji, a decomposed accent and CRLF. Each position gets 16 advancing inserts and untimed cleanup. Paste and delete use 1.2 MB. Queries repeat at one hot midpoint, substring covers 23 UTF-16 units. Group and history use TransferableUndoable on 10 KB. Each round includes an empty timer control. Compare per-call medians with the full min–max spread and raw rounds, including first-use costs. Treat noisy differences as inconclusive.

Two attempts assumed XCTest output and buffered print used separable streams. Both logs split the fourth round at the test completion message even with separate stderr. Emit complete rows directly and reject incomplete, duplicate and incorrect results.

## Baseline

[Five rounds](baseline.csv), arm64 macOS 27.2, Swift 6.4.4 release. Debug and release gates passed. To reproduce the negative controls, pipe grep '^BENCH' output through sed '1d', sed '1p' or sed '1s/,0$/,1/' and pass /dev/stdin to report.py. All three failed as required. 50 MB word medians were 5.67 ms (view), 12.56 µs (rope), 5.88 µs (mutable). First candidate after resilience is the view's default full-content conversion.

## Resilience

Run the locked release suite with EDITOR_MEMORY=1. EditorResilienceTests uses seeds 28, 20261228 and 3735928559, a plain token array, exact UTF-16 snapshots, range, cursor and selection checks after each edit and replay. Across three bases 4,608 edits + 4,608 undos + 4,608 redos passed. The existing independent TextRopeStressTests seed 0xDEF007 checks tree structure every step for another 2,000 operations. A real AppKit change delegate appended during notification and both edits undid separately. Six fresh 10,000-group rope histories after undo and release gave process RSS bytes 128450560, 128614400, 128614400, 128794624, 128794624, 128794624. Allocator retention and unrelated test state are included. This short plateau cannot exclude leaks. Next probe rejected edits, partial Unicode ranges and throwing groups.

DEF-019 reproduced and fixed after 14 failed assertions. Next investigate partial UTF-16 ranges.

DEF-020 covers invalid reads and deletes, including NSNotFound and an overflowing end. Both single-unit reads of the split emoji must return the entire emoji on all three bases. Next profile view word lookup.

DEF-021 fixed partial-cluster inverses. The slow fallback can copy a whole non-rope String for a partial cluster. Split-surrogate mutation policy remains a separate question because Swift String cannot store isolated halves.
