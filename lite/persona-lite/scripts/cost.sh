#!/bin/bash
# cost.sh <dir> — the total cost in USD of every model call whose transcript is under <dir>
set -u
[ "$#" -eq 1 ] || { echo "usage: cost.sh <dir>" >&2; exit 2; }
find "$1" -name '*.jsonl' -exec jq -r 'select(.type == "result") | .total_cost_usd // 0' {} + |
  awk '{s += $1} END {printf "%.4f\n", s}'
