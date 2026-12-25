#!/usr/bin/env bash
# GPU acceleration on the W3-810 stick: the PowerVR SGX545 with the open powervr_sgx stack.
#  1. backs up the whole stick to an image on this laptop (and checks the copy)
#  2. builds Linux 7.3.4 (the driver's target) with the ElitePad 900 project's 7.x patches 0001-0009 (0008-0009: x86 fixes
#     for GPU buffers in HIGHMEM, which a later driver release can use), our patches (Wi-Fi 0100-0102, Bluetooth 0200-0201; 0200 has a
#     7.3 version in patches/7.3/) and powervr_sgx in the tree; config kernel/config-7.3.4-w3
#  3. upgrades the stick from Debian 12 to Debian 13, which the driver's 32-bit Mesa needs
#  4. installs the kernel (the 6.12 kernel stays in the boot menu, without the GPU), the GPU's open firmware
#     and Mesa with the sgx driver (release 0.2.4, the driver's version), and X on the GPU: modesetting
#     on simpledrm with glamor (gpu/)
# Usage: plug the stick into this laptop, then:  bash scripts/update-w3-gpu.sh /dev/sdX
#   W3_SKIP_BACKUP=1 skips step 1 (only if you have an image of the stick already)
# Takes 2-3 hours, most of it the upgrade (the stick writes at about 2 MB/s). Log: ~/Downloads/w3-gpu-log.txt
set -euo pipefail
DEV="${1:-}"
W="$HOME/w3build"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
LOG="$HOME/Downloads/w3-gpu-log.txt"
KVER=7.3.4
KSHA=b11b6df8295e8e991ff040b71aaa4994a8b55caa23b6b092907f195b5840fd1f   # = kernel.org sha256sums.asc
KREL=$KVER-w3
K="$W/linux-$KVER"
EPREPO="https://github.com/servidorjarvis1-svg/elitepad-900-linux.git"
EPREV=465e241                       # ElitePad 900 project: kernel/7.x/patches
SGXREPO="https://github.com/The1TrueJoe/powervr_sgx.git"
SGXREV=v0.2.4                       # powervr_sgx release: the kernel driver must match the Mesa below
SGXAPT="https://telaak.dev/powervr_sgx/pool/main"
MESADEB="mesa-sgx_26.2.5+sgx0.2.4_i386.deb";   MESASHA=ec05a42f7ecbea98ee7ee96eb2e10ea5c49f085eecc04f7e2897af7f0c9bdb62
FWDEB="sgx545-firmware_0.2.4_all.deb";        FWSHA=800aca5ff1cb9263df29e8e22bbf4ed13b7b9e9221bde964ebbc36c3b0dd2fed
IMG="$W/backup/w3-stick-before-gpu-$(date +%F).img"

mkdir -p "$W" "$(dirname "$LOG")"
exec > >(tee -a "$LOG") 2>&1
echo "===== $(date) update-w3-gpu.sh $DEV ====="
die() { echo; echo "ERROR: $*"; echo "(log: $LOG)"; exit 1; }
step() { echo; echo "##### $* ($(date +%T)) #####"; }

[ -n "$DEV" ] || die "usage: bash $0 /dev/sdX"
[ "$(lsblk -dno TRAN "$DEV")" = usb ] || die "$DEV is not a USB disk"
P1="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="W3BOOT"{print $1}')"
P2="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="W3ROOT"{print $1}')"
[ -b "$P1" ] && [ -b "$P2" ] || die "$DEV does not look like the W3 Linux stick (no W3BOOT/W3ROOT)"
for f in kernel/config-$KREL patches/7.3/0200-w3-serial-8250-cloverview-hsu.patch gpu/20-w3-gpu.conf gpu/w3-xorg-pick \
         gpu/lightdm-w3-gpu.conf wifi/w3-wifi-tune.sh; do
	[ -f "$REPO/$f" ] || die "missing $REPO/$f"
done
sudo -v
( while sleep 50; do sudo -n -v 2>/dev/null || exit; done ) & KEEP=$!   # the upgrade outlasts sudo's 15 minutes
R="$W/root"
cleanup() {
	kill "$KEEP" 2>/dev/null || true
	sudo rm -f "$R/usr/sbin/policy-rc.d" 2>/dev/null || true
	for m in var/cache/apt/archives boot/efi dev/pts dev proc sys; do sudo umount -l "$R/$m" 2>/dev/null || true; done
	sudo umount "$R" 2>/dev/null || true
}
trap cleanup EXIT
unmount_stick() { for p in $(lsblk -lnpo NAME "$DEV" | tail -n +2); do udisksctl unmount -b "$p" >/dev/null 2>&1 || sudo umount "$p" 2>/dev/null || true; done; }

