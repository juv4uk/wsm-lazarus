#!/usr/bin/env bash
# Матеріалізувати точний WSM Desktop action-model pin для SENS workbench.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

readonly SUBMODULE="external/wsm-desktop"
readonly EXPECTED_COMMIT="008b7ac08cb424637219df898226f84ecea825a9"
readonly EXPECTED_ACTION_BLOB="23e6bab9c80738e500bb901a8cf97156838ee704"
readonly EXPECTED_URL="https://github.com/juv4uk/wsm-desktop.git"

fail() {
  echo "SENS-GLOBAL-ACTIONS-SYNC-FAIL $*" >&2
  exit 1
}

grep -Fq "path = $SUBMODULE" .gitmodules ||
  fail "у .gitmodules немає $SUBMODULE"
grep -Fq "url = $EXPECTED_URL" .gitmodules ||
  fail "URL $SUBMODULE змінився без перегляду provenance"

read -r mode type pin path < <(git ls-tree HEAD "$SUBMODULE")
[[ "$mode" == "160000" && "$type" == "commit" && "$path" == "$SUBMODULE" ]] ||
  fail "відсутній точний gitlink для $SUBMODULE"
[[ "$pin" == "$EXPECTED_COMMIT" ]] ||
  fail "gitlink pin=$pin, очікувався $EXPECTED_COMMIT"

timeout 300s git submodule update --init --depth 1 -- "$SUBMODULE"

actual=$(git -C "$SUBMODULE" rev-parse HEAD)
[[ "$actual" == "$EXPECTED_COMMIT" ]] ||
  fail "checkout=$actual, очікувався $EXPECTED_COMMIT"

action_blob=$(git -C "$SUBMODULE" rev-parse HEAD:ui/src/vy_actions.pas)
[[ "$action_blob" == "$EXPECTED_ACTION_BLOB" ]] ||
  fail "vy_actions.pas blob=$action_blob, очікувався $EXPECTED_ACTION_BLOB"

test -s "$SUBMODULE/ui/src/vy_actions.pas" ||
  fail "відсутній ui/src/vy_actions.pas"
grep -Fq "SPDX-License-Identifier: LicenseRef-VOLNOSTI" \
  "$SUBMODULE/ui/src/vy_actions.pas" ||
  fail "втрачено upstream SPDX provenance"

echo "SENS-GLOBAL-ACTIONS-SYNC-OK commit=$actual blob=$action_blob source=$SUBMODULE/ui/src/vy_actions.pas"
