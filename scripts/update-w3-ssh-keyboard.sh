#!/usr/bin/env bash
# The on-screen keyboard working, and an SSH server, on the W3-810 stick.
#  - Onboard: the accessibility bus and its libraries (at-spi2-core, gir1.2-atspi-2.0, libatk-adaptor,
#    gsettings-desktop-schemas), which the first build left out, so Onboard could not pop up by itself.
#    Now it starts hidden, docked at the bottom, pops up when a text field gets the focus, and has a
#    floating icon (onboard/onboard-defaults.conf, onboard/90-w3-accessibility.gschema.override)
#  - SSH: openssh-server, keys only (ssh/w3-sshd.conf). This laptop's public key goes into
#    ~w3/.ssh/authorized_keys; the password is never accepted over the network.
# Usage: bash scripts/update-w3-ssh-keyboard.sh /dev/sdX [public key file]
#   the key file defaults to ~/.ssh/id_ed25519.pub, id_ecdsa.pub or id_rsa.pub, the first found
# Log: ~/Downloads/w3-ssh-keyboard-update-log.txt
set -euo pipefail
DEV="${1:-}"
KEY="${2:-}"
W="$HOME/w3build"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
LOG="$HOME/Downloads/w3-ssh-keyboard-update-log.txt"
mkdir -p "$(dirname "$LOG")"
exec > >(tee -a "$LOG") 2>&1
echo "===== $(date) update-w3-ssh-keyboard.sh $DEV $KEY ====="
die() { echo; echo "ERROR: $*"; echo "(log: $LOG)"; exit 1; }
step() { echo; echo "##### $* #####"; }

[ -n "$DEV" ] || die "usage: bash $0 /dev/sdX [public key file]"
[ "$(lsblk -dno TRAN "$DEV")" = usb ] || die "$DEV is not a USB disk"
for f in onboard/onboard-defaults.conf onboard/90-w3-accessibility.gschema.override ssh/w3-sshd.conf; do
	[ -f "$REPO/$f" ] || die "missing $REPO/$f"
done
if [ -z "$KEY" ]; then
	for k in id_ed25519 id_ecdsa id_rsa; do [ -f "$HOME/.ssh/$k.pub" ] && { KEY="$HOME/.ssh/$k.pub"; break; }; done
fi
[ -n "$KEY" ] && [ -f "$KEY" ] || die "no public key found on this laptop: make one with  ssh-keygen -t ed25519  then run this again"
grep -qE '^(ssh-|ecdsa-|sk-)' "$KEY" || die "$KEY does not look like an SSH public key"
echo "public key: $KEY ($(cut -d' ' -f1 "$KEY"), $(cut -d' ' -f3- "$KEY"))"
P1="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="W3BOOT"{print $1}')"
P2="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="W3ROOT"{print $1}')"
[ -b "$P1" ] && [ -b "$P2" ] || die "$DEV does not look like the W3 Linux stick (no W3BOOT/W3ROOT)"
sudo -v

step "1/4 mounting the stick"
for p in $(lsblk -lnpo NAME "$DEV" | tail -n +2); do udisksctl unmount -b "$p" >/dev/null 2>&1 || sudo umount "$p" 2>/dev/null || true; done
R="$W/root"; mkdir -p "$R"
sudo mount "$P2" "$R"
cleanup() {
	for m in dev/pts dev proc sys run; do sudo umount -l "$R/$m" 2>/dev/null || true; done
	sudo umount "$R" 2>/dev/null || true
}
trap cleanup EXIT
sudo chroot "$R" id w3 >/dev/null || die "the stick has no user w3"

