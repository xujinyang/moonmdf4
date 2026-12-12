# Native microbenchmarks

Run `moon bench --target native --release` from the checkout. The measured source
is `verification/throughput_bench_test.mbt`; `bench.keep` consumes results. File generation,
hex decoding and rule construction are outside the timed closures. No external
oracle, network, JSON export or disk access is timed.

Host: WSL2 Ubuntu 24.04.5, x86-64, Intel Core i5-12600KF (16 logical CPUs visible),
Linux 6.18.58.1-microsoft-standard-WSL2, GCC 13.3.0, `moon 0.1.20261207`,
`moonc v1.0.0-rc2+ca74ebe6d`. Local release run, three passing benchmarks:

| Timed workload | Mean ± σ (µs) | Min … max (µs) | Batches × runs | Rate |
|---|---:|---:|---:|---:|
| Parse DT, 65,536 record bytes | 371.31 ± 3.39 | 367.30 … 377.74 | 10 × 271 | 176.50 MB/s |
| Inflate + inverse transpose, 65,536 output bytes | 283.93 ± 2.94 | 279.40 … 287.47 | 10 × 350 | 230.82 MB/s |
| 65,536 linear CC evaluations | 758.25 ± 13.20 | 746.93 … 784.11 | 10 × 132 | 86.43 M values/s |

The denominator is the mean in microseconds; `65536 / mean_us` gives decimal MB/s
or millions of values/s. DT includes metadata parsing, 4,096 rows of two f64
channels (time and speed) and sample materialization, counting only data payload
bytes. DZ uses a synthetic **164-byte** dynamic-Huffman zlib member (0…15 repeated
4,096 times) followed by 16-column reconstruction, not the writer's stored stream.
This unusually compressible workload does not characterize arbitrary sensor data.
CC applies gain 0.125 and bias −4 and accumulates the returned values. It includes
value construction and dispatch; it is not an isolated floating-point instruction rate.

An earlier run on the same host measured 371.57, 289.11 and 755.89 µs respectively.
Scheduling, compiler changes and input distributions matter. Neither run measures
JS, Wasm-GC, UI response time, peak memory or end-to-end file transfer.
