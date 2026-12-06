#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)

DATA_CHECK=0
if [ "${1:-}" = "--data-check" ]; then
  DATA_CHECK=1
  shift
fi

HOST="${1:-y0usaf-desktop}"
OUT="${2:-$REPO_ROOT/luinos/$HOST}"
LUINC_BIN="${LUINC_BIN:-/luin/profiles/system/bin/luinc}"
if [ ! -x "$LUINC_BIN" ]; then
  LUINC_BIN=$(command -v luinc 2>/dev/null || echo /luin/pkgs/gbwvdxfyf8n08s86hmqxs63szbkbbmff-luinc-0.2.0/bin/luinc)
fi
LUIN_LIB="${LUIN_LIB:-/run/user/1001/agent/luin-overnight/lib}"

SRC="$SCRIPT_DIR/hosts/$HOST.luin"
if [ ! -f "$SRC" ]; then
  echo "build.sh: unknown host '$HOST' (missing $SRC)" >&2
  exit 2
fi

ARCH=$(sed -n 's/^;[; ]*ARCH:[[:space:]]*\([A-Za-z0-9_]*\).*/\1/p' "$SRC" | head -n 1)
ARCH="${ARCH:-x86_64}"

if [ "$ARCH" != "x86_64" ]; then
  if [ "$DATA_CHECK" -eq 0 ]; then
    echo "build.sh: cannot build '$HOST' (arch=$ARCH): luinc has no $ARCH backend yet" >&2
    exit 1
  fi
  echo "build.sh: --data-check expanding '$HOST' (arch=$ARCH) with x86_64 backend for plan/etc/home inspection only" >&2
fi

export LUIN_LIB
exec "$LUINC_BIN" build "$SRC" -o "$OUT"