# ---------- 1. backup ----------
if [ "${W3_SKIP_BACKUP:-0}" = 1 ]; then
	step "1/6 backup skipped (W3_SKIP_BACKUP=1)"
else
	step "1/6 copying the whole stick to $IMG"
	unmount_stick
	mkdir -p "$(dirname "$IMG")"
	[ "$(df --output=avail -B1 "$(dirname "$IMG")" | tail -1)" -gt "$(( $(lsblk -bdno SIZE "$DEV") + (2 << 30) ))" ] || die "not enough space for the image"
	sudo dd if="$DEV" of="$IMG" bs=4M status=progress conv=fsync
	sudo chown "$(id -u):$(id -g)" "$IMG"
	echo "checking the copy against the stick..."
	sudo cmp "$DEV" "$IMG" || die "the image differs from the stick"
	echo "backup OK: $IMG"
	echo "  to put it back:  sudo dd if=$IMG of=$DEV bs=4M status=progress conv=fsync"
fi
unmount_stick
sudo e2fsck -f -p "$P2" || die "the stick's filesystem has errors (e2fsck)"

# ---------- 2. kernel ----------
built() { [ -f "$K/arch/x86/boot/bzImage" ] && [ -f "$K/drivers/gpu/drm/powervr_sgx/powervr_sgx.ko" ] &&
          [ "$(make -s -C "$K" ARCH=i386 kernelrelease)" = "$KREL" ] && cmp -s "$K/.config" "$REPO/kernel/config-$KREL"; }
while pgrep -u "$(id -u)" -f "make ARCH=i386 -j.*bzImage modules" >/dev/null; do echo "waiting for the kernel build that is already running..."; sleep 60; done
if built; then
	step "2/6 kernel $KREL already built, skipping"
