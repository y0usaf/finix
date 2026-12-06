#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
LUINOS_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
HOST="${1:?usage: qemu_gate.sh HOST}"

LUINIT_CTL="${LUINIT_CTL:-/nix/store/4f27smadq0xhply1xpifrqhbs8i76p6k-luinit-ctl/bin/luinit-ctl}"
LUINIT_FLOOR="${LUINIT_FLOOR:-/nix/store/sbcxkimnyyv6kygx0gm5frpiqs9crgvy-luinit-floor/bin/luinit-floor}"
KERNEL="${KERNEL:-/run/current-system/kernel}"

find_bin() {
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

QEMU=$(find_bin qemu-system-x86_64 "/nix/store/*-qemu-*/bin/qemu-system-x86_64")
CPIO=$(find_bin cpio "/nix/store/*-cpio-*/bin/cpio")
GZIP=$(find_bin gzip "/nix/store/*-gzip-*/bin/gzip")
BUSYBOX=$(find_bin busybox-static "/nix/store/*-busybox-static-*/bin/busybox /nix/store/*-busybox-*/bin/busybox")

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
mkdir -p "$ROOT/bin" "$ROOT/etc" "$ROOT/proc" "$ROOT/sys" "$ROOT/dev" "$ROOT/run" "$ROOT/tmp" \
         "$ROOT/var/log" "$ROOT/var/lib/luin/bin" "$ROOT/home/y0usaf" "$ROOT/persist"
cp "$LUINIT_FLOOR" "$ROOT/init"
cp "$TMP/host-world" "$ROOT/bin/host-world"
cp "$LUINIT_CTL" "$ROOT/bin/luinit-ctl"
cp "$BUSYBOX" "$ROOT/bin/busybox"
chmod 0755 "$ROOT/init" "$ROOT/bin/host-world" "$ROOT/bin/luinit-ctl" "$ROOT/bin/busybox"

for cmd in sh sleep grep cat echo wc head tail test mount mkdir chmod install hostname tr cut sed awk true false; do
  ln -s busybox "$ROOT/bin/$cmd"
done

cat > "$ROOT/var/lib/luin/bin/agetty" <<'EOF'
#!/bin/sh
case "$*" in
  *tty1*)
    if mkdir /run/qemu-gate-lock 2>/dev/null; then
      exec /bin/sh /etc/luinit-test.sh >/dev/console 2>&1
    fi
    ;;
esac
exec /bin/sleep 600
EOF
chmod 0755 "$ROOT/var/lib/luin/bin/agetty"

cat > "$ROOT/etc/luinit-test.sh" <<EOF
#!/bin/sh
set -eu
export PATH=/bin
trap 'rc=\$?; [ "\$rc" -eq 0 ] || { echo "LUINOS_QEMU_GATE_FAIL host=$HOST rc=\$rc"; /bin/luinit-ctl poweroff || true; }' EXIT
sleep 1
wver=\$(/bin/luinit-ctl wire-ver)
test "\$wver" = "3"
st1=\$(/bin/luinit-ctl status)
echo "\$st1" | grep -q "world_gen=1 "
echo "\$st1" | grep -q "^set-hostname "
echo "\$st1" | grep -q "^sshd "
echo "\$st1" | grep -q "^$MARKER_CELL "
pid1=\$(echo "\$st1" | awk '\$1=="tty-tty1"{print \$3}')
hcnt1=\$(/bin/luinit-ctl hashes | wc -l | tr -d ' ')
test "\$hcnt1" -eq "$EXPECTED_CELLS"
/bin/luinit-ctl switch /bin/host-world
sleep 0.5
st2=\$(/bin/luinit-ctl status)
echo "\$st2" | grep -q "world_gen=2 "
pid2=\$(echo "\$st2" | awk '\$1=="tty-tty1"{print \$3}')
test "\$pid1" = "\$pid2"
/bin/luinit-ctl switch /bin/host-world
sleep 0.5
st3=\$(/bin/luinit-ctl status)
echo "\$st3" | grep -q "world_gen=3 "
pid3=\$(echo "\$st3" | awk '\$1=="tty-tty1"{print \$3}')
test "\$pid1" = "\$pid3"
hcnt3=\$(/bin/luinit-ctl hashes | wc -l | tr -d ' ')
test "\$hcnt3" -eq "$EXPECTED_CELLS"
echo "LUINOS_QEMU_GATE_OK host=$HOST wire=\$wver gen=1->2->3 cells=\$hcnt3 marker=$MARKER_CELL kept_tty1_pid=\$pid1"
/bin/luinit-ctl poweroff
EOF
chmod 0755 "$ROOT/etc/luinit-test.sh"

(cd "$ROOT" && find . | "$CPIO" -o -H newc --quiet | "$GZIP" -1 > "$TMP/initrd.img")

KVM_ARGS="-cpu max"
if [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
  KVM_ARGS="-enable-kvm -cpu host"
fi

timeout 30 "$QEMU" $KVM_ARGS \
  -kernel "$KERNEL" \
  -initrd "$TMP/initrd.img" \
  -append "console=ttyS0 panic=1 quiet luinit.world=/bin/host-world" \
  -m 512M -nographic -no-reboot > "$TMP/boot.log" 2>&1 || true

tr -d '\r' < "$TMP/boot.log" > "$TMP/boot.clean.log"
if grep -q "LUINOS_QEMU_GATE_OK host=$HOST " "$TMP/boot.clean.log"; then
  grep "LUINOS_QEMU_GATE_OK" "$TMP/boot.clean.log"
  exit 0
else
  echo "QEMU gate FAILED for $HOST; tail of boot.log:" >&2
  tail -n 60 "$TMP/boot.clean.log" >&2
  exit 1
fi
