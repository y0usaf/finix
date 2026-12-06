#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)

MODE="dry-run"
FAKE=0
TARGET="/btrfs"
ESP="/boot"
HOST="y0usaf-desktop"
LUIN_STORE_SRC="${LUIN_STORE_SRC:-/luin}"
WORLD_BIN=""
KERNEL_PATH=""
INITRD_PATH=""
LUIN_LIB="${LUIN_LIB:-/run/user/1001/agent/luin-overnight/lib}"
FINIX_LIMINE_FILE="/home/y0usaf/finix/modules/hosts/y0usaf-desktop/hardware-config.nix"

usage() {
  cat <<'EOF'
usage: luinos/install.sh [OPTIONS]
  --dry-run            print full installation plan without writing (default)
  --apply              execute writes to target subvolumes and ESP/luinos
  --fake               allow non-btrfs --target by emulating subvolumes with mkdir
  --target DIR         btrfs root mountpoint (default: /btrfs)
  --esp DIR            EFI System Partition mountpoint (default: /boot)
  --host NAME          host name under luinos/hosts/ (default: y0usaf-desktop)
  --luin-store DIR     pure /luin store root (default: /luin)
  --world-bin PATH     prebuilt world ELF (default: compiled via luinos/build.sh)
  --kernel PATH        kernel bzImage (default: <luin-store>/gcroots/kernel/bzImage)
  --initrd PATH        prebuilt stage-1 initrd (default: built with luinos-initrd)
  -h, --help           show this help
EOF
}

die() {
  printf 'install.sh: %s\n' "$1" >&2
  exit "${2:-2}"
}

file_bytes() {
  wc -c < "$1" | tr -d '[:space:]'
}

dir_bytes() {
  du -sb "$1" | awk '{print $1}'
}

human_bytes() {
  awk -v b="$1" 'BEGIN {
    if (b >= 1073741824) printf "%.2f GiB", b / 1073741824;
    else if (b >= 1048576) printf "%.2f MiB", b / 1048576;
    else if (b >= 1024) printf "%.1f KiB", b / 1024;
    else printf "%d B", b;
  }'
}

is_btrfs_fs() {
  [ -d "$1" ] || return 1
  fstype=$(stat -f -c %T "$1" 2>/dev/null || true)
  [ "$fstype" = "btrfs" ]
}

same_dir() {
  [ -d "$1" ] && [ -d "$2" ] || return 1
  id1=$(stat -Lc '%d:%i' "$1" 2>/dev/null || true)
  id2=$(stat -Lc '%d:%i' "$2" 2>/dev/null || true)
  [ -n "$id1" ] && [ "$id1" = "$id2" ]
}

has_subvol() {
  if [ "$FAKE" -eq 1 ] || ! is_btrfs_fs "$TARGET"; then
    [ -d "$1" ]
  else
    btrfs subvolume show "$1" >/dev/null 2>&1 || [ -d "$1" ]
  fi
}

ensure_subvol() {
  if has_subvol "$1"; then
    return 0
  fi
  if [ "$FAKE" -eq 1 ]; then
    mkdir -p "$1"
  else
    btrfs subvolume create "$1" >/dev/null
  fi
}

find_store_bin() {
  name=$1
  pkg_glob=$2
  if [ -x "$LUIN_STORE_SRC/profiles/system/bin/$name" ]; then
    printf '%s\n' "$LUIN_STORE_SRC/profiles/system/bin/$name"
    return 0
  fi
  found=""
  for cand in "$LUIN_STORE_SRC"/pkgs/$pkg_glob/bin/"$name"; do
    if [ -x "$cand" ]; then
      found=$cand
    fi
  done
  if [ -n "$found" ]; then
    printf '%s\n' "$found"
    return 0
  fi
  if command -v "$name" >/dev/null 2>&1; then
    command -v "$name"
    return 0
  fi
  printf ''
}

copy_so_into() {
  iroot=$1
  src_so=$2
  [ -e "$src_so" ] || return 0
  [ -e "$iroot$src_so" ] && return 0
  mkdir -p "$iroot$(dirname -- "$src_so")"
  cp -fL "$src_so" "$iroot$src_so"
  chmod 0755 "$iroot$src_so"
}

