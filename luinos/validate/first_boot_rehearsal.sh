#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
LUINOS_DIR=${LUINOS_DIR:-$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)}
HOST=y0usaf-desktop
WORLD_KIND=native
KEEP=0
for a in "$@"; do
  case "$a" in
    -h|--help)
      cat <<'EOF'
usage: luinos/validate/first_boot_rehearsal.sh [HOST] [--rescue] [--keep]
QEMU/KVM rehearsal of the real first boot: install.sh --apply --fake builds the real
world + stage-1 initrd; a scratch btrfs image with the host's real fs UUID carries
@luinos, @luin (boot-path subset of the profile closure), @home, @home-blank (empty,
like the disk), @persist (scratch keys/passwords) and the data subvols, plus a vfat
ESP image with the real ESP UUID. The guest boots the Limine Native (or --rescue)
cmdline on emulated NVMe + e1000e + virtio-vga and is checked for: tty1 login
(sendkey), DHCP/static IPv4, sshd via hostfwd, sudo via /run/wrappers, @home
rotation, /run/booted-system binds, and the per-cell luinit status (Tomoe attempt).
Images are plain files opened only by QEMU, never loop-mounted on the host.
env: REHEARSAL_DIR (default $HOME/.cache/luinos-rehearsal), SSH_PORT (22222),
     FINIX_SRC (default $HOME/finix), LUINOS_DIR. Needs passwordless sudo (chown/mkfs).
EOF
      exit 0 ;;
    --rescue) WORLD_KIND=rescue ;;
    --keep) KEEP=1 ;;
    -*) echo "unknown flag $a" >&2; exit 2 ;;
    *) HOST=$a ;;
  esac
done
WORK=${REHEARSAL_DIR:-$HOME/.cache/luinos-rehearsal}
SSH_PORT=${SSH_PORT:-22222}
STORE=${LUIN_STORE_ROOT:-/luin}
PROF_BIN="$STORE/profiles/system/bin"
[ -x "$PROF_BIN/mkfs.btrfs" ] || PROF_BIN=$(readlink -f "$STORE/profiles/system-$HOST")/bin
QEMU=$(command -v qemu-system-x86_64 2>/dev/null || ls /nix/store/*-qemu-[0-9]*/bin/qemu-system-x86_64 2>/dev/null | head -n 1)
[ -x "$QEMU" ] || { echo "rehearsal: qemu-system-x86_64 not found" >&2; exit 1; }
sudo -n true || { echo "rehearsal: needs passwordless sudo for chown/mkfs of scratch files" >&2; exit 1; }

