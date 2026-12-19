#!/usr/bin/env bash
# Runs every test file. Usage: bash tests/run.sh
set -uo pipefail
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
status=0
for t in "$dir"/*.test.sh; do
  printf '== %s\n' "${t#"$dir"/}"
  bash "$t" || status=1
done
exit "$status"
