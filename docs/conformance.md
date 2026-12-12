# Interoperability profile and evidence

This is an implementation profile, not a normative copy of the ASAM standard or a
certification report. See [reference boundaries](../THIRD_PARTY_NOTICES.md).

## Supported subset

| Area | Implemented | Boundary |
|---|---|---|
| ID, HD, DG, CG, CN | Finalized 4.10 / 4.20 identifiers, ordinary row records, one or multiple groups, 1/2/4/8-byte record IDs, masters and invalidation bits | No MDF 2/3, unfinalized repair, virtual/composed channels, remote masters, LD/DV/DI column layouts or VLSD CGs |
| DT, SD, HL, DL, DZ | Plain and listed payloads, SD offsets, equal-length and explicit contiguous offsets, zlib type 0 or transposed type 1 | No preset dictionary, alternative compression algorithm or encrypted payload support |
| Values | LE/BE unsigned and signed 1–64 bits, f32/f64, Latin-1, UTF-8, UTF-16LE/BE, byte arrays | Exact raw integers. Strings stop at NUL; blobs preserve bytes. No bus/DBC or complex data interpretation |
| TX, MD, FH, SI, EV, AT | Text/XML as strings, history timestamps and comments, source name/path/type, event names and synchronization, attachment name/MIME, lengths, flags, stored MD5 and offset | No XML schema checks, attachment extraction, digest verification or event-scope reconstruction |
| Random access | Sorted, fixed channels by sample index or monotone time master | No guessing interleaved record locations or VLSD lengths from headers |
| Writer | 4.10 numeric LE/BE 8/16/32/64-bit integers and 32/64-bit floats, time master, FH, SI, multiple DG/CG pairs, DT or stored-DEFLATE DZ, CC 1/4/5 | Not a lossless editor; no VLSD, attachment, invalidation, interleaved or metadata-preserving output |

`validate` indexes and attempts full decode under the selected profile. It is not a
whole-file linter for every auxiliary link. Unsupported fields may be rejected or, for
uninterpreted ancillary metadata, left unvisited. `inspect` does not verify compressed
data. The CLI encodes blobs as `{ "hex": "..." }` and non-finite floats as strings;
JSON integer tokens are exact, but consumers using only binary64 should parse 64-bit
tokens with a lossless parser.

## Conversion contract

Identity plus **ten non-identity** kinds. `@cc.rule` accepts wire-order numeric
parameters, `refs` (`Literal` or `Nested`) and separate unsigned 64-bit `masks`.

| Type | Operation | Defined behavior |
|---:|---|---|
| 0 | Identity | Preserve signedness, strings and bytes |
| 1 | Linear | `b + a*x` |
| 2 | Rational | `(P1*x²+P2*x+P3)/(P4*x²+P5*x+P6)`; zero denominator is an error |
| 3 | Formula metadata only | `formula()` returns the text; evaluation raises `MdfError` |
| 4 / 5 | Numeric knots | Clamp endpoints; interpolate / choose nearest, ties go to lower knot |
| 6 | Range to number | Triples plus default; integer upper bound inclusive, float upper bound exclusive |
| 7 / 8 | Value / range to text | Selected reference or default; may invoke nested CC on original input |
| 9 / 10 | Text to number / text | Exact decoded text keys and default |
| 11 | Masked field labels | Nested rules receive `raw & mask`; direct labels on set bits, optional nested `name=` prefix, `\u007c` separator |

The numeric engine converts non-identity operands to Double, except for bit masks.
Do not assume adjacent integers above 2⁵³ stay distinct after numeric conversion.
The oracle matrix uses floating input for Type 6 and nested references for Type 11.
In independent probes, asammdf 8.8.35 did not follow this implementation's Type 6
integer upper-bound behavior and emitted direct Type 11 literal labels even on zero
bits. The portable tests exercise the local policy. **The reported agreement is for
the measured matrix, not those distinct semantics or every possible CC combination.**