copy_bin_into() {
  iroot=$1
  bin_name=$2
  bin_path=""
  if [ -x "$LUIN_STORE_SRC/profiles/system/bin/$bin_name" ]; then
    bin_path="$LUIN_STORE_SRC/profiles/system/bin/$bin_name"
  else
    bin_path=$(command -v "$bin_name" 2>/dev/null || true)
  fi
  [ -n "$bin_path" ] && [ -r "$bin_path" ] || die "missing readable stage-1 utility: $bin_name" 1
  real_bin=$(readlink -f "$bin_path")
  cp -fL "$real_bin" "$iroot/bin/$bin_name"
  chmod 0755 "$iroot/bin/$bin_name"
  interp=""
  if command -v readelf >/dev/null 2>&1; then
    interp=$(readelf -lW "$real_bin" 2>/dev/null | awk '/Requesting program interpreter:/{gsub(/\]/,""); print $NF}')
    [ -n "$interp" ] && copy_so_into "$iroot" "$interp"
  fi
  if [ -n "$interp" ] && [ -x "$interp" ]; then
    "$interp" --list "$real_bin" 2>/dev/null | awk '/=> \//{print $3}' | while IFS= read -r so; do
      [ -n "$so" ] && copy_so_into "$iroot" "$so"
    done
  elif command -v ldd >/dev/null 2>&1; then
    ldd "$real_bin" 2>/dev/null | awk '/=> \//{print $3}' | while IFS= read -r so; do
      [ -n "$so" ] && copy_so_into "$iroot" "$so"
    done
  fi
}

