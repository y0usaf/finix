#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
LUINOS_DIR=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)
HOST="${1:?usage: qemu_gate.sh HOST}"
LUIN_STORE_ROOT="${LUIN_STORE_ROOT:-/luin}"

find_store_bin() {
  name=$1
  pkg_glob=$2
  if [ -x "$LUIN_STORE_ROOT/profiles/system/bin/$name" ]; then
    printf '%s\n' "$LUIN_STORE_ROOT/profiles/system/bin/$name"
    return 0
  fi
  found=""
  for cand in "$LUIN_STORE_ROOT"/pkgs/$pkg_glob/bin/"$name"; do
    [ -x "$cand" ] && found=$cand
  done
  if [ -n "$found" ]; then
    printf '%s\n' "$found"
    return 0
  fi
  if command -v "$name" >/dev/null 2>&1; then
    command -v "$name"
    return 0
  fi
  return 1
}

find_host_bin() {
  if command -v "$1" >/dev/null 2>&1; then
    command -v "$1"
    return 0
  fi
  for p in $2; do
    if [ -x "$p" ]; then
      printf '%s\n' "$p"
      return 0
    fi
  done
  echo "qemu_gate.sh: missing required binary $1" >&2
  exit 1
}

LUINIT_CTL="${LUINIT_CTL:-$(find_store_bin luinit-ctl '*-luinit-ctl')}"
LUINIT_FLOOR="${LUINIT_FLOOR:-$(find_store_bin luinit-floor '*-luinit-floor')}"
LUINOS_INITRD="${LUINOS_INITRD:-$(find_store_bin luinos-initrd '*-luinos-initrd')}"
KERNEL="${KERNEL:-$(readlink -f "$LUIN_STORE_ROOT/gcroots/kernel/bzImage")}"
KERNEL_MODULES_DIR="${KERNEL_MODULES_DIR:-$(readlink -f "$LUIN_STORE_ROOT/gcroots/kernel-modules")}"
QEMU=$(find_host_bin qemu-system-x86_64 "/luin/pkgs/*-qemu-*/bin/qemu-system-x86_64 /nix/store/*-qemu-*/bin/qemu-system-x86_64")
BUSYBOX=$(find_host_bin busybox-static "/luin/pkgs/*-busybox-static-*/bin/busybox /nix/store/*-busybox-static-*/bin/busybox /nix/store/*-busybox-*/bin/busybox")

if [ -d "$LUIN_STORE_ROOT/profiles/system-$HOST" ]; then
  PROF_REAL=$(readlink -f "$LUIN_STORE_ROOT/profiles/system-$HOST")
else
  PROF_REAL=$(readlink -f "$LUIN_STORE_ROOT/profiles/system")
fi
[ -d "$PROF_REAL/bin" ] || { echo "qemu_gate.sh: missing profile dir $PROF_REAL" >&2; exit 1; }

TMP=$(mktemp -d "${TMPDIR:-/tmp}/luinos-qemu-$HOST.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

"$LUINOS_DIR/build.sh" "$HOST" "$TMP/host-world"
"$TMP/host-world" --preflight
EXPECTED_CELLS=$("$TMP/host-world" --plan | wc -l | tr -d ' ')

case "$HOST" in
  y0usaf-desktop)   MARKER_CELL="tomoe" ;;
  y0usaf-server)    MARKER_CELL="forgejo" ;;
  y0usaf-framework) MARKER_CELL="docker" ;;
  *)                MARKER_CELL="set-hostname" ;;
esac

ROOT="$TMP/root"
mkdir -p "$ROOT/bin" "$ROOT/sbin" "$ROOT/usr/bin" "$ROOT/etc/luinit" "$ROOT/proc" "$ROOT/sys" "$ROOT/dev" \
         "$ROOT/run" "$ROOT/tmp" "$ROOT/var/log" "$ROOT/var/lib/luin" "$ROOT/var/empty" \
         "$ROOT/home/y0usaf" "$ROOT/persist/etc/ssh" "$ROOT/root" \
         "$ROOT/luin/pkgs" "$ROOT/luin/profiles/system"

