#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
HOST="${1:-y0usaf-desktop}"
OUT="${2:-$REPO_ROOT/luinos/$HOST}"
LUINC_BIN="${LUINC_BIN:-/nix/store/hdlc1imcrqhxjiydw2bv4dniwqaqbl8y-luinc-0.2.0/bin/luinc}"
LUIN_LIB="${LUIN_LIB:-/run/user/1001/agent/luin-overnight/lib}"

SRC="$SCRIPT_DIR/hosts/$HOST.luin"
if [ ! -f "$SRC" ]; then
  echo "build.sh: unknown host '$HOST' (missing $SRC)" >&2
  exit 2
fi

export LUIN_LIB
exec "$LUINC_BIN" build "$SRC" -o "$OUT"
