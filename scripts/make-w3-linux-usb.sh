#!/usr/bin/env bash
# Acer Iconia W3-810 (Atom Z2760 "Clover Trail", 32-bit UEFI): bootable Debian 12 i386 USB stick
# with the ElitePad 900 project's patched kernel 6.12.117 (USB host mode, GPIO INT33B2, I2C INT33B1,
# SDIO 1.8 V, SCU reset) and a light Xfce desktop with an on-screen keyboard (Onboard, which pops up on
# text fields) and an SSH server (keys only: this laptop's public key, if it has one).
#
# Usage:  bash make-w3-linux-usb.sh /dev/sdX        (USB stick, 8 GB or larger; EVERYTHING ON IT IS ERASED)
# Needs internet and your sudo password. Takes about an hour; the long parts need no input.
# Log: ~/Downloads/w3-build-log.txt   Work folder: ~/w3build (re-running skips finished steps)
set -euo pipefail

DEV="${1:-}"
DL="$HOME/Downloads"
W="$HOME/w3build"
LOG="$DL/w3-build-log.txt"
KVER=6.12.117
KTAR="linux-$KVER.tar.xz"
KURL="https://cdn.kernel.org/pub/linux/kernel/v6.x"
REPO="https://github.com/servidorjarvis1-svg/elitepad-900-linux.git"
REPO_COMMIT=bb8adbf
LOADER="${W3_LOADER:-$DL/w3-bootia32.efi}"   # see docs/bootloader.md
LOADER_SHA=1ba009b5f91ebbc40ed046adb4c0d2baf835cdfd5d2a968bc61ac7e1a0c57db1
SUITE=bookworm
MIRROR=http://deb.debian.org/debian
USERNAME=w3
USERPASS=w3810
W3REPO="$(cd "$(dirname "$0")/.." && pwd)"   # this repository (onboard/, ssh/)

mkdir -p "$W" "$DL"
exec > >(tee -a "$LOG") 2>&1
echo "===== $(date) make-w3-linux-usb.sh $DEV ====="
die() { echo; echo "ERROR: $*"; echo "(full log: $LOG)"; exit 1; }
step() { echo; echo "##### $* #####"; }

# ---------- checks, and the one question, up front ----------
[ -n "$DEV" ] || die "usage: bash $0 /dev/sdX   (find it with: lsblk -o NAME,SIZE,TRAN,MODEL)"
[ -b "$DEV" ] || die "$DEV is not a block device"
[ "$(lsblk -dno TYPE "$DEV")" = disk ] || die "give the whole disk (e.g. /dev/sda), not a partition"
[ "$(lsblk -dno TRAN "$DEV")" = usb ] || die "$DEV is not a USB disk. Refusing."
findmnt -rno SOURCE / | grep -q "^/dev/$(basename "$DEV")" && die "$DEV holds your running system. Refusing."
[ "$(lsblk -bdno SIZE "$DEV")" -ge 7000000000 ] || die "stick is smaller than 8 GB"
[ -f "$LOADER" ] || die "missing $LOADER (the boot loader the tablet accepts)"
echo "$LOADER_SHA  $LOADER" | sha256sum -c - || die "boot loader file is corrupt"

lsblk -o NAME,SIZE,TRAN,MODEL,FSTYPE,LABEL "$DEV"
read -r -p "This will ERASE everything on $DEV shown above (after the kernel is built). Type YES: " ok
[ "$ok" = YES ] || die "cancelled"
sudo -v
( while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done ) 2>/dev/null &

# ---------- 1. tools ----------
step "1/7 installing build tools"
sudo apt-get update -qq
sudo apt-get install -y build-essential flex bison bc libelf-dev libssl-dev git curl xz-utils patch \
	debootstrap debian-archive-keyring dosfstools e2fsprogs util-linux cpio kmod