build_stage1_initrd() {
  s1_conf=$1
  out_initrd=$2
  iroot="$WORK_DIR/initrd-root"
  rm -rf "$iroot"
  mkdir -p "$iroot/bin" "$iroot/sbin" "$iroot/lib" "$iroot/etc/luinos" "$iroot/etc/modprobe.d" \
    "$iroot/proc" "$iroot/sys" "$iroot/dev" "$iroot/run" "$iroot/sysroot" "$iroot/tmp"
  cp -fL "$LUINIT_STAGE1_BIN" "$iroot/init"
  chmod 0755 "$iroot/init"
  cp -fL "$s1_conf" "$iroot/etc/luinos/stage1.conf"
  chmod 0644 "$iroot/etc/luinos/stage1.conf"
  for util in btrfs blkid mount kmod; do
    copy_bin_into "$iroot" "$util"
  done
  for kapp in modprobe insmod rmmod lsmod; do
    ln -sfn kmod "$iroot/bin/$kapp"
  done
  if [ -d "$KERNEL_MODULES_DIR/lib/modules" ]; then
    kver=""
    for kd in "$KERNEL_MODULES_DIR/lib/modules"/*; do
      if [ -d "$kd" ]; then
        kver=$(basename -- "$kd")
        break
      fi
    done
    if [ -n "$kver" ] && [ -f "$KERNEL_MODULES_DIR/lib/modules/$kver/modules.dep" ]; then
      kmod_src="$KERNEL_MODULES_DIR/lib/modules/$kver"
      kmod_dst="$iroot/lib/modules/$kver"
      mkdir -p "$kmod_dst"
      for mf in modules.dep modules.dep.bin modules.alias modules.alias.bin modules.builtin modules.builtin.bin modules.softdep modules.symbols modules.symbols.bin modules.order; do
        [ -e "$kmod_src/$mf" ] && cp -fL "$kmod_src/$mf" "$kmod_dst/$mf"
      done
      mod_line=$(awk -F '\t' '$1=="mods"{for(i=2;i<=NF;i++) printf "%s ", $i}' "$s1_conf")
      for m in $mod_line; do
        pat=$(printf '%s' "$m" | sed 's/[_-]/[_-]/g')
        dep_line=$(grep -E "^[^:]*[/]${pat}\\.ko(\\.[^:]*)?:" "$kmod_src/modules.dep" | head -n 1 || true)
        [ -n "$dep_line" ] || continue
        for rel_ko in $(printf '%s' "$dep_line" | tr ':' ' '); do
          [ -f "$kmod_src/$rel_ko" ] || continue
          mkdir -p "$kmod_dst/$(dirname -- "$rel_ko")"
          cp -fL "$kmod_src/$rel_ko" "$kmod_dst/$rel_ko"
        done
      done
    fi
  fi
  "$LUINOS_INITRD_BIN" "$iroot" "$out_initrd"
}

compute_closure() {
  roots_file=$1
  out_closure=$2
  db_dir="$LUIN_STORE_SRC/db"
  LUIN_STORE_ROOT="$LUIN_STORE_SRC" "$LUIN_STORE_BIN" store-closure $(cat "$roots_file") > "$out_closure"
}

sync_pure_store() {
  src=$1
  dst=$2
  spl=$3
  closure_file=$4
  mkdir -p "$dst/profiles" "$dst/gcroots" "$dst/tmp"
  if same_dir "$src" "$dst"; then
    :
  elif [ "$FAKE" -eq 1 ]; then
    [ -e "$dst/pkgs" ] || [ -L "$dst/pkgs" ] || ln -sfn "$src/pkgs" "$dst/pkgs"
    [ -e "$dst/db" ] || [ -L "$dst/db" ] || ln -sfn "$src/db" "$dst/db"
  else
    mkdir -p "$dst/pkgs" "$dst/db"
    while IFS= read -r bn; do
      [ -n "$bn" ] || continue
      if [ ! -e "$dst/pkgs/$bn" ]; then
        cp -a --reflink=auto "$src/pkgs/$bn" "$dst/pkgs/.tmp-$bn.$$"
        mv -T "$dst/pkgs/.tmp-$bn.$$" "$dst/pkgs/$bn"
      fi
      if [ ! -f "$dst/db/$bn" ]; then
        cp -a --reflink=auto "$src/db/$bn" "$dst/db/.tmp-$bn.$$"
        mv -f "$dst/db/.tmp-$bn.$$" "$dst/db/$bn"
      fi
      if [ -f "$src/db/$bn.files" ] && [ ! -f "$dst/db/$bn.files" ]; then
        cp -a --reflink=auto "$src/db/$bn.files" "$dst/db/.tmp-$bn.files.$$"
        mv -f "$dst/db/.tmp-$bn.files.$$" "$dst/db/$bn.files"
      fi
    done < "$closure_file"
  fi
  for p in $(cut -f1 "$spl" | sort -u); do
    LUIN_STORE_ROOT="$dst" "$LUIN_STORE_BIN" profile-set "$p" $(awk -F '\t' -v p="$p" '$1==p{print $2}' "$spl") >/dev/null
  done
}

rewrite_etc_links() {
  etc_dir=$1
  old_prefix=$2
  new_prefix=$3
  find "$etc_dir" -type l | while IFS= read -r lpath; do
    tgt=$(readlink "$lpath")
    case "$tgt" in
      "$old_prefix"/*)
        ln -sfn "$new_prefix/${tgt#"$old_prefix"/}" "$lpath"
        ;;
    esac
  done
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) MODE="dry-run"; shift ;;
    --apply) MODE="apply"; shift ;;
    --fake) FAKE=1; shift ;;
    --target) [ $# -ge 2 ] || die "--target requires a directory"; TARGET=${2%/}; shift 2 ;;
    --esp) [ $# -ge 2 ] || die "--esp requires a directory"; ESP=${2%/}; shift 2 ;;
    --host) [ $# -ge 2 ] || die "--host requires a host name"; HOST=$2; shift 2 ;;
    --luin-store|--stage-store) [ $# -ge 2 ] || die "--luin-store requires a directory"; LUIN_STORE_SRC=${2%/}; shift 2 ;;
    --world-bin) [ $# -ge 2 ] || die "--world-bin requires a path"; WORLD_BIN=$2; shift 2 ;;
    --kernel) [ $# -ge 2 ] || die "--kernel requires a path"; KERNEL_PATH=$2; shift 2 ;;
    --initrd) [ $# -ge 2 ] || die "--initrd requires a path"; INITRD_PATH=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

case "$HOST" in
  ""|*/*) die "invalid host name: $HOST" ;;
esac
case "$TARGET" in
  ""|/) die "refusing unsafe target: '${TARGET:-/}'" ;;
esac
case "$ESP" in
  ""|/) die "refusing unsafe ESP path: '${ESP:-/}'" ;;
esac
[ -d "$LUIN_STORE_SRC/pkgs" ] && [ -d "$LUIN_STORE_SRC/db" ] || die "pure /luin store missing pkgs/db under: $LUIN_STORE_SRC" 1

