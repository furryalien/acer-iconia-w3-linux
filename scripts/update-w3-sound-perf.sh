#!/usr/bin/env bash
# Sound and speed for the W3-810 Linux stick.
#  - kernel: USB sound cards (snd-usb-audio) and compressed RAM swap (zram) as modules
#  - sound: PipeWire with PulseAudio compatibility and Bluetooth audio (headphones, speakers),
#           volume control (pavucontrol) and the Xfce panel volume plugin
#  - speed: zram swap, journal in RAM, small write-back batches for the USB stick, no background
#           apt runs, no wait-for-network at boot, window compositor off (software rendering)
#  - boot menu: a test entry that replaces idle=poll with light CPU idle (C1)
#  - a read-only inspection report (internal partition 5, internal EFI partition, CPU, disk speeds)
#    to plan the install on the internal storage: /boot/efi/w3inspect.txt
#
# Usage: plug the stick into this laptop, then:  bash scripts/update-w3-sound-perf.sh /dev/sdX
# Log: ~/Downloads/w3-sound-perf-update-log.txt
set -euo pipefail
DEV="${1:-}"
W="$HOME/w3build"
KSRC="$W/linux-6.12.117"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/tune"
LOG="$HOME/Downloads/w3-sound-perf-update-log.txt"
mkdir -p "$(dirname "$LOG")"
exec > >(tee -a "$LOG") 2>&1
echo "===== $(date) update-w3-sound-perf.sh $DEV ====="
die() { echo; echo "ERROR: $*"; echo "(log: $LOG)"; exit 1; }
step() { echo; echo "##### $* #####"; }

[ -n "$DEV" ] || die "usage: bash $0 /dev/sdX"
[ "$(lsblk -dno TRAN "$DEV")" = usb ] || die "$DEV is not a USB disk"
[ -f "$KSRC/.config" ] || die "kernel build not found in $KSRC"
for f in w3-inspect w3-inspect.service w3-session-tune w3-session-tune.desktop 90-w3-tune.conf journald-w3.conf zramswap; do
	[ -f "$S/$f" ] || die "missing $S/$f"
done
P1="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="W3BOOT"{print $1}')"
P2="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="W3ROOT"{print $1}')"
[ -b "$P1" ] && [ -b "$P2" ] || die "$DEV does not look like the W3 Linux stick (no W3BOOT/W3ROOT)"
sudo -v

step "1/5 kernel: USB sound and zram (incremental build)"
cd "$KSRC"
scripts/config --file .config --enable SND_USB --module SND_USB_AUDIO \
	--module ZRAM --module CRYPTO_LZ4 --module CRYPTO_LZO
