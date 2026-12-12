#!/usr/bin/env bash
# W3-810 Wi-Fi diagnosis: rebuilds the Broadcom driver with its debug code (CONFIG_BRCMDBG, plus -DDEBUG
# for this driver only, which also makes it read the firmware back from the chip and compare),
# and installs the v3 Wi-Fi helper.
# Usage: plug the stick into this laptop, then:  bash scripts/update-w3-wifi-debug.sh /dev/sdX
# Log: ~/Downloads/w3-wifi-debug-update-log.txt
set -euo pipefail
DEV="${1:-}"
W="$HOME/w3build"
KSRC="$W/linux-6.12.117"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/wifi"          # helper + service
PD="$REPO/patches"      # 0100-0102
LOG="$HOME/Downloads/w3-wifi-debug-update-log.txt"
mkdir -p "$(dirname "$LOG")"
exec > >(tee -a "$LOG") 2>&1
echo "===== $(date) update-w3-wifi-debug.sh $DEV ====="
die() { echo; echo "ERROR: $*"; echo "(log: $LOG)"; exit 1; }
step() { echo; echo "##### $* #####"; }

[ -n "$DEV" ] || die "usage: bash $0 /dev/sdX"
[ "$(lsblk -dno TRAN "$DEV")" = usb ] || die "$DEV is not a USB disk"
[ -f "$KSRC/.config" ] || die "kernel build not found in $KSRC"
for f in w3-wifi-nvram w3-wifi-nvram.service; do [ -f "$S/$f" ] || die "missing $S/$f"; done
P1="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="W3BOOT"{print $1}')"
P2="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="W3ROOT"{print $1}')"
[ -b "$P1" ] && [ -b "$P2" ] || die "$DEV does not look like the W3 Linux stick (no W3BOOT/W3ROOT)"
sudo -v

step "1/3 rebuilding the Broadcom driver with its debug code"
cd "$KSRC"
scripts/config --file .config --enable BRCMDBG
make ARCH=i386 olddefconfig
grep -q '^CONFIG_BRCMDBG=y' .config || die "CONFIG_BRCMDBG could not be enabled"
# brcmf_dbg() messages and the firmware read-back check need DEBUG, for this driver only
BMK=drivers/net/wireless/broadcom/brcm80211/brcmfmac/Makefile
grep -q 'W3 diagnostic' "$BMK" || printf '\n# W3 diagnostic: driver debug messages and firmware read-back check\nccflags-y += -DDEBUG\n' >> "$BMK"
tail -3 "$BMK"
# W3 patches, applied in order and skipped if already applied:
#   0100 logs SOCRAM bank / PMU state before the nvram write (diagnostic, brcmfmac.w3diag)
#   0101 RAM write tests (diagnostic, brcmfmac.w3diag=3)
#   0102 THE FIX: start SDIO block-mode RAM transfers on a block boundary (brcmfmac.w3align, default 1)
BDIR=drivers/net/wireless/broadcom/brcm80211/brcmfmac
for pm in "0100-w3-brcmfmac-socram-diag.patch:sdio.c:static int brcmf_w3diag;" \
          "0101-w3-brcmfmac-write-tests.patch:sdio.c:brcmf_sdio_w3diag_wtests" \
          "0102-w3-brcmfmac-sdio-aligned-block-writes.patch:bcmsdh.c:brcmf_sdiod_ramxfer"; do
	WP="$PD/${pm%%:*}"; rest="${pm#*:}"; FILE="$BDIR/${rest%%:*}"; MARK="${rest#*:}"
	[ -f "$WP" ] || die "missing $WP"
	if grep -qF "$MARK" "$FILE"; then
		echo "$(basename "$WP") already applied"
	else
		patch -p1 --forward --dry-run -s < "$WP" >/dev/null 2>&1 || die "$(basename "$WP") does not apply"
		patch -p1 --forward -s < "$WP"; echo "applied $(basename "$WP")"
	fi
	grep -qF "$MARK" "$FILE" || die "$(basename "$WP") not in place after applying"
