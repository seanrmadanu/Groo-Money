#!/bin/bash
set -euo pipefail

app_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
perf_output="${TENDER_PERF_OUTPUT:-$app_root/build/performance-latest}"
mkdir -p "$perf_output"

swiftc -O -whole-module-optimization \
  -module-cache-path "${TMPDIR:-/private/tmp}/tender-performance-modulecache" \
  "$app_root"/Tender/Core/*.swift "$app_root/Benchmarks/main.swift" \
  -o "$perf_output/tender-core-benchmarks" > "$perf_output/swift-build.log" 2>&1

/usr/bin/time -p "$perf_output/tender-core-benchmarks" \
  > "$perf_output/swift-results.jsonl" 2> "$perf_output/swift-resources.txt"
/usr/bin/time -p node --expose-gc "$app_root/backend/benchmarks/performance.mjs" \
  > "$perf_output/backend-results.jsonl" 2> "$perf_output/backend-resources.txt"

python3 - "$perf_output" <<'PY'
import json
from pathlib import Path
import sys

root = Path(sys.argv[1])
rows = []
for name in ['swift-results.jsonl', 'backend-results.jsonl']:
    for line in (root / name).read_text().splitlines():
        item = json.loads(line)
        if 'median_ms' in item:
            rows.append(item)
report = ['# Local synthetic performance baseline', '',
          'Release Swift and Node timings from this host. One warmup, repeated samples, setup excluded, correctness assertions enabled.', '',
          'With seven samples, nearest-rank p95 is the slowest measured sample; it is not a robust production latency estimate.', '',
          '| Runtime | Operation | Records | Fixture bytes | Median ms | p95 ms |',
          '| --- | --- | ---: | ---: | ---: | ---: |']
for row in rows:
    report.append(f"| {row['runtime']} | {row['operation']} | {row['records']:,} | {row['fixture_bytes']:,} | {row['median_ms']:.3f} | {row['p95_ms']:.3f} |")
(root / 'performance-results.md').write_text('\n'.join(report) + '\n')
print(f'Measured {len(rows)} benchmark cases. Results: {root / "performance-results.md"}')
PY