# ---------- 2. kernel source + ElitePad patches ----------
cd "$W"
if [ ! -f "linux-$KVER/arch/x86/boot/bzImage" ]; then
	step "2/7 downloading kernel $KVER and the ElitePad patches"
	if [ ! -f "$KTAR" ]; then
		curl -fL --retry 3 -o "$KTAR.part" "$KURL/$KTAR"
		mv "$KTAR.part" "$KTAR"
	fi
	curl -fsSL --retry 3 -o sha256sums.asc "$KURL/sha256sums.asc"
	grep " $KTAR\$" sha256sums.asc | sha256sum -c - || die "kernel download checksum mismatch (delete $W/$KTAR and re-run)"
	[ -d elitepad ] || git clone "$REPO" elitepad
	git -C elitepad checkout -q "$REPO_COMMIT"

	rm -rf "linux-$KVER"
	tar xf "$KTAR"
	cd "linux-$KVER"
	for p in ../elitepad/kernel/6.12/patches/*.patch; do
		echo "patch: $(basename "$p")"
		patch -p1 --forward --dry-run -s < "$p" >/dev/null || die "patch $(basename "$p") does not apply to $KVER"
		patch -p1 --forward -s < "$p"
	done

	step "3/7 configuring and building the kernel (the long part, roughly 20-60 min)"
	cp ../elitepad/kernel/6.12/config-$KVER-elitepad .config
	C="scripts/config --file .config"
	# Wi-Fi as modules so its firmware can load from the root filesystem after boot
	$C --module ATH6KL --module ATH6KL_SDIO
	# things the Debian/systemd userspace expects
	$C --enable CGROUPS --enable FHANDLE --enable AUTOFS_FS --enable TMPFS --enable TMPFS_POSIX_ACL \
	   --enable INOTIFY_USER --enable UNIX --enable PACKET --enable DEVTMPFS --enable DEVTMPFS_MOUNT \
	   --enable EXT4_FS --enable EXT4_FS_POSIX_ACL --enable VFAT_FS --enable USB_STORAGE \
	   --enable CFG80211 --enable MAC80211 --enable RFKILL --enable INPUT_UINPUT --enable HID_MULTITOUCH \
	   --enable I2C_HID_ACPI --disable PINCTRL_BAYTRAIL \
	   --enable SCSI --enable BLK_DEV_SD --enable EFI_PARTITION --enable USB_EHCI_HCD --enable USB_EHCI_HCD_PLATFORM
	make ARCH=i386 olddefconfig
	for o in USB_EHCI_HCD_PLATFORM BLK_DEV_SD GPIO_CLOVERVIEW I2C_DESIGNWARE_PLATFORM I2C_HID_ACPI MMC_SDHCI_ACPI USB_STORAGE EXT4_FS PINCTRL_BAYTRAIL ATH6KL_SDIO; do
		printf '  %-26s %s\n' "$o" "$(grep -E "^(CONFIG_$o=|# CONFIG_$o is)" .config || echo MISSING)"
	done
	for o in GPIO_CLOVERVIEW USB_EHCI_HCD_PLATFORM USB_STORAGE BLK_DEV_SD EXT4_FS; do
		grep -q "^CONFIG_$o=y" .config || die "CONFIG_$o is not built in; the stick could not boot"
	done
	make ARCH=i386 -j"$(nproc)" bzImage modules
	cd "$W"
else
	step "2-3/7 kernel already built, skipping"
fi
KREL="$(make -s -C "linux-$KVER" ARCH=i386 kernelrelease)"
echo "kernel release: $KREL"

# ---------- 4. partition the stick ----------
step "4/7 partitioning $DEV (256 MB boot + Linux)"
for p in $(lsblk -lnpo NAME "$DEV" | tail -n +2); do sudo umount "$p" 2>/dev/null || true; done
sudo wipefs -a "$DEV"
printf 'label: gpt\nsize=256MiB, type=U, name="W3BOOT"\ntype=L, name="W3ROOT"\n' | sudo sfdisk "$DEV"
sudo partprobe "$DEV" 2>/dev/null || true
sleep 3
P1="$(lsblk -lnpo NAME "$DEV" | sed -n 2p)"
P2="$(lsblk -lnpo NAME "$DEV" | sed -n 3p)"
[ -b "$P1" ] && [ -b "$P2" ] || die "partitions not found"
sudo mkfs.vfat -F 32 -n W3BOOT "$P1"
sudo mkfs.ext4 -F -L W3ROOT "$P2"
PARTUUID="$(sudo blkid -s PARTUUID -o value "$P2")"
[ -n "$PARTUUID" ] || die "no PARTUUID for $P2"
echo "root partition $P2 PARTUUID=$PARTUUID"

R="$W/root"; B="$W/boot"
mkdir -p "$R" "$B"
sudo mount "$P2" "$R"
sudo mount -o uid="$(id -u)",gid="$(id -g)" "$P1" "$B"
cleanup() {
	for m in dev/pts dev proc sys run; do sudo umount -l "$R/$m" 2>/dev/null || true; done
	sudo umount "$B" 2>/dev/null || true
	sudo umount "$R" 2>/dev/null || true
}
trap cleanup EXIT

# ---------- 5. Debian 12 i386 base system ----------
step "5/7 installing Debian 12 (32-bit) onto the stick (downloads ~600 MB)"
sudo debootstrap --arch=i386 --keyring=/usr/share/keyrings/debian-archive-keyring.gpg \
	--include=locales,sudo,systemd-sysv,dbus,kmod,udev,ca-certificates "$SUITE" "$R" "$MIRROR"

sudo tee "$R/etc/apt/sources.list" >/dev/null <<EOF
deb $MIRROR $SUITE main contrib non-free non-free-firmware
deb $MIRROR $SUITE-updates main contrib non-free non-free-firmware
deb http://security.debian.org/debian-security $SUITE-security main contrib non-free non-free-firmware
EOF
echo w3-810 | sudo tee "$R/etc/hostname" >/dev/null
printf '127.0.0.1 localhost\n127.0.1.1 w3-810\n' | sudo tee "$R/etc/hosts" >/dev/null
sudo tee "$R/etc/fstab" >/dev/null <<EOF
PARTUUID=$PARTUUID  /          ext4  defaults,noatime  0 1
LABEL=W3BOOT         /boot/efi  vfat  defaults,umask=0077,nofail  0 2
EOF
for m in dev dev/pts proc sys run; do sudo mount --bind "/$m" "$R/$m"; done

sudo chroot "$R" /bin/bash -e <<CHROOT
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
echo 'en_US.UTF-8 UTF-8' > /etc/locale.gen; locale-gen; update-locale LANG=en_US.UTF-8
apt-get update
apt-get install -y --no-install-recommends \
	network-manager wpasupplicant iw rfkill \
	xserver-xorg-core xserver-xorg-video-fbdev xserver-xorg-input-libinput x11-xserver-utils \
	xfce4 xfce4-terminal xfce4-power-manager thunar lightdm lightdm-gtk-greeter \
	onboard mousepad firefox-esr fonts-dejavu-core dbus-x11 policykit-1 \
	network-manager-gnome less nano pciutils usbutils i2c-tools evtest openssh-client \
	at-spi2-core gir1.2-atspi-2.0 libatk-adaptor gsettings-desktop-schemas openssh-server
for g in sudo netdev video input plugdev; do getent group \$g >/dev/null || groupadd \$g; done
useradd -m -s /bin/bash -G sudo,netdev,video,input,plugdev "$USERNAME"
echo "$USERNAME:$USERPASS" | chpasswd
mkdir -p /etc/lightdm/lightdm.conf.d
printf '[Seat:*]\nautologin-user=$USERNAME\nautologin-session=xfce\n' > /etc/lightdm/lightdm.conf.d/50-w3.conf
# this chip cannot resume from sleep: never suspend, ignore the lid
systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target
# UPower fails on this battery (restarts, then gives up), and every program that asks it waited 25 s
# for D-Bus to start it; masked, they get no answer at once. The battery reads from /sys/class/power_supply/BATC.
systemctl mask upower.service
mkdir -p /etc/systemd/logind.conf.d
printf '[Login]\nHandleLidSwitch=ignore\nHandleSuspendKey=ignore\nHandlePowerKey=poweroff\n' > /etc/systemd/logind.conf.d/w3.conf
# on-screen keyboard at login and in the desktop
mkdir -p /etc/xdg/autostart
cp /usr/share/applications/onboard.desktop /etc/xdg/autostart/ 2>/dev/null || true
apt-get clean
CHROOT
# Onboard's defaults (hidden, docked, pops up on text fields) and the accessibility bus it needs;
# the SSH server: keys only (scripts/update-w3-ssh-keyboard.sh does the same on a stick built before)
sudo install -D -m 644 "$W3REPO/onboard/onboard-defaults.conf" "$R/etc/onboard/onboard-defaults.conf"
sudo install -m 644 "$W3REPO/onboard/90-w3-accessibility.gschema.override" "$R/usr/share/glib-2.0/schemas/"
sudo chroot "$R" /bin/sh -c '"$(command -v glib-compile-schemas || ls /usr/lib/*/glib-2.0/glib-compile-schemas | head -1)" /usr/share/glib-2.0/schemas' ||
	die "the accessibility override does not compile"