done
for o in BRCMDBG BRCMFMAC BRCMFMAC_SDIO DYNAMIC_DEBUG DEBUG_FS DEV_COREDUMP; do
	printf '  %-16s %s\n' "$o" "$(grep -E "^(CONFIG_$o=|# CONFIG_$o is)" .config || echo MISSING)"
done
make ARCH=i386 -j"$(nproc)" bzImage modules
KREL="$(make -s ARCH=i386 kernelrelease)"
cd "$W"

step "2/3 installing onto the stick"
for p in $(lsblk -lnpo NAME "$DEV" | tail -n +2); do udisksctl unmount -b "$p" >/dev/null 2>&1 || sudo umount "$p" 2>/dev/null || true; done
R="$W/root"; B="$W/boot"; mkdir -p "$R" "$B"
sudo mount "$P2" "$R"
sudo mount -o uid="$(id -u)",gid="$(id -g)" "$P1" "$B"
cleanup() { sudo umount "$B" 2>/dev/null || true; sudo umount "$R" 2>/dev/null || true; }
trap cleanup EXIT

grep -q 'w3wifidiag' "$B/EFI/BOOT/grub.cfg" || die "the stick's boot menu has no Wi-Fi diagnostic entry"
[ -f "$B/w3/bzImage.before-debug" ] || cp "$B/w3/bzImage" "$B/w3/bzImage.before-debug"
cp "$KSRC/arch/x86/boot/bzImage" "$B/w3/bzImage"
sudo rm -rf "$R/lib/modules/$KREL"
sudo make -s -C "$KSRC" ARCH=i386 INSTALL_MOD_PATH="$R" INSTALL_MOD_STRIP=1 modules_install
sudo chroot "$R" depmod -a "$KREL"
sudo cp "$KSRC/.config" "$R/boot/config-$KREL"
sudo install -m 755 "$S/w3-wifi-nvram" "$R/usr/local/sbin/w3-wifi-nvram"
sudo install -m 644 "$S/w3-wifi-nvram.service" "$R/etc/systemd/system/w3-wifi-nvram.service"
sudo ln -sf /etc/systemd/system/w3-wifi-nvram.service "$R/etc/systemd/system/multi-user.target.wants/w3-wifi-nvram.service"

step "3/3 verifying"
sync
cmp "$KSRC/arch/x86/boot/bzImage" "$B/w3/bzImage"
sudo cmp "$S/w3-wifi-nvram" "$R/usr/local/sbin/w3-wifi-nvram"
M="$R/lib/modules/$KREL/kernel/drivers/net/wireless/broadcom/brcm80211/brcmfmac/brcmfmac.ko"
sudo test -f "$M" || die "brcmfmac module missing"
N="$(sudo strings "$M" | grep -c 'Downloaded RAM image is corrupted' || true)"
[ "$N" -ge 1 ] || die "installed brcmfmac lacks the debug code"
N="$(sudo strings "$M" | grep -c 'W3DIAG wtest' || true)"
[ "$N" -ge 1 ] || die "installed brcmfmac lacks the W3 write-test patch"
N="$(sudo strings "$M" | grep -c 'w3align' || true)"
[ "$N" -ge 1 ] || die "installed brcmfmac lacks the aligned-transfer fix (0102)"
sudo grep -q 'w3-wifi-nvram v4' "$R/usr/local/sbin/w3-wifi-nvram" || die "helper on the stick is not v4"
sudo cmp "$S/w3-wifi-nvram.service" "$R/etc/systemd/system/w3-wifi-nvram.service" || die "service file on the stick differs"
echo "brcmfmac debug build with the W3 fix (0102) and diagnostics (0100, 0101) installed ($KREL)"
cleanup; trap - EXIT
echo
echo "DONE. On the tablet choose 'W3 Linux, Wi-Fi DIAGNOSTIC'. After the desktop appears, wait 5 minutes,"
echo "then shut down and bring the stick back: w3wifi-debug.txt and the w3diag folder on the boot partition."
