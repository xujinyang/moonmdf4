# Third-party notices and reference boundaries

## File format

ASAM MDF (Measurement Data Format) is a standard of ASAM e.V. The reference targets
are the **ASAM MDF 4.1.0 and 4.2.0 Base Standard** format families, identified on
disk as 4.10 and 4.20. See the [ASAM MDF catalogue](https://www.asam.net/standards/detail/mdf/).
The identifiers, field interpretations and conversion names here describe interoperability.
This project implements a subset, independently, based on format information, generated
files and observed behavior. It does not redistribute the standard, its diagrams, ASAM
test suites or vendor logs. The project's Apache-2.0 license does not license ASAM
documents, marks or example files. No certification, endorsement or complete normative
review is claimed. Obtain any required normative documents and their terms from ASAM.

## Offline validation only

- [asammdf](https://github.com/danielhrisca/asammdf), version **8.8.35**, is a separate
  Python oracle (GNU **LGPL-3.0** or later, `LGPL-3.0-or-later`, upstream metadata
  `LGPLv3+`). Its API, block fields and conversion behavior informed interoperability
  tests. `scripts/diff_oracle.py` imports it only in the offline test environment and
  starts the independently built Native CLI as a subprocess. **Neither the library nor
  CLI imports, links, embeds or invokes asammdf.** No upstream source, binaries or
  upstream fixtures are bundled. Users of the optional test environment obtain
  asammdf and its dependencies under their own licenses.
- NumPy is used only for offline signal generation and numeric checks. Python's zlib
  generates deterministic comparison vectors; neither it nor libz is a codec dependency.
  The checked-in test vectors contain synthetic inputs and outputs, not upstream code.
- DEFLATE and zlib behavior was implemented in MoonBit with reference to the wire
  formats in [RFC 1951](https://www.rfc-editor.org/rfc/rfc1951) and
  [RFC 1950](https://www.rfc-editor.org/rfc/rfc1950). No RFC text is bundled.

## Runtime

Only the MoonBit toolchain's standard `moonbitlang/core` packages are imported. The
Native CLI uses core's async filesystem and environment APIs; the codec itself takes
bytes or a caller-owned reader. No third-party C/JS bindings, network clients or
custom native stubs are shipped. See the MoonBit distribution for its own notices.
