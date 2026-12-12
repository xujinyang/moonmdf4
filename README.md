# MoonMDF4

[中文](README_ZH.md) · [Executable examples](README.mbt.md) · [Format profile](docs/conformance.md) · [Design](docs/design.md) · [Benchmarks](docs/benchmarks.md)

Read a battery voltage trace without first copying its entire log into a browser.
MoonMDF4 indexes **row-oriented ASAM MDF 4.10 / 4.20** measurements, decodes raw and
physical samples and writes a numeric MDF 4.10 subset. The portable library uses pure
MoonBit and standard core packages: no custom C/JS FFI, Python, external zlib or
network I/O. It takes bytes or a caller-owned range reader.

**Non-goals:** MDF 2/3, a Type 3 algebra evaluator, CAN/LIN DBC unpacking, encrypted
attachment handling and GUI plotting. This is not a full MDF validator or a claim of ASAM
certification. In particular, 4.20 column storage and remote masters are out of scope.

| Component | Native | Wasm-GC | JS |
|---|---:|---:|---:|
| Reader, CC, zlib/DEFLATE, range planner, writer | 370/370 | 370/370 | 370/370 |
| `mdf4-inspect` filesystem CLI | yes | no | no |
| Python oracle | offline subprocess test of Native only | — | — |

The three counts are the **same tests** run on three targets, not 1,110 distinct cases.
The total includes three executable Markdown examples. `xujinyang/moonmdf4` is a local
source checkout, **not** yet a published registry package.

## Try it locally

Use the MoonBit toolchain (tested with `moon 0.1.20261207`), GCC for Native and
Node 22 installed at `~/.local/bin/node` for JS. From the repository root:

```sh
export PATH="$HOME/.local/bin:$HOME/.moon/bin:$PATH"
scripts/build-cli.sh
cli=_build/bin/mdf4-inspect
mkdir -p .oracle
file=.oracle/demo.mf4
"$cli" write-demo "$file" 12 transpose
"$cli" inspect "$file"
"$cli" validate "$file"
"$cli" dump-channel "$file" sensor_0_1 --format csv
"$cli" range-plan "$file" sensor_0_1 --start 2 --count 3
"$cli" dump-window "$file" sensor_0_1 --start 2 --count 3
```

`write-demo OUT` defaults to seed 0, `dt`; the optional pair is `SEED dt|dz|transpose`.
The command writes the named output, replacing existing content. `dump-channel` also
accepts `--format json` (default). `read-all` emits the machine-readable oracle view.
`inspect` and the window commands page metadata; full validation and channel dumps
read a local file up to 128 MiB. A malformed measurement produces a JSON `MdfError`
with block and offset and exits 1. Usage and filesystem failures exit 2.

## Library entry points

Import the root package as `@moonmdf4` and `xujinyang/moonmdf4/writer` as `@writer`.
For a small `Bytes` value use `@moonmdf4.parse(bytes)`. For random access:

```moonbit
let meta = @moonmdf4.index(file_size, read)
let plan = meta.plan("pack_voltage", start=1200, count=64)
let parts = plan.ranges().map(part => read(part.offset, part.length))
let samples = plan.decode(parts)
```

`file_size` and byte offsets are `Int64`. `read` must return precisely the requested
bytes. The host can fetch parts asynchronously, then supply them in request order.
Sorted fixed records need only the selected field and validity bytes in DT; touching
a DZ requires the entire compressed member. `time_plan` accepts a half-open physical
time interval and probes a monotone time master. Interleaved groups and SD-backed
VLSD use full decode, not an approximate sparse plan. See [the tested writer and
reader example](README.mbt.md) and [limits](docs/design.md).

The writer accepts multiple time axes, numeric LE/BE columns, linear and table CC,
and emits FH and SI. DZ uses **stored DEFLATE blocks** with zlib framing: valid for
interchange, not designed to shrink data. The decoder also handles fixed and dynamic
Huffman streams. `Sample` preserves `raw`, `physical` and `invalid` separately.

## Evidence and reproduction

```sh
scripts/verify.sh
moon bench --target native --release
python3 scripts/loc.py
python3 scripts/check_package.py
# Use a separate environment with asammdf==8.8.35 and NumPy installed:
../.venv-oracles/bin/python scripts/diff_oracle.py
```

- Local offline oracle run, **exit 0**: 92 files read, 2,132 channels / 115,207
  samples; 24 emitted files, 288 channels / 8,640 samples read back; 71 malformed
  files rejected with structured errors. 84 sparse windows matched full decode.
  Maximum observed absolute numeric error: 0 in both directions. No skipped cases,
  exception suppression or expected failures. Synthetic data, not a vendor corpus.
- Native release baseline: **176.50 MB/s** DT payload parsing, **230.82 MB/s** dynamic
  DZ inflation plus inverse transpose, **86.43 million** linear conversions/s. See
  [workloads and variance](docs/benchmarks.md), not a disk or network rate.
- Physical `.mbt` lines: **2,363 portable core**, 286 Native CLI, 2,261 tests (1,882
  generated golden cases' lines), 42 benchmark. Markdown examples and Python tools
  are not counted as core. `scripts/loc.py` reports the breakdown from Git.
- The package audit compares `moon package --list`, actual ZIP names, CRCs and file
  contents with an explicit allowlist. Scripts, tests, synthetic files, logs and build
  output stay out. CI is configured; the numbers here are from local WSL2 runs.

Apache-2.0. See [LICENSE](LICENSE), [third-party boundaries](THIRD_PARTY_NOTICES.md)
and [changes](CHANGELOG.md). Contributions should add a minimal reproducible test;
do not submit private measurement logs.
