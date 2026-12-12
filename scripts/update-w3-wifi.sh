#!/usr/bin/env bash
# Adds Broadcom BCM4330 Wi-Fi (SDIO 02d0:4330) to the W3-810 Linux stick made by make-w3-linux-usb.sh.
#  - kernel: brcmfmac driver as a module (incremental rebuild of the kernel already in ~/w3build)
#  - rootfs: firmware-brcm80211 + wireless-regdb, and a boot-time helper that copies this tablet's
#    Wi-Fi settings file (NVRAM) from the Windows driver on the internal storage, read-only
#  - removes xfce4-power-manager, which crashes because the battery cannot be read yet
#
# Usage: plug the stick into this laptop, then:  bash update-w3-wifi.sh /dev/sdX
# Log: ~/Downloads/w3-wifi-update-log.txt
set -euo pipefail
DEV="${1:-}"
W="$HOME/w3build"
KSRC="$W/linux-6.12.117"
LOG="$HOME/Downloads/w3-wifi-update-log.txt"
mkdir -p "$(dirname "$LOG")"
exec > >(tee -a "$LOG") 2>&1
echo "===== $(date) update-w3-wifi.sh $DEV ====="
die() { echo; echo "ERROR: $*"; echo "(log: $LOG)"; exit 1; }
step() { echo; echo "##### $* #####"; }

[ -n "$DEV" ] || die "usage: bash $0 /dev/sdX"
[ "$(lsblk -dno TRAN "$DEV")" = usb ] || die "$DEV is not a USB disk"
[ -f "$KSRC/arch/x86/boot/bzImage" ] || die "kernel build not found in $KSRC"
P1="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="W3BOOT"{print $1}')"
P2="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="W3ROOT"{print $1}')"
[ -b "$P1" ] && [ -b "$P2" ] || die "$DEV does not look like the W3 Linux stick (no W3BOOT/W3ROOT)"
sudo -v

step "1/4 adding the Broadcom Wi-Fi driver to the kernel (incremental build)"
cd "$KSRC"
scripts/config --file .config --module BRCMUTIL --module BRCMFMAC --enable BRCMFMAC_SDIO \
	--enable BRCMFMAC_PROTO_BCDC --enable WLAN_VENDOR_BROADCOM --enable CFG80211 --enable MMC