## Offline differential run

Requirements: Python 3.12 (tested 3.12.3), `asammdf==8.8.35`, NumPy (tested 2.5.5),
MoonBit and a native compiler. No downloaded data is required. From the repository:

```bash
export PATH="$HOME/.local/bin:$HOME/.moon/bin:$PATH"
mkdir -p .oracle
set -o pipefail
../.venv-oracles/bin/python scripts/diff_oracle.py 2>&1 | tee .oracle/diff.log
status=${PIPESTATUS[0]}
printf 'diff_oracle.py exit=%s\n' "$status"
exit "$status"
```

The Python process checks the exact oracle version, builds Native release, requires
the expected child exit and empty CLI stderr, and fails on oracle error logs,
timeouts, unequal sequence lengths or mismatches. It does not ignore invalid rows:
`ignore_invalidation_bits=True` obtains unfiltered values **and** flags for comparison.
It compares raw and physical arrays against separate `MDF.get` calls. Integers,
decoded strings, byte arrays and flags are exact; finite floating checks have absolute
tolerance 1e-6 and zero relative tolerance. All generated files stay in `.oracle/`.

| Direction | Actual result (exit 0) |
|---|---|
| Read | 92 files: 50 v4.10, 42 v4.20; 2,132 channels; 115,207 rows of channel values; 677 invalid flags |
| Data storage | 36 DT, 28 DZ type 0, 28 DZ type 1 by first data member; 42 DL and 28 HL overlap those categories |
| CC | 1,292 identity channels; 84 for each of 1, 2, 4–11 |
| Sparse | 84 additional 24-row windows, 2,016 samples, compared with already cross-checked full results |
| Write | 24 files: 8 DT, 8 DZ type 0, 8 DZ type 1; two groups each, 288 channels / 8,640 values |
| Negative | 71 distinct files: 17 truncations, 12 signatures, 7 cycles, 24 field/size errors, 6 zlib corruptions, 4 list errors, 1 unknown record ID |

Maximum absolute numeric errors observed: read 0, write 0. No skipped files. Each
negative must produce exit 1 plus a JSON `MdfError` with nonnegative offset, block and
reason. An unexpected success, crash or ordinary CLI usage error is a test failure.

The 84 mixed files use seeded arrays spanning u/i8, u/i16, u/i32, u/i64, f32 and f64,
both byte orders, extremes, CC, fixed and SD-backed bytes, UTF-8, events, attachments
and history. The harness amends emitted block fields for non-aligned bits, binary SD
and TTAB/TRANS references. Eight more files are assembled from two asammdf groups
by interleaving their records with explicit IDs. **Both readers reopen the same final
bytes**; these layouts are not claimed to come unmodified from `MDF.append`.
The reverse direction checks block modes, acquisition source, time, units, types,
raw arrays and physical values against independent NumPy expectations. No reference
JSON is generated by the decoder under test. No official or proprietary test data
is included. These finite cases do not prove safety for every input.

## Portable and release gates

`scripts/verify.sh` runs format, all-target check, Native/Wasm-GC/JS tests, CLI smoke
and package audit. `scripts/vectors.py` prints the golden cases: 128 independent
integer extractions, 64 zlib streams, 120 writer/reader combinations and 44 conversion
cases. They are checked in as four `verification/golden_*_test.mbt` files so tests need no Python.
The other tests include malformed data, limits, Unicode, sparse reads and executable
documentation. Run `moon test --target native --package username/moonmdf4 --file README.mbt.md --deny-warn`
for the three documentation tests. CI configuration is not evidence of a hosted run.

`scripts/check_package.py` requires exact agreement of an explicit 29-file allowlist,
the Moon list and the newly built ZIP, and compares each entry to disk. It also checks
all targets and runs the Native documentation tests in a fresh extracted copy. A warning
about the missing repository URL is expected until the owner sets the actual URL.
Do not replace it with a fictitious address.