case "$WORK" in /|/boot*|/btrfs*|/etc*|/luin*|/persist*|/home) echo "refusing WORK=$WORK" >&2; exit 2 ;; esac
log() { printf '[rehearsal] %s\n' "$*"; }
cleanup() {
  [ -n "${QPID:-}" ] && kill "$QPID" 2>/dev/null || true
  if [ "$KEEP" -eq 0 ]; then sudo -n rm -rf "$WORK/stage" "$WORK/disk.img" "$WORK/esp.img" "$WORK/esp" 2>/dev/null || true; fi
}
trap cleanup EXIT INT TERM
sudo -n rm -rf "$WORK/stage" "$WORK/esp"
rm -f "$WORK/disk.img" "$WORK/esp.img" "$WORK"/*.log "$WORK"/*.ppm "$WORK/mon.sock"
mkdir -p "$WORK"
STAGE="$WORK/stage"

log "install.sh --apply --fake -> $STAGE"
"$LUINOS_DIR/install.sh" --apply --fake --host "$HOST" --target "$STAGE" --esp "$WORK/esp" > "$WORK/install.log" 2>&1 || { tail -n 40 "$WORK/install.log" >&2; exit 1; }
if [ "$WORLD_KIND" = rescue ]; then
  CMDLINE=$(awk '/^\/LuinOS Rescue/{f=1} f && /^  cmdline: /{sub(/^  cmdline: /,""); print; exit}' "$WORK/install.log")
else
  CMDLINE=$(awk '/^\/LuinOS Native/{f=1} f && /^  cmdline: /{sub(/^  cmdline: /,""); print; exit}' "$WORK/install.log")
fi
[ -n "$CMDLINE" ] || { echo "rehearsal: no $WORLD_KIND cmdline in install.log" >&2; exit 1; }
PROFILES_LIST=$(readlink -f "$STAGE/@luinos/etc/luinos/store-profiles.list" 2>/dev/null || true)
[ -f "$PROFILES_LIST" ] || PROFILES_LIST="$STAGE/@luinos/var/lib/luin/current/etc/luinos/store-profiles.list"
STAGE1_CONF=$(readlink -f "$STAGE/@luinos/var/lib/luin/current/etc/luinos/stage1.conf")
DISK_UUID=$(awk -F '\t' '$1=="mount-blk" && $3=="/sysroot" {sub(/^UUID=/,"",$2); print $2; exit}' "$STAGE1_CONF")
ESP_UUID=$(awk -F '\t' '$3=="/sysroot/boot" {sub(/^UUID=/,"",$2); print $2; exit}' "$STAGE1_CONF")
log "disk uuid=$DISK_UUID esp uuid=$ESP_UUID"

SUBSET="bash-interactive coreutils util-linux shadow sudo openssh eudev kmod iproute2 nftables networkmanager dbus polkit seatd tomoe sysklogd chrony rush findutils gnugrep gnused gawk procps kbd ethtool openresolv btrfs-progs less rtkit nss-cacert tzdata iputils which strace ncurses graphics-drivers luin"
ROOTS="$WORK/roots.txt"
: > "$ROOTS"
for n in $SUBSET; do
  awk -F '\t' -v n="$n" '{split($2,kv,"="); if (kv[1]==n) print kv[2]}' "$PROFILES_LIST" >> "$ROOTS"
done
sed -n 's#^Kernel: .* modules=/luin/pkgs/\([^ ]*\)  firmware=/luin/pkgs/\([^/]*\)/lib/firmware#\1\n\2#p' "$WORK/install.log" >> "$ROOTS"
sort -u -o "$ROOTS" "$ROOTS"
LUIN_STORE_ROOT="$STORE" "$PROF_BIN/luin-store" store-closure $(cat "$ROOTS") | grep -v -- '-linux-firmware-' > "$WORK/closure.txt"
grep -rhoE '/luin/pkgs/[a-z0-9]{32}-[A-Za-z0-9_.+-]+' "$LUINOS_DIR" --include='*.luin' | sed 's#.*/##' | sort -u | while IFS= read -r bn; do
  [ -e "$STORE/pkgs/$bn" ] && printf '%s\n' "$bn"
done >> "$WORK/closure.txt"
sort -u -o "$WORK/closure.txt" "$WORK/closure.txt"
log "store subset: $(wc -l < "$ROOTS") roots, $(wc -l < "$WORK/closure.txt") closure paths"
rm -f "$STAGE/@luin/pkgs" "$STAGE/@luin/db"
mkdir -p "$STAGE/@luin/pkgs" "$STAGE/@luin/db"
while IFS= read -r bn; do
  cp -a --reflink=auto "$STORE/pkgs/$bn" "$STAGE/@luin/pkgs/$bn"
  cp -a --reflink=auto "$STORE/db/$bn" "$STAGE/@luin/db/$bn" 2>/dev/null || true
done < "$WORK/closure.txt"

KEY="$WORK/id_rehearsal"
rm -f "$KEY" "$KEY.pub"
"$PROF_BIN/ssh-keygen" -q -t ed25519 -N '' -C luinos-rehearsal -f "$KEY"
PW_HASH=$("$PROF_BIN/openssl" passwd -6 -salt luinosrh luinos-rehearsal)
P="$STAGE/@persist"
mkdir -p "$P/etc/ssh/authorized_keys.d" "$P/etc/NetworkManager/system-connections" "$P/secrets/password-hashes" "$P/home/y0usaf" "$P/var/log" "$P/root"
"$PROF_BIN/ssh-keygen" -q -t ed25519 -N '' -f "$P/etc/ssh/ssh_host_ed25519_key"
cp "$KEY.pub" "$P/etc/ssh/authorized_keys.d/y0usaf"
printf '%s\n' "$PW_HASH" > "$P/secrets/password-hashes/root"
printf '%s\n' "$PW_HASH" > "$P/secrets/password-hashes/y0usaf"
printf '%s\n' 0123456789abcdef0123456789abcdef > "$P/etc/machine-id"
for sv in @home @home-blank @dev @steam @pictures @dcim @music; do mkdir -p "$STAGE/$sv"; done
mkdir -p "$STAGE/@home/y0usaf" "$STAGE/@home-blank/y0usaf"
echo "previous boot" > "$STAGE/@home/y0usaf/OLD_HOME_MARKER"
FINIX_SRC=${FINIX_SRC:-$HOME/finix}
if [ -d "$FINIX_SRC/modules" ]; then
  mkdir -p "$P/home/y0usaf/finix"
  cp -a --reflink=auto "$FINIX_SRC/modules" "$P/home/y0usaf/finix/"
  [ -f "$FINIX_SRC/default.nix" ] && cp -a "$FINIX_SRC/default.nix" "$P/home/y0usaf/finix/"