make ARCH=i386 olddefconfig
for o in SND SND_USB SND_USB_AUDIO ZRAM ZSMALLOC CRYPTO_LZ4 X86_INTEL_PSTATE X86_ACPI_CPUFREQ INTEL_IDLE; do
	printf '  %-18s %s\n' "$o" "$(grep -E "^(CONFIG_$o=|# CONFIG_$o is)" .config || echo MISSING)"
done
grep -q '^CONFIG_SND_USB_AUDIO=m' .config || die "USB sound could not be enabled"
grep -q '^CONFIG_ZRAM=m' .config || die "zram could not be enabled"
make ARCH=i386 -j"$(nproc)" bzImage modules
KREL="$(make -s ARCH=i386 kernelrelease)"
cd "$W"

step "2/5 mounting the stick"
for p in $(lsblk -lnpo NAME "$DEV" | tail -n +2); do udisksctl unmount -b "$p" >/dev/null 2>&1 || sudo umount "$p" 2>/dev/null || true; done
R="$W/root"; B="$W/boot"; mkdir -p "$R" "$B"
sudo mount "$P2" "$R"
sudo mount -o uid="$(id -u)",gid="$(id -g)" "$P1" "$B"
cleanup() {
	for m in dev/pts dev proc sys run; do sudo umount -l "$R/$m" 2>/dev/null || true; done
	sudo umount "$B" 2>/dev/null || true; sudo umount "$R" 2>/dev/null || true
}
trap cleanup EXIT

step "3/5 kernel, modules, tuning files, inspection report"
[ -f "$B/w3/bzImage.before-sound" ] || cp "$B/w3/bzImage" "$B/w3/bzImage.before-sound"
cp "$KSRC/arch/x86/boot/bzImage" "$B/w3/bzImage"
sudo rm -rf "$R/lib/modules/$KREL"
sudo make -s -C "$KSRC" ARCH=i386 INSTALL_MOD_PATH="$R" INSTALL_MOD_STRIP=1 modules_install
sudo cp "$KSRC/.config" "$R/boot/config-$KREL"
sudo install -m 755 "$S/w3-inspect" "$R/usr/local/sbin/w3-inspect"
sudo install -m 644 "$S/w3-inspect.service" "$R/etc/systemd/system/w3-inspect.service"
sudo install -m 755 "$S/w3-session-tune" "$R/usr/local/bin/w3-session-tune"
sudo install -m 644 "$S/w3-session-tune.desktop" "$R/etc/xdg/autostart/w3-session-tune.desktop"
sudo install -m 644 "$S/90-w3-tune.conf" "$R/etc/sysctl.d/90-w3-tune.conf"
sudo install -d "$R/etc/systemd/journald.conf.d"
sudo install -m 644 "$S/journald-w3.conf" "$R/etc/systemd/journald.conf.d/w3.conf"

# boot menu: CPU idle test entry, placed second (after the normal desktop entry)
G="$B/EFI/BOOT/grub.cfg"
if ! grep -q 'CPU idle test' "$G"; then
	cp "$G" "$G.before-idle-test"
	ARGS="$(sed -n '0,/^menuentry "W3 Linux (desktop)"/d; s/^ *linux \/w3\/bzImage //p' "$G" | head -1)"
	[ -n "$ARGS" ] || die "could not read the desktop entry's kernel options from $G"
	TEST="${ARGS/idle=poll/intel_idle.max_cstate=1 processor.max_cstate=1}"
	awk -v args="$TEST" '
		{ print }
		/^menuentry "W3 Linux \(desktop\)"/ { inentry=1 }
		inentry && /^}/ { inentry=0
			print "menuentry \"W3 Linux, CPU idle test (light idle instead of idle=poll; may freeze)\" {"
			print "  set gfxpayload=keep"
			print "  linux /w3/bzImage " args
			print "}" }' "$G.before-idle-test" > "$G"
fi
grep -A2 'CPU idle test' "$G"

for m in dev dev/pts proc sys run; do sudo mount --bind "/$m" "$R/$m"; done
sudo cp /etc/resolv.conf "$R/etc/resolv.conf" 2>/dev/null || true

step "4/5 installing PipeWire (with Bluetooth audio) and zram, turning off background work"
sudo install -m 644 "$S/zramswap" "$R/etc/default/zramswap.w3"
sudo chroot "$R" /bin/bash -e <<CHROOT
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
apt-get update
apt-get install -y --no-install-recommends pipewire pipewire-pulse pipewire-alsa wireplumber \
	libspa-0.2-bluetooth pavucontrol xfce4-pulseaudio-plugin pulseaudio-utils zram-tools
apt-get clean
mv -f /etc/default/zramswap.w3 /etc/default/zramswap
depmod -a "$KREL"
systemctl enable zramswap.service w3-inspect.service
# background package updates and the wait for the network slow every boot on this machine
systemctl disable apt-daily.timer apt-daily-upgrade.timer NetworkManager-wait-online.service || true
systemctl mask apt-daily.service apt-daily-upgrade.service
# PipeWire runs in each user's session
systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service || true
CHROOT

step "5/5 verifying"
sync
cmp "$KSRC/arch/x86/boot/bzImage" "$B/w3/bzImage"
MD="$R/lib/modules/$KREL/kernel"
for k in sound/usb/snd-usb-audio.ko drivers/block/zram/zram.ko drivers/bluetooth/hci_uart.ko drivers/tty/serial/8250/8250_clv.ko; do
	sudo test -f "$MD/$k" || die "module $k missing on the stick"
done
sudo chroot "$R" dpkg-query -W pipewire pipewire-pulse wireplumber libspa-0.2-bluetooth pavucontrol zram-tools
sudo test -L "$R/etc/systemd/system/multi-user.target.wants/w3-inspect.service" || die "inspection service not enabled"
grep -q 'CPU idle test' "$B/EFI/BOOT/grub.cfg" || die "idle test entry missing from the boot menu"
cleanup; trap - EXIT
echo
echo "DONE. On the tablet:"
echo " 1. Boot the normal desktop entry, use it for 2-3 minutes, then shut down."
echo "    (report: w3inspect.txt on the stick)"
echo " 2. Boot the second entry, 'CPU idle test', and use it for a few minutes. If it freezes, hold the"
echo "    power button and note when it froze. (report: w3inspect-idle.txt)"