LUINC_BIN="${LUINC_BIN:-$(find_store_bin luinc '*-luinc-*')}"
LUIN_BIN="${LUIN_BIN:-$(find_store_bin luin '*-luin-0.*')}"
LUIN_STORE_BIN="${LUIN_STORE_BIN:-$(find_store_bin luin-store '*-luin-0.*')}"
LUIN_PKGS_BIN="${LUIN_PKGS_BIN:-$(find_store_bin luin-pkgs '*-luin-pkgs')}"
LUINIT_BIN="${LUINIT_BIN:-$(find_store_bin luinit '*-luinit')}"
LUINIT_FLOOR_BIN="${LUINIT_FLOOR_BIN:-$(find_store_bin luinit-floor '*-luinit-floor')}"
LUINIT_STAGE1_BIN="${LUINIT_STAGE1_BIN:-$(find_store_bin luinit-stage1 '*-luinit-stage1')}"
LUINIT_CTL_BIN="${LUINIT_CTL_BIN:-$(find_store_bin luinit-ctl '*-luinit-ctl')}"
LUINITCTL_BIN="${LUINITCTL_BIN:-$(find_store_bin luinitctl '*-luinitctl')}"
LUIN_CTL_BIN="${LUIN_CTL_BIN:-$(find_store_bin luin-ctl '*-luin-ctl')}"
LUINOS_INITRD_BIN="${LUINOS_INITRD_BIN:-$(find_store_bin luinos-initrd '*-luinos-initrd')}"

if [ -z "${KERNEL_MODULES_DIR:-}" ]; then
  if [ -d "$LUIN_STORE_SRC/gcroots/kernel-modules/lib/modules" ]; then
    KERNEL_MODULES_DIR=$(readlink -f "$LUIN_STORE_SRC/gcroots/kernel-modules")
  else
    KERNEL_MODULES_DIR="/run/current-system/kernel-modules"
  fi
fi

for req_bin in "$LUINC_BIN" "$LUIN_STORE_BIN" "$LUINIT_BIN" "$LUINIT_FLOOR_BIN" "$LUINIT_STAGE1_BIN" "$LUINIT_CTL_BIN"; do
  [ -n "$req_bin" ] && [ -x "$req_bin" ] || die "missing required binary in $LUIN_STORE_SRC: $req_bin" 1
done

if [ -z "$KERNEL_PATH" ]; then
  if [ -r "$LUIN_STORE_SRC/gcroots/kernel/bzImage" ]; then
    KERNEL_PATH=$(readlink -f "$LUIN_STORE_SRC/gcroots/kernel/bzImage")
  elif [ -e /run/current-system/kernel ]; then
    KERNEL_PATH=$(readlink -f /run/current-system/kernel)
  else
    die "cannot locate kernel; pass --kernel PATH" 1
  fi
fi
[ -f "$KERNEL_PATH" ] || die "kernel file not found: $KERNEL_PATH" 1

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/luinos-install.XXXXXX")
trap 'rm -rf "$WORK_DIR"' EXIT

if [ -z "$WORLD_BIN" ]; then
  WORLD_BIN="$WORK_DIR/$HOST.world"
  LUINC_BIN="$LUINC_BIN" LUIN_LIB="$LUIN_LIB" "$SCRIPT_DIR/build.sh" "$HOST" "$WORLD_BIN"
fi
[ -x "$WORLD_BIN" ] || die "world binary not executable: $WORLD_BIN" 1

PLAN_STORE="$WORK_DIR/plan-store"
PLAN_HOME="$WORK_DIR/plan-home"
PLAN_ETC="$WORK_DIR/plan-etc"
mkdir -p "$PLAN_STORE" "$PLAN_HOME" "$PLAN_ETC"
"$WORLD_BIN" --apply-env "$PLAN_STORE" "$PLAN_HOME" "$PLAN_ETC" >/dev/null

STAGE1_CONF="$PLAN_ETC/luinos/stage1.conf"
KERNEL_PARAMS_FILE="$PLAN_ETC/luinos/kernel.params"
STORE_PROFILES_LIST="$PLAN_ETC/luinos/store-profiles.list"
[ -f "$STAGE1_CONF" ] || die "world did not emit /etc/luinos/stage1.conf" 1
[ -f "$KERNEL_PARAMS_FILE" ] || die "world did not emit /etc/luinos/kernel.params" 1
[ -f "$STORE_PROFILES_LIST" ] || die "world did not emit /etc/luinos/store-profiles.list" 1

ROOTS_FILE="$WORK_DIR/profile-roots.txt"
awk -F '\t' '{s=$2; sub(/^[^=]*=/,"",s); print s}' "$STORE_PROFILES_LIST" | sort -u > "$ROOTS_FILE"
MISSING_ROOTS=0
while IFS= read -r bn; do
  [ -n "$bn" ] || continue
  if [ ! -f "$LUIN_STORE_SRC/db/$bn" ] || [ ! -e "$LUIN_STORE_SRC/pkgs/$bn" ]; then
    printf 'install.sh: missing store path in %s: %s\n' "$LUIN_STORE_SRC" "$bn" >&2
    MISSING_ROOTS=$((MISSING_ROOTS + 1))
  fi