APPLY_HOME="$TMP/apply-home"
mkdir -p "$APPLY_HOME"
"$TMP/host-world" --apply-env "$ROOT/var/lib/luin" "$APPLY_HOME" "$ROOT/etc" >/dev/null
find "$ROOT/etc" -type l | while IFS= read -r lpath; do
  tgt=$(readlink "$lpath")
  case "$tgt" in
    "$ROOT/var/lib/luin"/*)
      ln -sfn "/var/lib/luin/${tgt#"$ROOT/var/lib/luin"/}" "$lpath"
      ;;
  esac
done

cp -fL "$LUINIT_FLOOR" "$ROOT/sbin/luinit-floor"
cp -fL "$TMP/host-world" "$ROOT/etc/luinit/world"
cp -fL "$LUINIT_CTL" "$ROOT/sbin/luinit-ctl"
cp -fL "$BUSYBOX" "$ROOT/sbin/busybox"
chmod 0755 "$ROOT/sbin/luinit-floor" "$ROOT/etc/luinit/world" "$ROOT/sbin/luinit-ctl" "$ROOT/sbin/busybox"

copy_so() {
  [ -e "$1" ] || return 0
  [ -e "$ROOT$1" ] && return 0
  mkdir -p "$ROOT$(dirname -- "$1")"
  cp -fL "$1" "$ROOT$1"
  chmod 0755 "$ROOT$1"
}

KMOD_BIN=$(readlink -f "$LUIN_STORE_ROOT/profiles/system/bin/kmod")
cp -fL "$KMOD_BIN" "$ROOT/sbin/kmod"
chmod 0755 "$ROOT/sbin/kmod"
ln -sfn kmod "$ROOT/sbin/modprobe"
KMOD_INTERP=$(readelf -lW "$KMOD_BIN" 2>/dev/null | awk '/Requesting program interpreter:/{gsub(/\]/,""); print $NF}')
[ -n "$KMOD_INTERP" ] && copy_so "$KMOD_INTERP"
if [ -n "$KMOD_INTERP" ] && [ -x "$KMOD_INTERP" ]; then
  "$KMOD_INTERP" --list "$KMOD_BIN" 2>/dev/null | awk '/=> \//{print $3}' | while IFS= read -r so; do
    [ -n "$so" ] && copy_so "$so"
  done
fi

KVER=$(ls "$KERNEL_MODULES_DIR/lib/modules" | head -n 1)
KSRC="$KERNEL_MODULES_DIR/lib/modules/$KVER"
KDST="$ROOT/lib/modules/$KVER"
mkdir -p "$KDST"
for mf in modules.dep modules.dep.bin modules.alias modules.alias.bin modules.builtin modules.builtin.bin modules.softdep modules.symbols modules.symbols.bin modules.order; do
  [ -e "$KSRC/$mf" ] && cp -fL "$KSRC/$mf" "$KDST/$mf"
done
for m in virtio_pci 9p 9pnet_virtio nf_tables nf_conntrack nft_ct tun dummy; do
  pat=$(printf '%s' "$m" | sed 's/[_-]/[_-]/g')
  dep_line=$(grep -E "^[^:]*[/]${pat}\\.ko(\\.[^:]*)?:" "$KSRC/modules.dep" | head -n 1 || true)
  [ -n "$dep_line" ] || continue
  for rel_ko in $(printf '%s' "$dep_line" | tr ':' ' '); do
    [ -f "$KSRC/$rel_ko" ] || continue
    mkdir -p "$KDST/$(dirname -- "$rel_ko")"
    cp -fL "$KSRC/$rel_ko" "$KDST/$rel_ko"
  done
done

ln -sfn /luin/profiles/system/bin/sh "$ROOT/bin/sh"
ln -sfn /luin/profiles/system/bin/env "$ROOT/usr/bin/env"
ln -sfn /sbin/luinit-ctl "$ROOT/usr/bin/luinit-ctl"

cat > "$ROOT/init" <<'EOF'
#!/sbin/busybox sh
/sbin/busybox mount -t proc proc /proc
/sbin/busybox mount -t sysfs sysfs /sys
/sbin/busybox mount -t devtmpfs devtmpfs /dev
/sbin/busybox mount -t tmpfs -o mode=755 tmpfs /run
/sbin/busybox mount -t tmpfs -o mode=1777 tmpfs /tmp
/sbin/busybox mkdir -p /dev/pts /dev/shm /run/wrappers /run/current-system /etc/profiles/per-user /var/lib/chrony /var/lib/sshd /run/sshd /var/empty
/sbin/busybox chown -R 0:0 /var/empty /etc /persist /run /var/lib/sshd 2>/dev/null || true
/sbin/busybox chmod 0755 /var/empty /run/sshd
/sbin/busybox mount -t devpts devpts /dev/pts
for mod in virtio_pci 9pnet_virtio 9p nf_tables nf_conntrack nft_ct tun; do
  /sbin/modprobe "$mod" 2>/dev/null || true
done
/sbin/busybox mount -t 9p -o trans=virtio,version=9p2000.L,ro,cache=loose luin-pkgs /luin/pkgs
/sbin/busybox mount -t 9p -o trans=virtio,version=9p2000.L,ro,cache=loose luin-sysprof /luin/profiles/system
/sbin/busybox ln -sfn /luin/profiles/system /run/current-system/sw
/sbin/busybox sh /etc/luinit-test.sh >/dev/console 2>&1 &
exec /sbin/luinit-floor
EOF
chmod 0755 "$ROOT/init"

cat > "$ROOT/etc/luinit-test.sh" <<EOF
#!/luin/profiles/system/bin/sh
set -eu
export PATH=/luin/profiles/system/bin:/sbin:/bin
trap 'rc=\$?; if [ "\$rc" -ne 0 ]; then echo "LUINOS_QEMU_GATE_FAIL host=$HOST rc=\$rc"; /sbin/luinit-ctl status 2>/dev/null || true; /sbin/luinit-ctl poweroff || true; fi' EXIT

if [ -e /nix ]; then
  echo "FAIL: /nix exists in guest"
  exit 1
fi
test -x /luin/profiles/system/bin/sh
test -x /luin/profiles/system/bin/sshd
test -x /luin/profiles/system/bin/chronyd
test -x /luin/profiles/system/bin/agetty
test "\$(readlink /run/current-system/sw)" = "/luin/profiles/system"

i=0
while [ \$i -lt 50 ]; do
  [ -S /run/luinit.sock ] && break
  sleep 0.2
  i=\$((i + 1))
done

wver=\$(/sbin/luinit-ctl wire-ver)
test "\$wver" = "3"

wait_cell_pid() {
  cell=\$1
  tries=0
  while [ \$tries -lt 48 ]; do
    p=\$(/sbin/luinit-ctl status | awk -v c="\$cell" '\$1==c && \$2=="running" {sub(/^pid=/,"",\$3); if (\$3+0>0) print \$3}')
    if [ -n "\$p" ] && [ -d "/proc/\$p" ]; then
      printf '%s\n' "\$p"
      return 0
    fi
    sleep 0.25
    tries=\$((tries + 1))
  done
  return 1
}

tty_pid=\$(wait_cell_pid tty-tty1)
sshd_pid=\$(wait_cell_pid sshd)
chrony_pid=\$(wait_cell_pid chronyd)

tty_exe=\$(readlink "/proc/\$tty_pid/exe")
sshd_exe=\$(readlink "/proc/\$sshd_pid/exe")
chrony_exe=\$(readlink "/proc/\$chrony_pid/exe")

case "\$tty_exe" in /luin/pkgs/*) ;; *) echo "FAIL: tty-tty1 exe not in /luin/pkgs: \$tty_exe"; exit 1 ;; esac
case "\$sshd_exe" in /luin/pkgs/*) ;; *) echo "FAIL: sshd exe not in /luin/pkgs: \$sshd_exe"; exit 1 ;; esac
case "\$chrony_exe" in /luin/pkgs/*) ;; *) echo "FAIL: chronyd exe not in /luin/pkgs: \$chrony_exe"; exit 1 ;; esac

st1=\$(/sbin/luinit-ctl status)
echo "\$st1" | grep -q "world_gen=1 "
echo "\$st1" | grep -q "^set-hostname "
echo "\$st1" | grep -q "^$MARKER_CELL "
hcnt1=\$(/sbin/luinit-ctl hashes | wc -l | tr -d ' ')
test "\$hcnt1" -eq "$EXPECTED_CELLS"

/sbin/luinit-ctl switch /etc/luinit/world
sleep 0.5
st2=\$(/sbin/luinit-ctl status)
echo "\$st2" | grep -q "world_gen=2 "
test "\$(echo "\$st2" | awk '\$1=="tty-tty1"{sub(/^pid=/,"",\$3); print \$3}')" = "\$tty_pid"
test "\$(echo "\$st2" | awk '\$1=="sshd"{sub(/^pid=/,"",\$3); print \$3}')" = "\$sshd_pid"
test "\$(echo "\$st2" | awk '\$1=="chronyd"{sub(/^pid=/,"",\$3); print \$3}')" = "\$chrony_pid"

/sbin/luinit-ctl switch /etc/luinit/world
sleep 0.5
st3=\$(/sbin/luinit-ctl status)
echo "\$st3" | grep -q "world_gen=3 "
test "\$(echo "\$st3" | awk '\$1=="tty-tty1"{sub(/^pid=/,"",\$3); print \$3}')" = "\$tty_pid"
test "\$(echo "\$st3" | awk '\$1=="sshd"{sub(/^pid=/,"",\$3); print \$3}')" = "\$sshd_pid"
test "\$(echo "\$st3" | awk '\$1=="chronyd"{sub(/^pid=/,"",\$3); print \$3}')" = "\$chrony_pid"
hcnt3=\$(/sbin/luinit-ctl hashes | wc -l | tr -d ' ')
test "\$hcnt3" -eq "$EXPECTED_CELLS"

echo "LUINOS_QEMU_GATE_OK host=$HOST wire=\$wver gen=1->2->3 cells=\$hcnt3 marker=$MARKER_CELL nix=absent tty1=\$tty_pid(\$tty_exe) sshd=\$sshd_pid(\$sshd_exe) chronyd=\$chrony_pid(\$chrony_exe)"
/sbin/luinit-ctl poweroff
EOF
chmod 0755 "$ROOT/etc/luinit-test.sh"

"$LUINOS_INITRD" "$ROOT" "$TMP/initrd.img"

KVM_ARGS="-cpu max"
if [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
  KVM_ARGS="-enable-kvm -cpu host"
fi

timeout 60 "$QEMU" $KVM_ARGS \
  -kernel "$KERNEL" \
  -initrd "$TMP/initrd.img" \
  -virtfs "local,path=$LUIN_STORE_ROOT/pkgs,mount_tag=luin-pkgs,security_model=none,readonly=on" \
  -virtfs "local,path=$PROF_REAL,mount_tag=luin-sysprof,security_model=none,readonly=on" \
  -append "console=ttyS0 panic=1 quiet luinit.world=/etc/luinit/world" \
  -m "${GATE_MEM:-2048M}" -nographic -no-reboot > "$TMP/boot.log" 2>&1 || true

tr -d '\r' < "$TMP/boot.log" > "$TMP/boot.clean.log"
if grep -q "LUINOS_QEMU_GATE_OK host=$HOST " "$TMP/boot.clean.log"; then
  grep "LUINOS_QEMU_GATE_OK" "$TMP/boot.clean.log"
  exit 0
else
  echo "QEMU gate FAILED for $HOST; tail of boot.log:" >&2
  tail -n 80 "$TMP/boot.clean.log" >&2
  exit 1
fi
