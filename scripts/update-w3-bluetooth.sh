#!/usr/bin/env bash
# Adds Bluetooth (BCM4330, ACPI BCM2E12 on the Cloverview UART \_SB.URT0) to the W3-810 Linux stick.
#  - kernel: 0200 Cloverview UART driver (ACPI INT33BC, new), 0201 hci_bcm options for this tablet,
#            serial device bus + Bluetooth (hci_uart with Broadcom support) as modules
#  - rootfs: bluez + blueman, and a boot-time helper that copies the Bluetooth patch file (.hcd) from
#            the Windows driver on the internal storage (read-only), brings the controller up trying a
#            short ladder of settings, and writes a report to the stick (w3bt.txt)
#  - rootfs: a gentler background scan for paired devices, so Bluetooth does not stall Wi-Fi (w3-wifi-tune)
#
# Usage: plug the stick into this laptop, then:  bash scripts/update-w3-bluetooth.sh /dev/sdX
# Log: ~/Downloads/w3-bt-update-log.txt
set -euo pipefail
DEV="${1:-}"
W="$HOME/w3build"
KSRC="$W/linux-6.12.117"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/bluetooth"     # helper, service, modprobe config
PD="$REPO/patches"      # 0200, 0201
LOG="$HOME/Downloads/w3-bt-update-log.txt"
mkdir -p "$(dirname "$LOG")"
exec > >(tee -a "$LOG") 2>&1
echo "===== $(date) update-w3-bluetooth.sh $DEV ====="
die() { echo; echo "ERROR: $*"; echo "(log: $LOG)"; exit 1; }
step() { echo; echo "##### $* #####"; }

[ -n "$DEV" ] || die "usage: bash $0 /dev/sdX"
[ "$(lsblk -dno TRAN "$DEV")" = usb ] || die "$DEV is not a USB disk"
[ -f "$KSRC/.config" ] || die "kernel build not found in $KSRC"
for f in w3-bt-setup w3-bt-setup.service w3-bt.conf; do [ -f "$S/$f" ] || die "missing $S/$f"; done
[ -f "$REPO/wifi/w3-wifi-tune.sh" ] || die "missing $REPO/wifi/w3-wifi-tune.sh"
P1="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="W3BOOT"{print $1}')"
P2="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="W3ROOT"{print $1}')"
[ -b "$P1" ] && [ -b "$P2" ] || die "$DEV does not look like the W3 Linux stick (no W3BOOT/W3ROOT)"
sudo -v

step "1/5 applying the W3 Bluetooth kernel patches"
cd "$KSRC"
#   0200 Cloverview HSU UART driver for ACPI INT33BC (new file 8250_clv.c)
#   0201 hci_bcm: w3_gpios / w3_no_irq / w3_oper_speed options and resource logging
for pm in "0200-w3-serial-8250-cloverview-hsu.patch:drivers/tty/serial/8250/Makefile:CONFIG_SERIAL_8250_CLV" \
          "0201-w3-hci-bcm-w3-options.patch:drivers/bluetooth/hci_bcm.c:w3_no_irq"; do
	WP="$PD/${pm%%:*}"; rest="${pm#*:}"; FILE="${rest%%:*}"; MARK="${rest#*:}"
	[ -f "$WP" ] || die "missing $WP"
	if grep -qF "$MARK" "$FILE"; then
		echo "$(basename "$WP") already applied"
	else
		patch -p1 --forward --dry-run -s < "$WP" >/dev/null 2>&1 || die "$(basename "$WP") does not apply"
		patch -p1 --forward -s < "$WP"; echo "applied $(basename "$WP")"
	fi
	grep -qF "$MARK" "$FILE" || die "$(basename "$WP") not in place after applying"
done

step "2/5 enabling the UART, serial device bus and Bluetooth, and building"
scripts/config --file .config \
	--enable SERIAL_DEV_BUS --enable SERIAL_DEV_CTRL_TTYPORT --module SERIAL_8250_CLV \
	--set-val SERIAL_8250_RUNTIME_UARTS 8 \
	--module BT --enable BT_BREDR --enable BT_LE --module BT_RFCOMM --enable BT_RFCOMM_TTY \
	--module BT_BNEP --enable BT_BNEP_MC_FILTER --enable BT_BNEP_PROTO_FILTER --module BT_HIDP \
	--module BT_HCIUART --enable BT_HCIUART_SERDEV --enable BT_HCIUART_H4 --enable BT_HCIUART_BCM \
	--module BT_BCM --module UHID
