#!/usr/bin/env bash
# Prepares the W3-810 stick for the install on the internal storage, and applies tuning fixes.
#  - rootfs: ntfs-3g (ntfsresize), gdisk (sgdisk), rsync; the installer w3-install-internal and its
#    service, which runs only from the boot entry "INSTALL Linux to internal storage"
#  - fixes: zram uses lzo-rle (the compressor this kernel's zram has); blueman-mechanism is started
#    on demand instead of at boot; the inspection report no longer runs at every boot
#  - boot menu: light CPU idle (C1) instead of idle=poll in every entry (tested: about 13% faster on
#    busy work, no freeze), an idle=poll fallback entry, and the INSTALL entry at the end
# No kernel rebuild. Usage: bash scripts/update-w3-internal.sh /dev/sdX
# Log: ~/Downloads/w3-internal-update-log.txt
set -euo pipefail
DEV="${1:-}"
W="$HOME/w3build"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/tune"
LOG="$HOME/Downloads/w3-internal-update-log.txt"
mkdir -p "$(dirname "$LOG")"
exec > >(tee -a "$LOG") 2>&1
echo "===== $(date) update-w3-internal.sh $DEV ====="
die() { echo; echo "ERROR: $*"; echo "(log: $LOG)"; exit 1; }
step() { echo; echo "##### $* #####"; }

[ -n "$DEV" ] || die "usage: bash $0 /dev/sdX"
[ "$(lsblk -dno TRAN "$DEV")" = usb ] || die "$DEV is not a USB disk"
for f in w3-install-internal w3-install-internal.service w3-inspect zramswap; do [ -f "$S/$f" ] || die "missing $S/$f"; done
P1="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="W3BOOT"{print $1}')"
P2="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="W3ROOT"{print $1}')"
[ -b "$P1" ] && [ -b "$P2" ] || die "$DEV does not look like the W3 Linux stick (no W3BOOT/W3ROOT)"
sudo -v

step "1/4 mounting the stick"
for p in $(lsblk -lnpo NAME "$DEV" | tail -n +2); do udisksctl unmount -b "$p" >/dev/null 2>&1 || sudo umount "$p" 2>/dev/null || true; done
R="$W/root"; B="$W/boot"; mkdir -p "$R" "$B"
sudo mount "$P2" "$R"
sudo mount -o uid="$(id -u)",gid="$(id -g)" "$P1" "$B"
cleanup() {
	for m in dev/pts dev proc sys run; do sudo umount -l "$R/$m" 2>/dev/null || true; done
	sudo umount "$B" 2>/dev/null || true; sudo umount "$R" 2>/dev/null || true
}
trap cleanup EXIT

step "2/4 installer, tools and fixes on the stick"
sudo install -m 755 "$S/w3-install-internal" "$R/usr/local/sbin/w3-install-internal"
sudo install -m 644 "$S/w3-install-internal.service" "$R/etc/systemd/system/w3-install-internal.service"
sudo install -m 755 "$S/w3-inspect" "$R/usr/local/sbin/w3-inspect"
sudo install -m 644 "$S/zramswap" "$R/etc/default/zramswap.w3"
for m in dev dev/pts proc sys run; do sudo mount --bind "/$m" "$R/$m"; done
sudo cp /etc/resolv.conf "$R/etc/resolv.conf" 2>/dev/null || true
sudo chroot "$R" /bin/bash -e <<'CHROOT'
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
apt-get update
apt-get install -y --no-install-recommends ntfs-3g gdisk rsync
apt-get clean
mv -f /etc/default/zramswap.w3 /etc/default/zramswap
systemctl enable w3-install-internal.service
systemctl disable w3-inspect.service blueman-mechanism.service || true
CHROOT

step "3/4 boot menu"
G="$B/EFI/BOOT/grub.cfg"
if ! grep -q 'INSTALL Linux to internal storage' "$G"; then
	cp "$G" "$G.before-c1"
	ARGS="$(sed -n '0,/^menuentry "W3 Linux (desktop)"/d; s/^ *linux \/w3\/bzImage //p' "$G.before-c1" | head -1)"
	[ -n "$ARGS" ] || die "could not read the desktop entry's kernel options from $G"
	C1="intel_idle.max_cstate=1 processor.max_cstate=1"
	POLL="${ARGS/intel_idle.max_cstate=1 processor.max_cstate=1/idle=poll}"
	NEW="${POLL/idle=poll/$C1}"
	# drop the idle test entry (its setting becomes the default), switch every entry to C1,
	# then add the idle=poll fallback and the install entry
	awk '/^menuentry "W3 Linux, CPU idle test/ { skip=1; next } skip { if (/^}/) skip=0; next } { print }' "$G.before-c1" |
		sed "s/ idle=poll / $C1 /" > "$G"
	cat >> "$G" <<EOF
menuentry "W3 Linux, old CPU idle (idle=poll), if the default freezes" {
  set gfxpayload=keep
  linux /w3/bzImage $POLL
}
menuentry "INSTALL Linux to internal storage (shrinks Windows to 30 GB)" {
  set gfxpayload=keep
  linux /w3/bzImage $NEW systemd.unit=multi-user.target w3install
}
EOF
fi
grep -E '^menuentry|linux ' "$G" | sed 's/root=PARTUUID=[^ ]* //'

step "4/4 verifying"
sync
for f in usr/local/sbin/w3-install-internal usr/sbin/ntfsresize usr/sbin/sgdisk usr/bin/rsync; do
	sudo test -x "$R/$f" || sudo test -x "$R/${f/usr\//}" || die "$f missing on the stick"
done
sudo test -L "$R/etc/systemd/system/multi-user.target.wants/w3-install-internal.service" || die "installer service not enabled"
grep -q '^ALGO=lzo-rle' "$R/etc/default/zramswap" || die "zram setting not applied"
[ "$(grep -c ' idle=poll ' "$G")" = 1 ] || die "unexpected idle=poll entries in the boot menu"
grep -q 'w3install' "$G" || die "install entry missing from the boot menu"
cleanup; trap - EXIT
echo
echo "DONE. Before installing, start Windows once and shut it down fully"
echo "(hold Shift while choosing Shut down), so its disk can be resized."
echo "Then boot the stick and choose the last entry, 'INSTALL Linux to internal storage'."