else
	step "2/6 building Linux $KVER with the ElitePad 7.x patches, ours and powervr_sgx (30-60 min)"
	cd "$W"
	[ -f "linux-$KVER.tar.xz" ] || curl -fL --retry 3 -O "https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-$KVER.tar.xz"
	echo "$KSHA  linux-$KVER.tar.xz" | sha256sum -c - || die "linux-$KVER.tar.xz does not match its checksum"
	[ -d elitepad ] || git clone -q "$EPREPO" elitepad
	git -C elitepad fetch -q origin; git -C elitepad checkout -q "$EPREV"
	[ -d powervr_sgx ] || git clone -q --filter=blob:none "$SGXREPO" powervr_sgx
	git -C powervr_sgx fetch -q --tags origin
	rm -rf "sgx-$SGXREV" && mkdir "sgx-$SGXREV" && git -C powervr_sgx archive "$SGXREV" | tar x -C "sgx-$SGXREV"
	rm -rf "$K" && tar xf "linux-$KVER.tar.xz"
	cd "$K"
	for p in "$W"/elitepad/kernel/7.x/patches/0*.patch "$REPO"/patches/010[0-2]-*.patch \
	         "$REPO"/patches/7.3/0200-*.patch "$REPO"/patches/0201-*.patch "$W/sgx-$SGXREV"/drm/shmem/*.patch; do
		echo "patch: $(basename "$p")"
		patch -p1 --forward --dry-run -s < "$p" >/dev/null || die "patch $(basename "$p") does not apply to $KVER"
		patch -p1 --forward -s < "$p"
	done
	# the driver in the tree, as its CI lays it out (drm/ci/cedarview-kernel.sh); -L: its uAPI files are links
	cp -RL "$W/sgx-$SGXREV/drm/powervr_sgx" drivers/gpu/drm/powervr_sgx
	sh "$W/sgx-$SGXREV/drm/ci/compat.sh" . drivers/gpu/drm/powervr_sgx
	printf '\nsource "drivers/gpu/drm/powervr_sgx/Kconfig"\n' >> drivers/gpu/drm/Kconfig
	printf '\nobj-$(CONFIG_DRM_POWERVR_SGX) += powervr_sgx/\n' >> drivers/gpu/drm/Makefile
	cp "$REPO/kernel/config-$KREL" .config
	make ARCH=i386 olddefconfig
	cmp -s .config "$REPO/kernel/config-$KREL" || die "the config changed under olddefconfig (see diff .config $REPO/kernel/config-$KREL)"
	for o in DRM_POWERVR_SGX=m DRM_SIMPLEDRM=y SYSFB_SIMPLEFB=y GPIO_CLOVERVIEW=y USB_EHCI_HCD_PLATFORM=y USB_STORAGE=y EXT4_FS=y BRCMFMAC=m SERIAL_8250_CLV=m; do
		grep -qx "CONFIG_$o" .config || die "CONFIG_$o missing"
	done
	make ARCH=i386 -j"$(nproc)" bzImage modules
	built || die "the kernel build did not produce $KREL with powervr_sgx.ko"
fi

# ---------- 3. Debian 13 ----------
step "3/6 mounting the stick and upgrading it to Debian 13 (the long part)"
cd "$W"
unmount_stick
mkdir -p "$R" "$W/apt-cache-trixie/partial"
sudo mount "$P2" "$R"
sudo mount "$P1" "$R/boot/efi"
sudo chroot "$R" id w3 >/dev/null || die "the stick has no user w3"
for m in dev dev/pts proc sys; do sudo mount --bind "/$m" "$R/$m"; done
# downloads go to this laptop, not the slow stick
sudo mount --bind "$W/apt-cache-trixie" "$R/var/cache/apt/archives"
[ -f "$R/etc/resolv.conf.w3-saved" ] || sudo cp -a "$R/etc/resolv.conf" "$R/etc/resolv.conf.w3-saved" 2>/dev/null || true
sudo cp /etc/resolv.conf "$R/etc/resolv.conf.tmp" && sudo mv "$R/etc/resolv.conf.tmp" "$R/etc/resolv.conf"
printf '#!/bin/sh\nexit 101\n' | sudo tee "$R/usr/sbin/policy-rc.d" >/dev/null; sudo chmod 755 "$R/usr/sbin/policy-rc.d"
sudo sed -i 's/\bbookworm\b/trixie/g' "$R/etc/apt/sources.list"
sudo chroot "$R" /bin/bash -e <<'CHROOT' || die "the upgrade to Debian 13 failed (see above)"
export DEBIAN_FRONTEND=noninteractive APT_LISTCHANGES_FRONTEND=none LC_ALL=C
A="-y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-unsafe-io"
apt-get update
apt-get $A upgrade --without-new-pkgs
apt-get $A full-upgrade
# glxinfo/eglinfo/glxgears to check the GPU; lxpolkit replaces policykit-1-gnome (gone in 13) as the
# desktop's password prompt
apt-get $A install mesa-utils lxpolkit
apt-get $A autoremove
dpkg --audit
echo "Debian $(cat /etc/debian_version)"
CHROOT
grep -q '^13' "$R/etc/debian_version" || die "the stick is not on Debian 13"
# for sticks whose Bluetooth was added before update-w3-bluetooth.sh did this (docs/wifi-bcm4330.md)
if [ -f "$R/etc/bluetooth/main.conf" ]; then
	sudo install -m 755 "$REPO/wifi/w3-wifi-tune.sh" "$R/usr/local/sbin/w3-wifi-tune"
	sudo bash "$REPO/wifi/w3-wifi-tune.sh" config "$R" || die "Bluetooth scan interval not set"
fi

# ---------- 4. kernel on the stick ----------
step "4/6 installing kernel $KREL (6.12 stays in the boot menu)"
sudo make -s -C "$K" ARCH=i386 INSTALL_MOD_PATH="$R" INSTALL_MOD_STRIP=1 modules_install
sudo chroot "$R" depmod -a "$KREL"
sudo cp "$K/.config" "$R/boot/config-$KREL"
sudo cp "$K/System.map" "$R/boot/System.map-$KREL"
sudo install -m 644 "$K/arch/x86/boot/bzImage" "$R/boot/efi/w3/bzImage-$KREL"
G="$R/boot/efi/EFI/BOOT/grub.cfg"
[ -f "$G.before-gpu" ] || sudo cp "$G" "$G.before-gpu"
# a new first entry from the current first one (same root and options), on the new kernel; the 6.12 entries stay
sudo python3 -I - "$G" "$KREL" <<'PY' || die "could not add the boot menu entry"
import re, sys
g, krel = sys.argv[1], sys.argv[2]
s = open(g).read()
if "bzImage-" + krel in s:
    sys.exit(0)
m = re.search(r'menuentry "W3 Linux \(desktop\)" \{\n(.*?)\n\}', s, re.S)
if not m:
    sys.exit("no 'W3 Linux (desktop)' entry")
body = m.group(1).replace("/w3/bzImage ", "/w3/bzImage-%s " % krel)
new = 'menuentry "W3 Linux (desktop, GPU, kernel %s)" {\n%s\n}\n\n' % (krel, body)
s = s[:m.start()] + new + s[m.start():].replace('menuentry "W3 Linux (desktop)"', 'menuentry "W3 Linux (desktop, kernel 6.12, no GPU)"', 1)
s = s.replace("# Acer Iconia W3-810: Debian 12", "# Acer Iconia W3-810: Debian 13", 1)
open(g, "w").write(s)
PY
grep -n 'menuentry\|bzImage' "$G" | head -6

# ---------- 5. GPU firmware, Mesa, X ----------
step "5/6 GPU firmware and Mesa (powervr_sgx $SGXREV), X on the GPU"
D="$W/sgx-debs"; mkdir -p "$D"
for pair in "s/sgx545-firmware/$FWDEB:$FWSHA" "m/mesa-sgx/$MESADEB:$MESASHA"; do
	f="${pair#*/*/}"; f="${f%%:*}"; sha="${pair##*:}"; path="${pair%%:*}"
	[ -f "$D/$f" ] || curl -fL --retry 3 -o "$D/$f" "$SGXAPT/$path"
	echo "$sha  $D/$f" | sha256sum -c - || die "$f does not match its checksum"
	sudo install -m 644 "$D/$f" "$R/tmp/$f"
done
sudo install -D -m 644 "$REPO/gpu/20-w3-gpu.conf" "$R/usr/local/share/w3/20-w3-gpu.conf"
sudo install -D -m 755 "$REPO/gpu/w3-xorg-pick" "$R/usr/local/sbin/w3-xorg-pick"
sudo install -D -m 644 "$REPO/gpu/lightdm-w3-gpu.conf" "$R/etc/systemd/system/lightdm.service.d/w3-gpu.conf"
sudo chroot "$R" /bin/bash -e <<CHROOT || die "installing the GPU packages failed (see above)"
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
# from the files checked above, not from the driver's apt repository: an update there could bring a Mesa
# that no longer matches this kernel's driver
apt-get -y -o Dpkg::Options::=--force-unsafe-io install /tmp/$FWDEB /tmp/$MESADEB
rm -f /tmp/$FWDEB /tmp/$MESADEB
CHROOT

# ---------- 6. checks ----------
step "6/6 checking and unmounting"
sudo test -f "$R/lib/modules/$KREL/kernel/drivers/gpu/drm/powervr_sgx/powervr_sgx.ko" || die "powervr_sgx.ko missing on the stick"
sudo test -f "$R/lib/firmware/powervr_sgx/sgx545_ukernel.bin" || die "GPU firmware missing on the stick"
sudo test -f "$R/opt/sgx/lib/i386-linux-gnu/dri/sgx_dri.so" || die "Mesa sgx driver missing on the stick"
sudo cmp "$K/arch/x86/boot/bzImage" "$R/boot/efi/w3/bzImage-$KREL" || die "kernel copy differs"
sudo chroot "$R" dpkg-query -W mesa-sgx sgx545-firmware xserver-xorg-core onboard openssh-server network-manager
sudo rm -f "$R/usr/sbin/policy-rc.d"
[ -f "$R/etc/resolv.conf.w3-saved" ] && sudo mv "$R/etc/resolv.conf.w3-saved" "$R/etc/resolv.conf"
df -h "$R" | tail -1
sync
cleanup; trap - EXIT
sudo e2fsck -f -p "$P2" || echo "WARNING: e2fsck reported something after the upgrade"
echo
echo "DONE. Boot the tablet: the first menu entry is the GPU kernel; '... kernel 6.12, no GPU' is the way back."
echo "On the tablet: glxinfo -B (renderer: PowerVR SGX545), and grep -i glamor /var/log/Xorg.0.log"