done < "$ROOTS_FILE"
[ "$MISSING_ROOTS" -eq 0 ] || die "$MISSING_ROOTS profile root(s) missing from $LUIN_STORE_SRC" 1

CLOSURE_FILE="$WORK_DIR/profile-closure.txt"
compute_closure "$ROOTS_FILE" "$CLOSURE_FILE"
ROOT_COUNT=$(wc -l < "$ROOTS_FILE" | tr -d '[:space:]')
CLOSURE_COUNT=$(wc -l < "$CLOSURE_FILE" | tr -d '[:space:]')

if [ -z "$INITRD_PATH" ]; then
  [ -x "$LUINOS_INITRD_BIN" ] || die "missing luinos-initrd binary: $LUINOS_INITRD_BIN" 1
  INITRD_PATH="$WORK_DIR/luinos-initrd.cpio"
  build_stage1_initrd "$STAGE1_CONF" "$INITRD_PATH"
fi
[ -f "$INITRD_PATH" ] || die "initrd file not found: $INITRD_PATH" 1

LUINOS_ROOT="$TARGET/@luinos"
LUIN_STORE="$TARGET/@luin"
ESP_LUINOS="$ESP/luinos"

if has_subvol "$LUINOS_ROOT"; then SUBVOL_LUINOS_ACT="REUSE"; else SUBVOL_LUINOS_ACT="CREATE"; fi
if same_dir "$LUIN_STORE_SRC" "$LUIN_STORE"; then
  SUBVOL_LUIN_ACT="IN-PLACE"
  STORE_SYNC_DESC="in-place reuse ($ROOT_COUNT roots, $CLOSURE_COUNT closure paths; sync system profile)"
elif has_subvol "$LUIN_STORE"; then
  SUBVOL_LUIN_ACT="REUSE"
  if [ "$FAKE" -eq 1 ]; then
    STORE_SYNC_DESC="read-only symlink reference to $LUIN_STORE_SRC ($ROOT_COUNT roots, $CLOSURE_COUNT closure paths) + profile-set"
  else
    STORE_SYNC_DESC="reflink missing closure paths from $LUIN_STORE_SRC ($CLOSURE_COUNT paths) + profile-set"
  fi
else
  SUBVOL_LUIN_ACT="CREATE"
  if [ "$FAKE" -eq 1 ]; then
    STORE_SYNC_DESC="read-only symlink reference to $LUIN_STORE_SRC ($ROOT_COUNT roots, $CLOSURE_COUNT closure paths) + profile-set"
  else
    STORE_SYNC_DESC="reflink $CLOSURE_COUNT closure paths from $LUIN_STORE_SRC + profile-set"
  fi
fi

SZ_WORLD=$(file_bytes "$WORLD_BIN")
SZ_LUINIT=$(file_bytes "$LUINIT_BIN")
SZ_FLOOR=$(file_bytes "$LUINIT_FLOOR_BIN")
SZ_STAGE1=$(file_bytes "$LUINIT_STAGE1_BIN")
SZ_CTL=$(file_bytes "$LUINIT_CTL_BIN")
SZ_INITCTL=0
[ -n "$LUINITCTL_BIN" ] && [ -x "$LUINITCTL_BIN" ] && SZ_INITCTL=$(file_bytes "$LUINITCTL_BIN")
SZ_LUINCTL=0
[ -n "$LUIN_CTL_BIN" ] && [ -x "$LUIN_CTL_BIN" ] && SZ_LUINCTL=$(file_bytes "$LUIN_CTL_BIN")
SZ_ETC_GEN=$(dir_bytes "$PLAN_STORE")
ETC_ENTRIES=$(find "$PLAN_ETC" -mindepth 1 | wc -l | tr -d '[:space:]')
SZ_KERNEL=$(file_bytes "$KERNEL_PATH")
SZ_INITRD=$(file_bytes "$INITRD_PATH")
TOTAL_BYTES=$((SZ_WORLD + SZ_LUINIT + SZ_FLOOR + SZ_STAGE1 + SZ_CTL + SZ_INITCTL + SZ_LUINCTL + SZ_ETC_GEN + SZ_KERNEL + SZ_INITRD))

