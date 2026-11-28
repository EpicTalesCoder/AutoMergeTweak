#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
TMP_BIN="/tmp/am_board_qa_runner"

clang -Wall -Wextra -Wgnu-folding-constant -Wvla -Werror -fobjc-arc -fblocks \
  -I"$REPO_ROOT/Sources" \
  "$SCRIPT_DIR/test_board_qa.m" \
  "$REPO_ROOT/Sources/AMBoardAnalyzer.m" \
  -framework Foundation -framework CoreGraphics \
  -o "$TMP_BIN"

"$TMP_BIN"
rm -f "$TMP_BIN"