make ARCH=i386 olddefconfig
for o in WLAN_VENDOR_BROADCOM BRCMFMAC BRCMFMAC_SDIO BRCMUTIL; do
	printf '  %-22s %s\n' "$o" "$(grep -E "^(CONFIG_$o=|# CONFIG_$o is)" .config || echo MISSING)"
done
grep -q '^CONFIG_BRCMFMAC=m' .config || die "brcmfmac could not be enabled"
grep -q '^CONFIG_BRCMFMAC_SDIO=y' .config || die "brcmfmac SDIO support could not be enabled"
make ARCH=i386 -j"$(nproc)" bzImage modules
KREL="$(make -s ARCH=i386 kernelrelease)"
ls -l drivers/net/wireless/broadcom/brcm80211/brcmfmac/brcmfmac.ko* 2>/dev/null || true
cd "$W"

step "2/4 mounting the stick"
for p in $(lsblk -lnpo NAME "$DEV" | tail -n +2); do udisksctl unmount -b "$p" >/dev/null 2>&1 || sudo umount "$p" 2>/dev/null || true; done
R="$W/root"; B="$W/boot"; mkdir -p "$R" "$B"
sudo mount "$P2" "$R"
sudo mount -o uid="$(id -u)",gid="$(id -g)" "$P1" "$B"
cleanup() {
	for m in dev/pts dev proc sys run; do sudo umount -l "$R/$m" 2>/dev/null || true; done
	sudo umount "$B" 2>/dev/null || true; sudo umount "$R" 2>/dev/null || true
}
trap cleanup EXIT

step "3/4 installing kernel, modules, firmware and the settings-file helper"
cp "$B/w3/bzImage" "$B/w3/bzImage.before-wifi"
cp "$KSRC/arch/x86/boot/bzImage" "$B/w3/bzImage"
sudo rm -rf "$R/lib/modules/$KREL"
sudo make -s -C "$KSRC" ARCH=i386 INSTALL_MOD_PATH="$R" INSTALL_MOD_STRIP=1 modules_install
sudo cp "$KSRC/.config" "$R/boot/config-$KREL"

sudo tee "$R/usr/local/sbin/w3-wifi-nvram" >/dev/null <<'EOF'
#!/bin/sh
# Copies this tablet's BCM4330 Wi-Fi settings file (NVRAM) from the Windows driver store, read-only,
# then reloads the Wi-Fi driver. Report: /boot/efi/w3wifi.txt
DST=/lib/firmware/brcm/brcmfmac4330-sdio.txt
REP=/boot/efi/w3wifi.txt
exec >"$REP" 2>&1
echo "== $(date) w3-wifi-nvram"
if [ ! -s "$DST" ]; then
	M=/run/w3win; mkdir -p $M
	for p in /dev/mmcblk0p*; do
		mount -t ntfs3 -o ro "$p" $M 2>/dev/null || continue
		echo "-- searching $p"
		for d in "$M/Windows/System32/DriverStore/FileRepository" "$M/Windows/System32/drivers"; do
			[ -d "$d" ] || continue
			find "$d" -maxdepth 2 -type f -size -32k \( -iname '*.txt' -o -iname '*.nvm' -o -iname '*.nvram' -o -iname '*.cal' \) 2>/dev/null |
			while read -r f; do
				if grep -qiE '^(boardtype|sromrev)=' "$f" 2>/dev/null; then
					echo "candidate: $f ($(wc -c <"$f") bytes) $(grep -iE '^(boardtype|boardrev|sromrev)=' "$f" | tr -d '\r' | tr '\n' ' ')"
					echo "$f" >> /run/w3cand
				fi
			done
		done
		umount $M
	done
	if [ -s /run/w3cand ]; then
		# prefer a file that names the 4330 chip, else the first candidate
		best=""
		for p in /dev/mmcblk0p*; do
			mount -t ntfs3 -o ro "$p" $M 2>/dev/null || continue
			while read -r f; do
				[ -f "$f" ] || continue
				if [ -z "$best" ] || echo "$f" | grep -qi 4330; then best="$f"; fi
			done < /run/w3cand
			if [ -n "$best" ] && [ -f "$best" ]; then
				mkdir -p /lib/firmware/brcm
				tr -d '\r' < "$best" > "$DST"
				echo "copied: $best -> $DST"
			fi
			umount $M
			[ -s "$DST" ] && break
		done
		rm -f /run/w3cand
	else
		echo "no Wi-Fi settings file found in the Windows driver store"
	fi
fi
echo "-- firmware present:"; ls -l /lib/firmware/brcm/brcmfmac4330* 2>&1
modprobe -r brcmfmac 2>/dev/null; sleep 1; modprobe brcmfmac; sleep 8
echo "-- interfaces:"; ip -br link
echo "-- rfkill:"; rfkill list 2>&1
echo "-- brcm kernel messages:"; dmesg | grep -iE 'brcm|mmc2|sdio|cfg80211' | tail -40
sync
EOF
sudo chmod 755 "$R/usr/local/sbin/w3-wifi-nvram"
sudo tee "$R/etc/systemd/system/w3-wifi-nvram.service" >/dev/null <<'EOF'
[Unit]
Description=W3-810 Wi-Fi settings file from Windows driver, then load Broadcom Wi-Fi
After=local-fs.target systemd-udev-settle.service
Before=NetworkManager.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/w3-wifi-nvram

[Install]
WantedBy=multi-user.target
EOF

for m in dev dev/pts proc sys run; do sudo mount --bind "/$m" "$R/$m"; done
sudo cp /etc/resolv.conf "$R/etc/resolv.conf" 2>/dev/null || true
sudo chroot "$R" /bin/bash -e <<CHROOT
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
apt-get update
apt-get install -y --no-install-recommends firmware-brcm80211 wireless-regdb
apt-get purge -y xfce4-power-manager xfce4-power-manager-plugins || true
apt-get clean
depmod -a "$KREL"
systemctl enable w3-wifi-nvram.service
CHROOT

step "4/4 verifying"
sync
cmp "$KSRC/arch/x86/boot/bzImage" "$B/w3/bzImage"
sudo test -f "$R/lib/modules/$KREL/kernel/drivers/net/wireless/broadcom/brcm80211/brcmfmac/brcmfmac.ko" || die "brcmfmac module missing on the stick"
sudo ls -l "$R/lib/firmware/brcm/" | grep -i 4330 || die "BCM4330 firmware missing on the stick"
sudo test -L "$R/etc/systemd/system/multi-user.target.wants/w3-wifi-nvram.service" || die "helper service not enabled"
cleanup; trap - EXIT
echo
echo "DONE. Boot the tablet from the stick; Wi-Fi should appear in the network icon within a minute."
echo "If it does not, the report is saved on the stick as w3wifi.txt."