KERNEL_B2="unavailable"
INITRD_B2="unavailable"
if command -v b2sum >/dev/null 2>&1; then
  KERNEL_B2=$(b2sum "$KERNEL_PATH" | awk '{print $1}')
  INITRD_B2=$(b2sum "$INITRD_PATH" | awk '{print $1}')
fi

KPARAMS=$(tr '\n' ' ' < "$KERNEL_PARAMS_FILE" | sed 's/[[:space:]]*$//')

printf '================================================================\n'
printf 'LuinOS Pure Store Installer Plan (%s)\n' "$MODE"
printf '================================================================\n'
printf 'Host:        %s\n' "$HOST"
printf 'Target root: %s (fake=%s, btrfs=%s)\n' "$TARGET" "$FAKE" "$(if is_btrfs_fs "$TARGET"; then echo yes; else echo no; fi)"
printf 'ESP root:    %s\n' "$ESP"
printf 'Pure store:  %s (%s roots, %s closure paths, 0 Nix deps)\n' "$LUIN_STORE_SRC" "$ROOT_COUNT" "$CLOSURE_COUNT"
printf 'Untouched:   @home, @home-*, @nix, @persist, @dev, @steam, @pictures, @dcim, @music, Finix root, default Limine entry\n'
printf '\n'
printf '[1] Subvolumes under %s\n' "$TARGET"
printf '  %-8s %s\n' "$SUBVOL_LUINOS_ACT" "$LUINOS_ROOT"
printf '  %-8s %s\n' "$SUBVOL_LUIN_ACT" "$LUIN_STORE"
printf '\n'
printf '[2] Writes into %s (@luinos)\n' "$LUINOS_ROOT"
printf '  %12s (%10s)  %s\n' "$SZ_WORLD" "$(human_bytes "$SZ_WORLD")" "$LUINOS_ROOT/etc/luinit/world"
printf '  %12s (%10s)  %s\n' "$SZ_LUINIT" "$(human_bytes "$SZ_LUINIT")" "$LUINOS_ROOT/sbin/luinit"
printf '  %12s (%10s)  %s\n' "$SZ_FLOOR" "$(human_bytes "$SZ_FLOOR")" "$LUINOS_ROOT/sbin/luinit-floor (+ /init symlink)"
printf '  %12s (%10s)  %s\n' "$SZ_STAGE1" "$(human_bytes "$SZ_STAGE1")" "$LUINOS_ROOT/sbin/luinit-stage1"
printf '  %12s (%10s)  %s\n' "$SZ_CTL" "$(human_bytes "$SZ_CTL")" "$LUINOS_ROOT/sbin/luinit-ctl (+ /usr/bin/luinit-ctl)"
if [ "$SZ_INITCTL" -gt 0 ]; then
  printf '  %12s (%10s)  %s\n' "$SZ_INITCTL" "$(human_bytes "$SZ_INITCTL")" "$LUINOS_ROOT/usr/bin/luinitctl"
fi
if [ "$SZ_LUINCTL" -gt 0 ]; then
  printf '  %12s (%10s)  %s\n' "$SZ_LUINCTL" "$(human_bytes "$SZ_LUINCTL")" "$LUINOS_ROOT/usr/bin/luin-ctl"
