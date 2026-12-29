"""Convert the character benchmark log to nanoseconds per action or pair."""
import csv
import statistics
import sys

samples = {}
with open(sys.argv[1]) as log:
    for row in csv.reader(line for line in log if line.startswith("CHAR,")):
        _, trial, buffer, size, action, ns = row
        key = (buffer, int(size), action, int(trial))
        if key in samples:
            raise ValueError(key)
        samples[key] = round(float(ns), 2)
out = csv.writer(sys.stdout, lineterminator="\n")
out.writerow("buffer bytes case median_ns min_ns max_ns r1 r2 r3 r4 r5".split())
for buffer in ["MutableStringBuffer", "RopeBuffer"]:
    for size in [10000, 1000000, 50000000]:
        for action in ["query", "move", "edit"]:
            values = [samples.pop((buffer, size, action, i)) for i in range(1, 6)]
            out.writerow([buffer, size, action, statistics.median(values), min(values), max(values), *values])
if samples:
    raise ValueError("unexpected rows")
