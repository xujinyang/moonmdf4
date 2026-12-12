#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
moon build --target native --release --deny-warn
install -Dm755 _build/native/release/build/cmd/mdf4_inspect/mdf4_inspect.exe _build/bin/mdf4-inspect