fi
printf '  %12s (%10s)  %s (%s /etc entries, CAS at /var/lib/luin)\n' "$SZ_ETC_GEN" "$(human_bytes "$SZ_ETC_GEN")" "$LUINOS_ROOT/etc + $LUINOS_ROOT/var/lib/luin" "$ETC_ENTRIES"
printf '\n'
printf '[3] Pure /luin store at %s (@luin -> mounted at /luin)\n' "$LUIN_STORE"
printf '  %s\n' "$STORE_SYNC_DESC"
printf '\n'
printf '[4] Boot files under %s\n' "$ESP_LUINOS"
printf '  %12s (%10s)  %s\n' "$SZ_KERNEL" "$(human_bytes "$SZ_KERNEL")" "$ESP_LUINOS/kernel"
printf '  %12s (%10s)  %s\n' "$SZ_INITRD" "$(human_bytes "$SZ_INITRD")" "$ESP_LUINOS/initrd"
printf '\n'
printf 'Total new payload: %s bytes (%s)\n' "$TOTAL_BYTES" "$(human_bytes "$TOTAL_BYTES")"
printf '\n'
printf '[5] Limine entry (NOT written to %s/limine.conf; enroll via Finix)\n' "$ESP"
printf '  kernel b2sum: %s\n' "$KERNEL_B2"
printf '  initrd b2sum: %s\n' "$INITRD_B2"
printf '\n'
printf '/LuinOS Native (@luinos)\n'
printf '  protocol: linux\n'
printf '  comment: %s pure Nix-free root (@luinos + @luin at /luin; Finix default untouched)\n' "$HOST"
printf '  kernel_path: boot():/luinos/kernel\n'
printf '  cmdline: init=/init luinit.world=/etc/luinit/world %s\n' "$KPARAMS"
printf '  module_path: boot():/luinos/initrd\n'
printf '\n--- Ready-to-paste Nix snippet for %s ---\n' "$FINIX_LIMINE_FILE"
printf '  programs.limine.extraEntries = '\'''\''\n'
printf '    # ... keep existing /Finix golden and /LuinOS (luinit) entries above ...\n'
printf '    # kernel b2sum: %s\n' "$KERNEL_B2"
printf '    # initrd b2sum: %s\n' "$INITRD_B2"
printf '    /LuinOS Native (@luinos)\n'
printf '      protocol: linux\n'
printf '      comment: %s pure Nix-free root (@luinos + @luin at /luin; Finix default untouched)\n' "$HOST"
printf '      kernel_path: boot():/luinos/kernel\n'
printf '      cmdline: init=/init luinit.world=/etc/luinit/world %s\n' "$KPARAMS"
printf '      module_path: boot():/luinos/initrd\n'
printf '  '\'''\'';\n'
printf '================================================================\n'

if [ "$MODE" != "apply" ]; then
  printf 'DRY-RUN complete: zero bytes written. Re-run with --apply to execute.\n'
  exit 0
fi

if ! is_btrfs_fs "$TARGET"; then
  if [ "$FAKE" -ne 1 ]; then
    die "refusing --apply: $TARGET is not a btrfs filesystem (pass --fake to emulate with mkdir)" 1
  fi
  mkdir -p "$TARGET"
fi
mkdir -p "$ESP"

ensure_subvol "$LUINOS_ROOT"
ensure_subvol "$LUIN_STORE"

mkdir -p \
  "$LUINOS_ROOT/bin" \
  "$LUINOS_ROOT/sbin" \
  "$LUINOS_ROOT/lib" \
  "$LUINOS_ROOT/lib64" \
  "$LUINOS_ROOT/usr/bin" \
  "$LUINOS_ROOT/usr/sbin" \
  "$LUINOS_ROOT/usr/share/luin/lib" \
  "$LUINOS_ROOT/etc/luinit" \
  "$LUINOS_ROOT/etc/luinos" \
  "$LUINOS_ROOT/luin" \
  "$LUINOS_ROOT/var/lib/luin" \
  "$LUINOS_ROOT/var/log" \
  "$LUINOS_ROOT/var/tmp" \
  "$LUINOS_ROOT/root" \
  "$LUINOS_ROOT/home" \
  "$LUINOS_ROOT/persist" \
  "$LUINOS_ROOT/btrfs" \
  "$LUINOS_ROOT/boot" \
  "$LUINOS_ROOT/tmp" \
  "$LUINOS_ROOT/run" \
  "$LUINOS_ROOT/proc" \
  "$LUINOS_ROOT/sys" \
  "$LUINOS_ROOT/dev"
chmod 1777 "$LUINOS_ROOT/tmp" "$LUINOS_ROOT/var/tmp"

ln -sfn /luin/profiles/system/bin/sh "$LUINOS_ROOT/bin/sh"
ln -sfn /luin/profiles/system/bin/env "$LUINOS_ROOT/usr/bin/env"

cp -f "$WORLD_BIN" "$LUINOS_ROOT/etc/luinit/world.tmp"
chmod 0755 "$LUINOS_ROOT/etc/luinit/world.tmp"
mv -f "$LUINOS_ROOT/etc/luinit/world.tmp" "$LUINOS_ROOT/etc/luinit/world"

cp -fL "$LUINIT_BIN" "$LUINOS_ROOT/sbin/luinit.tmp"
chmod 0755 "$LUINOS_ROOT/sbin/luinit.tmp"
mv -f "$LUINOS_ROOT/sbin/luinit.tmp" "$LUINOS_ROOT/sbin/luinit"

cp -fL "$LUINIT_FLOOR_BIN" "$LUINOS_ROOT/sbin/luinit-floor.tmp"
chmod 0755 "$LUINOS_ROOT/sbin/luinit-floor.tmp"
mv -f "$LUINOS_ROOT/sbin/luinit-floor.tmp" "$LUINOS_ROOT/sbin/luinit-floor"
ln -sfn sbin/luinit-floor "$LUINOS_ROOT/init"

cp -fL "$LUINIT_STAGE1_BIN" "$LUINOS_ROOT/sbin/luinit-stage1.tmp"
chmod 0755 "$LUINOS_ROOT/sbin/luinit-stage1.tmp"
mv -f "$LUINOS_ROOT/sbin/luinit-stage1.tmp" "$LUINOS_ROOT/sbin/luinit-stage1"

cp -fL "$LUINIT_CTL_BIN" "$LUINOS_ROOT/sbin/luinit-ctl.tmp"
chmod 0755 "$LUINOS_ROOT/sbin/luinit-ctl.tmp"
mv -f "$LUINOS_ROOT/sbin/luinit-ctl.tmp" "$LUINOS_ROOT/sbin/luinit-ctl"
ln -sfn ../../sbin/luinit-ctl "$LUINOS_ROOT/usr/bin/luinit-ctl"

if [ -n "$LUINITCTL_BIN" ] && [ -x "$LUINITCTL_BIN" ]; then
  cp -fL "$LUINITCTL_BIN" "$LUINOS_ROOT/usr/bin/luinitctl.tmp"
  chmod 0755 "$LUINOS_ROOT/usr/bin/luinitctl.tmp"
  mv -f "$LUINOS_ROOT/usr/bin/luinitctl.tmp" "$LUINOS_ROOT/usr/bin/luinitctl"
fi
if [ -n "$LUIN_CTL_BIN" ] && [ -x "$LUIN_CTL_BIN" ]; then
  cp -fL "$LUIN_CTL_BIN" "$LUINOS_ROOT/usr/bin/luin-ctl.tmp"
  chmod 0755 "$LUINOS_ROOT/usr/bin/luin-ctl.tmp"
  mv -f "$LUINOS_ROOT/usr/bin/luin-ctl.tmp" "$LUINOS_ROOT/usr/bin/luin-ctl"
fi
if [ -n "$LUIN_BIN" ] && [ -x "$LUIN_BIN" ]; then
  ln -sfn /luin/profiles/system/bin/luin "$LUINOS_ROOT/usr/bin/luin"
  ln -sfn /luin/profiles/system/bin/luin-store "$LUINOS_ROOT/usr/bin/luin-store"
fi
if [ -n "$LUIN_PKGS_BIN" ] && [ -x "$LUIN_PKGS_BIN" ]; then
  ln -sfn /luin/profiles/system/bin/luin-pkgs "$LUINOS_ROOT/usr/bin/luin-pkgs"
fi

sync_pure_store "$LUIN_STORE_SRC" "$LUIN_STORE" "$STORE_PROFILES_LIST" "$CLOSURE_FILE"

APPLY_HOME="$WORK_DIR/apply-home"
mkdir -p "$APPLY_HOME"
"$LUINOS_ROOT/etc/luinit/world" --apply-env "$LUINOS_ROOT/var/lib/luin" "$APPLY_HOME" "$LUINOS_ROOT/etc" >/dev/null
rewrite_etc_links "$LUINOS_ROOT/etc" "$LUINOS_ROOT/var/lib/luin" "/var/lib/luin"

mkdir -p "$ESP_LUINOS"
cp -fL "$KERNEL_PATH" "$ESP_LUINOS/kernel.tmp"
chmod 0644 "$ESP_LUINOS/kernel.tmp"
mv -f "$ESP_LUINOS/kernel.tmp" "$ESP_LUINOS/kernel"

cp -fL "$INITRD_PATH" "$ESP_LUINOS/initrd.tmp"
chmod 0644 "$ESP_LUINOS/initrd.tmp"
mv -f "$ESP_LUINOS/initrd.tmp" "$ESP_LUINOS/initrd"

printf 'APPLY complete:\n'
printf '  @luinos: %s\n' "$LUINOS_ROOT"
printf '  @luin:   %s (profile system -> %s, %s closure paths)\n' "$LUIN_STORE" "$(readlink "$LUIN_STORE/profiles/system")" "$CLOSURE_COUNT"
printf '  ESP:     %s/{kernel,initrd}\n' "$ESP_LUINOS"
printf 'Next step: add the printed snippet to %s and switch Finix to enroll Limine hashes.\n' "$FINIX_LIMINE_FILE"