make ARCH=i386 olddefconfig
for o in SERIAL_DEV_BUS SERIAL_DEV_CTRL_TTYPORT SERIAL_8250_CLV SERIAL_8250_RUNTIME_UARTS BT BT_BREDR BT_LE \
         BT_HCIUART BT_HCIUART_SERDEV BT_HCIUART_BCM BT_BCM BT_RFCOMM BT_HIDP UHID GPIO_CLOVERVIEW; do
	printf '  %-26s %s\n' "$o" "$(grep -E "^(CONFIG_$o=|# CONFIG_$o is)" .config || echo MISSING)"
done
grep -q '^CONFIG_SERIAL_DEV_BUS=y' .config || die "serial device bus could not be enabled"
grep -q '^CONFIG_SERIAL_DEV_CTRL_TTYPORT=y' .config || die "serial device TTY port controller could not be enabled"
grep -q '^CONFIG_SERIAL_8250_CLV=m' .config || die "the Cloverview UART driver could not be enabled"
grep -q '^CONFIG_BT_HCIUART_BCM=y' .config || die "Broadcom Bluetooth UART support could not be enabled"
make ARCH=i386 -j"$(nproc)" bzImage modules
KREL="$(make -s ARCH=i386 kernelrelease)"
ls -l drivers/tty/serial/8250/8250_clv.ko drivers/bluetooth/hci_uart.ko drivers/bluetooth/btbcm.ko
cd "$W"

step "3/5 mounting the stick"
for p in $(lsblk -lnpo NAME "$DEV" | tail -n +2); do udisksctl unmount -b "$p" >/dev/null 2>&1 || sudo umount "$p" 2>/dev/null || true; done
R="$W/root"; B="$W/boot"; mkdir -p "$R" "$B"
sudo mount "$P2" "$R"
sudo mount -o uid="$(id -u)",gid="$(id -g)" "$P1" "$B"
cleanup() {
	for m in dev/pts dev proc sys run; do sudo umount -l "$R/$m" 2>/dev/null || true; done
	sudo umount "$B" 2>/dev/null || true; sudo umount "$R" 2>/dev/null || true
}
trap cleanup EXIT

step "4/5 installing kernel, modules, bluez and the Bluetooth helper"
[ -f "$B/w3/bzImage.before-bt" ] || cp "$B/w3/bzImage" "$B/w3/bzImage.before-bt"
cp "$KSRC/arch/x86/boot/bzImage" "$B/w3/bzImage"
sudo rm -rf "$R/lib/modules/$KREL"
sudo make -s -C "$KSRC" ARCH=i386 INSTALL_MOD_PATH="$R" INSTALL_MOD_STRIP=1 modules_install
sudo cp "$KSRC/.config" "$R/boot/config-$KREL"
sudo install -m 755 "$S/w3-bt-setup" "$R/usr/local/sbin/w3-bt-setup"
sudo install -m 644 "$S/w3-bt-setup.service" "$R/etc/systemd/system/w3-bt-setup.service"
sudo install -m 644 "$S/w3-bt.conf" "$R/etc/modprobe.d/w3-bt.conf"

for m in dev dev/pts proc sys run; do sudo mount --bind "/$m" "$R/$m"; done
sudo cp /etc/resolv.conf "$R/etc/resolv.conf" 2>/dev/null || true
sudo chroot "$R" /bin/bash -e <<CHROOT
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
apt-get update
apt-get install -y --no-install-recommends bluez blueman rfkill
apt-get clean
depmod -a "$KREL"
systemctl enable w3-bt-setup.service bluetooth.service
CHROOT
# Listen less often for paired Bluetooth LE devices that are away: the radio is shared, and Wi-Fi reception
# collapses otherwise (docs/wifi-bcm4330.md)
sudo install -m 755 "$REPO/wifi/w3-wifi-tune.sh" "$R/usr/local/sbin/w3-wifi-tune"
sudo bash "$REPO/wifi/w3-wifi-tune.sh" config "$R" || die "Bluetooth scan interval not set"

step "5/5 verifying"
sync
cmp "$KSRC/arch/x86/boot/bzImage" "$B/w3/bzImage"
MD="$R/lib/modules/$KREL/kernel"
for k in drivers/tty/serial/8250/8250_clv.ko drivers/bluetooth/hci_uart.ko drivers/bluetooth/btbcm.ko net/bluetooth/bluetooth.ko; do
	sudo test -f "$MD/$k" || sudo test -f "$MD/$k.xz" || sudo test -f "$MD/$k.zst" || die "module $k missing on the stick"
done
# (grep -a on the file itself: "strings | grep -q" fails under pipefail when grep exits early)
sudo grep -qa 'w3_no_irq' "$MD/drivers/bluetooth/hci_uart.ko" || die "hci_uart on the stick lacks the W3 options"
sudo grep -qa 'INT33BC' "$MD/drivers/tty/serial/8250/8250_clv.ko" || die "8250_clv on the stick lacks the INT33BC match"
sudo chroot "$R" dpkg-query -W bluez blueman
sudo grep -qE '^ScanIntervalAutoConnect=[0-9]+$' "$R/etc/bluetooth/main.conf" || die "Bluetooth scan interval not set"
sudo test -L "$R/etc/systemd/system/multi-user.target.wants/w3-bt-setup.service" || die "Bluetooth helper not enabled"
grep -q 'w3wifi' "$B/EFI/BOOT/grub.cfg" && echo "boot menu unchanged (the normal desktop entry is fine)"
cleanup; trap - EXIT
echo
echo "DONE. Boot the tablet from the stick (normal desktop entry) and wait about two minutes."
echo "Bluetooth appears as the blue icon in the panel. Either way, the report is saved on the stick"
echo "as w3bt.txt (EFI partition, W3BOOT), with the Windows Bluetooth driver files under w3diag/bt/."
