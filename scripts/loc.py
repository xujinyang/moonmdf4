"""Count tracked physical lines, with mutually exclusive source/test/benchmark buckets."""

import subprocess
from collections import Counter
from pathlib import Path


root = Path(__file__).resolve().parents[1]
lines = Counter()
nonblank = Counter()
paths = subprocess.check_output(['git', 'ls-files', '-z'], cwd=root).decode().split('\0')
for path in paths:
    if path.endswith('_bench_test.mbt'):
        bucket = 'benchmark'
    elif path.endswith(('_test.mbt', '_wbtest.mbt')):
        bucket = 'golden tests' if Path(path).name.startswith('golden_') else 'other tests'
    elif path.endswith('.mbt'):
        bucket = 'native CLI' if path.startswith('cmd/') else 'portable core'
    elif path.endswith('.py'):
        bucket = 'Python tools'
    elif path.endswith('.sh'):
        bucket = 'shell tools'
    else:
        continue
    contents = (root / path).read_text().splitlines()
    lines[bucket] += len(contents)
    nonblank[bucket] += sum(bool(line.strip()) and not line.lstrip().startswith('///|') for line in contents)
for bucket in sorted(lines):
    print(f'{bucket:16} {lines[bucket]:5} physical, {nonblank[bucket]:5} nonblank excluding block separators')
