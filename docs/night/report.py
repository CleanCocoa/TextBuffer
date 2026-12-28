"""Summarize complete EditorBenchmarks logs. All durations in ns per operation."""
import csv
import statistics
import sys


def summarize(lines):
    rows = {}
    for line in lines:
        if not line.startswith("BENCH,"):
            continue
        _, r, buf, size, case, count, elapsed, check = line.strip().split(",")
        key = buf, int(size), case, int(r)
        if key in rows:
            raise ValueError(f"duplicate {key}")
        rows[key] = int(count), int(elapsed), int(check)
    result = []
    for buf in ["MutableStringBuffer", "RopeBuffer", "NSTextViewBuffer"]:
        for size in [10000, 1000000, 50000000]:
            reads = 8 if size == 50000000 else 128
            n = size // 54 * 48
            cases = dict(control=(1, 0), start=(16, n+16), middle=(16, n+16),
                         end=(16, n+16), paste=(1, n+900000), delete=(1, n),
                         line=(reads, reads*24), word=(reads, reads*5), substring=(128, 3328))
            if size == 10000:
                cases.update(group=(512, 1), undo=(2000, n), redo=(2000, n+2000))
            for case, expected in cases.items():
                samples = []
                for r in range(1, 6):
                    key = buf, size, case, r
                    count, elapsed, check = rows.pop(key)
                    if (count, check) != expected or elapsed < 0:
                        raise ValueError(f"wrong result {key}: {(count, check)} != {expected}")
                    samples.append(round(elapsed / count, 2))
                result.append([buf, size, case, statistics.median(samples),
                               min(samples), max(samples), *samples])
    if rows:
        raise ValueError("unexpected rows")
    return result


if __name__ == "__main__":
    with open(sys.argv[1]) as log:
        data = summarize(log)
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow("buffer bytes case median_ns min_ns max_ns r1 r2 r3 r4 r5".split())
    writer.writerows(data)