fi

sudo -n chown -R 0:0 "$STAGE"
sudo -n chown -R 1001:100 "$STAGE/@home/y0usaf" "$STAGE/@home-blank/y0usaf" "$P/home/y0usaf" \
  "$STAGE/@dev" "$STAGE/@steam" "$STAGE/@pictures" "$STAGE/@dcim" "$STAGE/@music"
sudo -n chmod 0700 "$P/secrets" "$P/secrets/password-hashes" "$STAGE/@home-blank/y0usaf"
sudo -n chmod 0400 "$P/secrets/password-hashes/root" "$P/secrets/password-hashes/y0usaf"
sudo -n chmod 0600 "$P/etc/ssh/ssh_host_ed25519_key"

SIZE_KB=$(sudo -n du -sk "$STAGE" | awk '{print $1}')
truncate -s "$(( (SIZE_KB * 13 / 10 + 2097152) * 1024 ))" "$WORK/disk.img"
SUBVOL_ARGS=""
for sv in @luinos @luin @home @home-blank @persist @dev @steam @pictures @dcim @music; do SUBVOL_ARGS="$SUBVOL_ARGS --subvol rw:$sv"; done
log "mkfs.btrfs --rootdir (${SIZE_KB} KiB) -> $WORK/disk.img"
sudo -n "$PROF_BIN/mkfs.btrfs" -q -f -U "$DISK_UUID" -r "$STAGE" $SUBVOL_ARGS "$WORK/disk.img" > "$WORK/mkfs.log" 2>&1 || { cat "$WORK/mkfs.log" >&2; exit 1; }
sudo -n chown "$(id -u):$(id -g)" "$WORK/disk.img"
truncate -s 64M "$WORK/esp.img"
"$PROF_BIN/mkfs.vfat" -i "$(printf '%s' "$ESP_UUID" | tr -d -)" "$WORK/esp.img" > /dev/null
"$PROF_BIN/mmd" -i "$WORK/esp.img" ::/luinos
"$PROF_BIN/mcopy" -i "$WORK/esp.img" "$WORK/esp/luinos/kernel" "$WORK/esp/luinos/initrd" ::/luinos/

APPEND="$CMDLINE console=ttyS0,115200"
log "booting $WORLD_KIND world: $APPEND"
"$QEMU" -enable-kvm -cpu host -machine q35 -m 4096 -smp 4 \
  -kernel "$WORK/esp/luinos/kernel" -initrd "$WORK/esp/luinos/initrd" -append "$APPEND" \
  -drive "file=$WORK/disk.img,if=none,id=root,format=raw" -device nvme,drive=root,serial=luinosroot \
  -drive "file=$WORK/esp.img,if=none,id=esp,format=raw" -device nvme,drive=esp,serial=luinosesp \
  -netdev "user,id=n0,net=192.168.2.0/24,host=192.168.2.1,dhcpstart=192.168.2.28,hostfwd=tcp:127.0.0.1:$SSH_PORT-192.168.2.28:2222" -device e1000e,netdev=n0 \
  -device virtio-vga -display none \
  -monitor "unix:$WORK/mon.sock,server=on,wait=off" \
  -serial "file:$WORK/serial.log" -no-reboot &
QPID=$!

mon() { python3 - "$WORK/mon.sock" "$@" <<'PY'
import socket, sys, time
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); time.sleep(0.2); s.recv(65536)
for cmd in sys.argv[2:]:
    s.sendall((cmd + "\n").encode()); time.sleep(0.15)
    try: s.recv(65536)
    except Exception: pass
PY
}
type_line() {
  python3 - "$WORK/mon.sock" "$1" <<'PY'
import socket, sys, time
special = {" ": "spc", "-": "minus", ".": "dot", "/": "slash", ">": "shift-dot", "_": "shift-minus", "=": "equal", ":": "shift-semicolon"}
keys = [special.get(c) or ("shift-" + c.lower() if c.isupper() else c) for c in sys.argv[2]] + ["ret"]
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); time.sleep(0.2); s.recv(65536)
for k in keys:
    s.sendall(("sendkey " + k + "\n").encode()); time.sleep(0.08)
    try: s.recv(65536)
    except Exception: pass
