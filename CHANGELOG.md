# Changelog

## 0.1.0 — Unreleased

- Read the bounded MDF 4.10 / 4.20 row-oriented subset, including record IDs,
  invalidation flags, SD-backed VLSD, event/history/source/attachment metadata.
- Decode zlib, stored/fixed/dynamic DEFLATE and both supported DZ representations.
- Evaluate identity and ten conversion kinds, preserving formula text without execution.
- Plan sorted-channel windows by sample index or monotone time master; decode from parts.
- Write 4.10 numeric groups with time, FH, SI, DT, zlib DZ, linear or table conversions.
- Add Native inspection and export commands, portable tests, offline bidirectional
  comparisons, benchmarks and a package allowlist audit. No registry release yet.