sudo install -D -m 644 "$W3REPO/ssh/w3-sshd.conf" "$R/etc/ssh/sshd_config.d/w3.conf"
# the journal in RAM from the first boot (it filled 180 MB of the stick before the tuning script)
sudo install -D -m 644 "$W3REPO/tune/journald-w3.conf" "$R/etc/systemd/journald.conf.d/w3.conf"
sudo rm -rf "$R"/var/log/journal/*
SSHKEY=""; for k in id_ed25519 id_ecdsa id_rsa; do [ -f "$HOME/.ssh/$k.pub" ] && { SSHKEY="$HOME/.ssh/$k.pub"; break; }; done
if [ -n "$SSHKEY" ]; then
	sudo install -d -m 700 "$R/home/$USERNAME/.ssh"
	sudo install -m 600 "$SSHKEY" "$R/home/$USERNAME/.ssh/authorized_keys"
	sudo chroot "$R" chown -R "$USERNAME:$USERNAME" "/home/$USERNAME/.ssh"
	echo "SSH: $SSHKEY may log in as $USERNAME"
else
	echo "SSH: no public key on this laptop; later: ssh-keygen -t ed25519, then scripts/update-w3-ssh-keyboard.sh"
fi

# ---------- 6. kernel, modules and boot menu ----------
step "6/7 installing the patched kernel and boot menu"
sudo make -s -C "linux-$KVER" ARCH=i386 INSTALL_MOD_PATH="$R" INSTALL_MOD_STRIP=1 modules_install
sudo chroot "$R" depmod -a "$KREL"
sudo cp "linux-$KVER/.config" "$R/boot/config-$KREL"
sudo mkdir -p "$R/boot/efi"

mkdir -p "$B/EFI/BOOT" "$B/w3"
cp "$LOADER" "$B/EFI/BOOT/bootia32.efi"
cp "linux-$KVER/arch/x86/boot/bzImage" "$B/w3/bzImage"
ROOTARGS="root=PARTUUID=$PARTUUID rootfstype=ext4 rootwait rw"
W3ARGS="console=tty0 noefi idle=poll button.lid_init_state=open"
cat > "$B/EFI/BOOT/grub.cfg" <<EOF
# Acer Iconia W3-810: Debian 12 i386 + ElitePad-patched kernel $KREL
insmod all_video
insmod part_gpt
insmod fat
search --no-floppy --set=root --file /w3/bzImage
set gfxpayload=keep
export gfxpayload
set default=0
set timeout=2

menuentry "W3 Linux (desktop)" {
  set gfxpayload=keep
  linux /w3/bzImage $ROOTARGS $W3ARGS loglevel=4
}
menuentry "W3 Linux, Wi-Fi DIAGNOSTIC (saves w3wifi-debug.txt)" {
  set gfxpayload=keep
  linux /w3/bzImage $ROOTARGS $W3ARGS loglevel=4 modprobe.blacklist=brcmfmac log_buf_len=16M w3wifidiag
}
menuentry "W3 Linux, Wi-Fi test: slower SDIO transfers (no ADMA)" {
  set gfxpayload=keep
  linux /w3/bzImage $ROOTARGS $W3ARGS loglevel=4 sdhci.debug_quirks=0x40
}
menuentry "W3 Linux, show all boot messages" {
  set gfxpayload=keep
  linux /w3/bzImage $ROOTARGS $W3ARGS loglevel=7 systemd.show_status=1
}
menuentry "W3 Linux + safe options (one CPU, no HPET, 1.5 GB)" {
  set gfxpayload=keep
  linux /w3/bzImage $ROOTARGS $W3ARGS loglevel=7 nosmp hpet=disable nokaslr mem=1536M
}
menuentry "W3 Linux, handover loader" {
  set gfxpayload=keep
  linuxefi /w3/bzImage $ROOTARGS $W3ARGS loglevel=7
}
menuentry "W3 Linux, text console only (no desktop)" {
  set gfxpayload=keep
  linux /w3/bzImage $ROOTARGS $W3ARGS loglevel=7 systemd.unit=multi-user.target
}
menuentry "W3 Linux, rescue shell" {
  set gfxpayload=keep
  linux /w3/bzImage $ROOTARGS $W3ARGS loglevel=7 init=/bin/bash
}
EOF

# ---------- 7. verify ----------
step "7/7 verifying"
sync
cmp "$LOADER" "$B/EFI/BOOT/bootia32.efi"
cmp "linux-$KVER/arch/x86/boot/bzImage" "$B/w3/bzImage"
ls -l "$B/EFI/BOOT" "$B/w3"
sudo test -d "$R/lib/modules/$KREL" || die "kernel modules missing on the stick"
sudo test -x "$R/sbin/init" || die "init missing on the stick"
sudo chroot "$R" dpkg-query -W xfce4 lightdm onboard at-spi2-core openssh-server
df -h "$R" "$B"
cleanup
trap - EXIT
echo
echo "DONE. The stick is ready and unmounted. Log in as '$USERNAME', password '$USERPASS' (change it with: passwd)."