PY
}
SSH="ssh -i $KEY -p $SSH_PORT -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes -o ConnectTimeout=5 -o LogLevel=ERROR y0usaf@127.0.0.1"
t0=$(date +%s); up=0
while [ $(( $(date +%s) - t0 )) -lt 240 ]; do
  kill -0 "$QPID" 2>/dev/null || break
  if $SSH true 2>/dev/null; then up=1; break; fi
  sleep 3
done
SSH_SECS=$(( $(date +%s) - t0 ))
RESULT="$WORK/result.txt"
: > "$RESULT"
r() { printf '%s\n' "$*" | tee -a "$RESULT"; }
if [ "$up" -ne 1 ]; then
  r "FAIL ssh never became reachable within ${SSH_SECS}s"
  tail -n 120 "$WORK/serial.log" | tr -d '\r' >&2
  exit 1
fi
r "OK sshd reachable via hostfwd 127.0.0.1:$SSH_PORT after ${SSH_SECS}s (key auth as y0usaf)"

$SSH 'sudo chvt 1' 2>/dev/null || true
sleep 1
mon "screendump $WORK/tty1-prompt.ppm"
type_line root; sleep 1; type_line luinos-rehearsal; sleep 3
type_line 'echo tty1-login-ok > /tmp/tty1-login-ok'; sleep 2
if $SSH 'test -f /tmp/tty1-login-ok' 2>/dev/null; then r "OK tty1 getty -> login(root) -> shell (marker /tmp/tty1-login-ok)"; else r "FAIL tty1 login marker missing"; fi
mon "screendump $WORK/tty1-after-login.ppm"

$SSH 'sudo -n true' 2>/dev/null && r "OK sudo via /run/wrappers (NOPASSWD)" || r "FAIL sudo for y0usaf"
NET=$($SSH 'ip -4 -br addr show scope global' 2>/dev/null || true)
printf '%s\n' "$NET" | grep -Eq '^(en|eth)[^ ]* +UP +[0-9]' && r "OK network: $(printf '%s' "$NET" | tr '\n' ' ')" || r "FAIL network: $NET"
$SSH 'test ! -e /home/y0usaf/OLD_HOME_MARKER && sudo -n test -e /btrfs/@home-lastboot/y0usaf/OLD_HOME_MARKER' 2>/dev/null \
  && r "OK @home rotated (old @home -> @home-lastboot, fresh @home from @home-blank)" || r "FAIL @home rotation"
$SSH 'test -d /run/booted-system/kernel-modules/lib/modules/$(uname -r) && test -d /run/booted-system/firmware' 2>/dev/null \
  && r "OK /run/booted-system/{kernel-modules,firmware} bound by stage 1" || r "FAIL /run/booted-system binds"
sleep 75
$SSH 'sudo -n /sbin/luinit-ctl status' > "$WORK/luinit-status.log" 2>&1 || true
$SSH 'sudo -n sh -c "cat /proc/cmdline; echo; lsmod | sort; echo; ls -l /dev/dri /run/opengl-driver 2>&1; echo; findmnt -rn -o TARGET,SOURCE,FSTYPE | grep -v -E \"^/(proc|sys|dev)\"; echo; ls -t /persist/luinos/ | head; echo; sudo -n btrfs subvolume list /btrfs"' > "$WORK/guest-facts.log" 2>&1 || true
for c in tty-tty1 tty-tty2 sshd udevd network-manager net-fallback dbus seatd persist-binds home-parents tmpfiles-wrappers shadow-passwords luin-home-y0usaf mod-nvidia mod-nvidia_drm gpu-ready tomoe-vt tomoe rescue-shell kmsg-recorder boot-breadcrumb; do
  line=$(awk -v c="$c" '$1==c' "$WORK/luinit-status.log" | head -n 1)
  r "cell $c: ${line:-<absent>}"
done
r "cells not running/done: $(awk 'NF>=2 && $2!="running" && $2!="stopped" {printf "%s(%s) ", $1, $2}' "$WORK/luinit-status.log")"
mon "sendkey ctrl-alt-f7"; sleep 2; mon "screendump $WORK/tty7-tomoe.ppm"
$SSH 'sudo -n sh -c "dmesg | grep -i -E \"tomoe|seat|drm|virtio_gpu|nvidia|luinit|exit\" | tail -n 60"' > "$WORK/guest-dmesg.log" 2>&1 || true
$SSH 'sudo -n luinit-ctl poweroff' >/dev/null 2>&1 || true
sleep 5
log "artifacts: $WORK/{result.txt,serial.log,luinit-status.log,guest-facts.log,guest-dmesg.log,*.ppm}"
grep -q '^FAIL' "$RESULT" && exit 1
exit 0
