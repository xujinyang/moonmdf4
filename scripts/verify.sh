#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.local/bin:$HOME/.moon/bin:$PATH"
test "$(command -v node)" = "$HOME/.local/bin/node"
"$HOME/.local/bin/node" --version | grep '^v22\.'
moon version --all
moon fmt --check
moon check --target all --deny-warn
for target in native wasm-gc js; do
  moon test --target "$target" --deny-warn
done
scripts/build-cli.sh
mkdir -p .oracle
cli=_build/bin/mdf4-inspect
"$cli" write-demo .oracle/smoke.mf4
"$cli" inspect .oracle/smoke.mf4
"$cli" validate .oracle/smoke.mf4
"$cli" dump-channel .oracle/smoke.mf4 sensor_0_1 --format json
"$cli" dump-channel .oracle/smoke.mf4 sensor_0_1 --format csv
"$cli" range-plan .oracle/smoke.mf4 sensor_0_1 --start 2 --count 3
"$cli" dump-window .oracle/smoke.mf4 sensor_0_1 --start 2 --count 3
python3 scripts/check_package.py