step "2/4 packages: the accessibility bus for Onboard, and openssh-server"
sudo install -m 644 "$REPO/ssh/w3-sshd.conf" "$R/etc/ssh-w3.conf.new"    # (sshd_config.d exists once the server is in)
sudo install -D -m 644 "$REPO/onboard/onboard-defaults.conf" "$R/etc/onboard/onboard-defaults.conf"
sudo install -m 644 "$REPO/onboard/90-w3-accessibility.gschema.override" "$R/usr/share/glib-2.0/schemas/90-w3-accessibility.gschema.override"
sudo install -m 644 "$KEY" "$R/tmp/w3-authorized-key.pub"
# (no /run from this laptop: nothing in the chroot may reach this laptop's services)
for m in dev dev/pts proc sys; do sudo mount --bind "/$m" "$R/$m"; done
sudo cp /etc/resolv.conf "$R/etc/resolv.conf" 2>/dev/null || true
sudo chroot "$R" /bin/bash -e <<'CHROOT' || die "installing on the stick failed (see above)"
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
# packages must not start their services here, in a chroot on the laptop
printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d; chmod 755 /usr/sbin/policy-rc.d
trap 'rm -f /usr/sbin/policy-rc.d' EXIT
apt-get update
apt-get install -y --no-install-recommends at-spi2-core gir1.2-atspi-2.0 libatk-adaptor gsettings-desktop-schemas \
	openssh-server
apt-get clean

# Onboard: the schema override must compile, or every gsettings default would be lost
# (glib-compile-schemas: libglib2.0-0's own copy; the command itself is in libglib2.0-bin, not on the stick)
GCS="$(command -v glib-compile-schemas || ls /usr/lib/*/glib-2.0/glib-compile-schemas 2>/dev/null | head -1)"
[ -x "$GCS" ] || { echo "glib-compile-schemas not found"; exit 1; }
if ! "$GCS" /usr/share/glib-2.0/schemas; then
	echo "the accessibility override does not compile: left out"
	rm -f /usr/share/glib-2.0/schemas/90-w3-accessibility.gschema.override
	"$GCS" /usr/share/glib-2.0/schemas
fi

# SSH: keys only, this laptop's key for w3
mkdir -p /etc/ssh/sshd_config.d
mv -f /etc/ssh-w3.conf.new /etc/ssh/sshd_config.d/w3.conf
grep -q '^Include /etc/ssh/sshd_config.d/\*.conf' /etc/ssh/sshd_config || { echo "sshd_config does not read sshd_config.d"; exit 1; }
install -d -m 700 -o w3 -g w3 /home/w3/.ssh
touch /home/w3/.ssh/authorized_keys
grep -qxF "$(cat /tmp/w3-authorized-key.pub)" /home/w3/.ssh/authorized_keys || cat /tmp/w3-authorized-key.pub >> /home/w3/.ssh/authorized_keys
rm -f /tmp/w3-authorized-key.pub
chown w3:w3 /home/w3/.ssh/authorized_keys; chmod 600 /home/w3/.ssh/authorized_keys
systemctl enable ssh.service
mkdir -p /run/sshd     # (for the check; at boot /run is a fresh tmpfs)
sshd -t
CHROOT

step "3/4 verifying"
sudo chroot "$R" dpkg-query -W at-spi2-core gir1.2-atspi-2.0 libatk-adaptor gsettings-desktop-schemas openssh-server onboard
sudo chroot "$R" sshd -T 2>/dev/null | grep -E '^(passwordauthentication|kbdinteractiveauthentication|permitrootlogin|pubkeyauthentication) '
echo "authorized keys for w3: $(sudo grep -c . "$R/home/w3/.ssh/authorized_keys")"
echo "host keys: $(ls "$R"/etc/ssh/ssh_host_*_key.pub | xargs -n1 basename | tr '\n' ' ')"
for k in "$R"/etc/ssh/ssh_host_ed25519_key.pub; do echo "the tablet's ed25519 fingerprint: $(ssh-keygen -lf "$k" | cut -d' ' -f2)"; done
sudo chroot "$R" systemctl is-enabled ssh.service
ls "$R/etc/onboard/onboard-defaults.conf"
[ -f "$R/usr/share/glib-2.0/schemas/90-w3-accessibility.gschema.override" ] && echo "accessibility bus: on by default" || echo "accessibility bus: override left out (see above)"
HOST="$(cat "$R/etc/hostname")"

step "4/4 unmounting"
cleanup; trap - EXIT
echo
echo "DONE. Boot the tablet from the stick, join Wi-Fi, then from this laptop:"
echo "  ssh w3@<the tablet's address>      (on the tablet: hostname -I shows it; its name is $HOST)"
echo "The first time, check that the fingerprint ssh shows matches the one above."
echo "Onboard: tap a text field and it pops up; the floating keyboard icon shows or hides it."
