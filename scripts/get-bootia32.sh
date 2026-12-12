#!/usr/bin/env bash
# Extracts the 32-bit UEFI GRUB loader (bootia32.efi, GRUB 2.12) from the official Mageia 10 Live Xfce
# i686 ISO. This is the loader the W3-810's 32-bit UEFI firmware is known to start.
# See docs/bootloader.md.
#
# Usage:  bash scripts/get-bootia32.sh /path/to/Mageia-10-Live-Xfce-i686.iso [output-file]
#         (default output: ~/Downloads/w3-bootia32.efi, which make-w3-linux-usb.sh looks for)
set -euo pipefail
ISO="${1:-}"
OUT="${2:-$HOME/Downloads/w3-bootia32.efi}"
ISO_SHA512=d7d2622ee8c89c57e1a3489f4a7f49676cb2bd07dfdb4f1b22755d6e2d180cf4cf9ce3dc07fa8ab4be344ea9b47f501b66c67f3b1e162cb11f868b51a656e774
EFI_SHA256=1ba009b5f91ebbc40ed046adb4c0d2baf835cdfd5d2a968bc61ac7e1a0c57db1
die() { echo "ERROR: $*" >&2; exit 1; }

[ -f "$ISO" ] || die "usage: bash $0 /path/to/Mageia-10-Live-Xfce-i686.iso [output-file]
download: https://www.mageia.org/en/downloads/  (Mageia 10, Live Xfce, 32-bit/i686)"
echo "Checking the ISO (SHA-512)..."
echo "$ISO_SHA512  $ISO" | sha512sum -c - || die "ISO checksum mismatch: not the Mageia 10 Live Xfce i686 image this was tested with"

LOOP="$(sudo losetup -f --show -P -r "$ISO")"
MNT="$(mktemp -d)"
cleanup() { sudo umount "$MNT" 2>/dev/null || true; rmdir "$MNT" 2>/dev/null || true; sudo losetup -d "$LOOP" 2>/dev/null || true; }
trap cleanup EXIT
sleep 1
ESP=""
for p in $(lsblk -lnpo NAME "$LOOP" | tail -n +2); do
	if [ "$(lsblk -no LABEL "$p")" = "MGAISO-ESP" ] || [ "$(lsblk -no FSTYPE "$p")" = "vfat" ]; then ESP="$p"; break; fi
done
[ -n "$ESP" ] || die "no EFI partition found inside the ISO"
sudo mount -o ro "$ESP" "$MNT"
SRC="$(find "$MNT" -ipath '*/efi/boot/bootia32.efi' | head -1)"
[ -n "$SRC" ] || die "bootia32.efi not found in the ISO's EFI partition"
mkdir -p "$(dirname "$OUT")"
cp "$SRC" "$OUT"
echo "$EFI_SHA256  $OUT" | sha256sum -c - || die "extracted loader differs from the one tested on the W3-810"
echo "OK: $OUT"
