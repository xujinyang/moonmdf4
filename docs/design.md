# Design and resource model

## From a byte source to a catalog

`index(file_size, read, cap=limits())` takes an `Int64` length and a synchronous
`Reader`: `(Int64, Int) -> Bytes raise @bin.MdfError`. The caller owns the source
and must provide stable bytes from the same file generation. For bytes already in
memory use `memory(bytes)`. For a browser, a host can handle a missing metadata span
by reporting a reader error, filling a bounded cache asynchronously, then retrying
the index. The library never performs HTTP or filesystem calls. Repeated retries cost
CPU; batch and cache nearby headers. The CLI uses 16 KiB metadata pages with a
2,048-page and 64 MiB fetch ceiling. A page may include adjacent payload bytes even
though the core requests only metadata.

`binary.View` checks ranges by subtraction before slicing and tracks the base offset
and owning tag. `blocks.mbt` reads ID and the HD rooted at byte 64, then a 24-byte
common header, link table and the metadata needed for each visited block. DT and SD
bodies are not requested, DZ contributes its 24-byte descriptor, AT its fixed fields.
Lengths are checked against the declared file size before use. Lists use a local
visited set; nested CC references use an active path plus a completed-rule cache.
The parser follows the supported graph, not arbitrary unreachable or auxiliary blocks.

`Index` retains groups, channel descriptions, source/history/event/attachment fields
and a map from logical stream positions to physical segments. Names need not be
unique: `plan(..., occurrence=0)` chooses the first in traversal order. Treat the
catalog and its arrays as read-only. Byte positions and segment lengths are `Int64`;
individual buffers and counts are checked before narrowing. A sparse test relocates
a DT above 4 GiB and reads two bytes from its last row without allocating the gap.

## Two decode paths

1. **Full decode.** `parse(bytes)` combines indexing and `Index::decode(read)`.
   For each DG, join DT or inflated DZ segments in logical order. Dispatch by record
   ID, check each CG cycle count and decode the channel's field. A VLSD field is an
   offset to a four-byte length and contents in the logical SD stream. A validity
   bit is relative to the invalidation area after the record's data bytes. Keep invalid
   samples rather than silently dropping them. Returned series follow DG / CG / CN order.
2. **Sparse decode.** For sorted records, `plan(name, start~, count~)` projects
   `[start, start+count)` into `row * stride + field_offset` plus any needed validity
   byte. Binary search maps spans across logical segment boundaries. DT contributes
   exact bytes, DZ a complete zlib member; deduplicate compressed requests, sort by
   file offset and merge touching or overlapping intervals. No speculative gap reads.
   `plan.ranges()` returns a copy. Feed exactly one `Bytes` per interval to
   `plan.decode(parts)` in order, or call `plan.read(read)`. The decoder checks
   cardinality and lengths, expands a touched member once and reassembles split fields.
   The host is responsible for matching offsets when equal-length replies are reordered.

`time_plan(name, from~, until~, read)` makes two lower-bound searches on the group's
physical time master, caching repeated requests and inflated members. It assumes
monotone times; it does not scan the whole master to prove that precondition.
Invalid or non-finite probes fail. The returned plan covers only the requested
channel; time probes are additional reads. Index windows require no such probes.

## Budgets and errors

| Default `Limits` field | Value | Meaning |
|---|---:|---|
| `blocks` | 65,536 | Block visits, including repeated links |
| `hops` | 8,192 | Nodes per list, also cycle checked |
| `channels` | 8,192 | Total CNs |
| `records` | 100,000,000 | Sum of declared cycles, including sparse catalogs |
| `metadata` | 16 MiB | Cumulative requested metadata bytes |
| `output` | 64 MiB | Aggregate logical payload on full decode; also variable-value content and window budgets |
| `samples` | 2,000,000 | Materialized scalar samples |

Additional guards include 2 MiB per metadata body, 32 CC levels, 16,384 expanded
rule nodes, 262,144 rows and 524,288 pre-merge spans per sparse window. Each DZ
declaration is checked even before a window touches it. An explicit configuration
can raise metadata/output to 256 MiB and samples to 16 million. These are separate
work limits, **not** a peak RSS guarantee: input, joins, transposition, values and host
buffers can coexist. Use smaller budgets for a constrained browser or untrusted source.

The public typed error is `@bin.MdfError`, constructor `Fault(offset, block, reason)`.
Offsets specify file or block positions where available. For decoded logical record
streams the offset is based on the first segment plus the logical position, not a
reverse mapping to a particular compressed bit. `*` denotes a polymorphic link
before its tag is known. The CLI serializes these fields instead of catching and
continuing with partial output. Library consumers choose their own error policy.

## Codecs and writing

`compress` uses a low-bit reservoir and canonical length counts, not a library FFI.
It checks tree shape, end symbols, stored length complements, backward match history,
window, exact output length, exhaustion and Adler-32. Overlapping matches copy forward.
Transpose uses the quotient for complete rows and preserves a partial tail verbatim.
`conversion` validates the shape of the parameter arrays once. Integer identity uses
64-bit values, not a JSON or floating-point intermediary. Numeric scaling uses Double.

`writer.write` checks value types, widths, lengths and finite nondecreasing times,
builds child blocks before parents, aligns starts to eight bytes and prepends ID/HD.
It emits one DG/CG pair per independent time axis. `Linear(gain, bias)` becomes
`[bias, gain]` on disk; `Table([raw0, phys0, ...], interpolate)` requires increasing
raw knots. Compression mode determines DT, DZ type 0 or DZ type 1, each DZ carrying
an independent zlib stream. The writer is in-memory and bounded, not an append logger.
