#!/usr/bin/env bash
# Auto-discovered by test-verified-all.sh: inventory regression for #805.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
bash -n scripts/check-workflow-fpc-budget.sh
bash -n scripts/test-fpc-budget-annotations.sh
bash scripts/test-fpc-budget-annotations.sh
