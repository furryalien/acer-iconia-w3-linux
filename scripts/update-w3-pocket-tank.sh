#!/usr/bin/env bash
# Builds Pocket Tank (github.com/furryalien/pocket-tank, main) for the W3-810 and puts it
# on the stick: the PC simulator full screen, a 1280 x 720 world drawn 1:1 on the 1280 x 800 screen, touch menu.
#  1. clones pocket-tank and checks out PTREV (its main has the tablet build since #2: make W3TANK=1)
#  2. builds in a Debian 12 i386 chroot (~/w3build/pt-i386): SDL3 from source (static, X11, PulseAudio,
#     ALSA) and the sim, both for the Atom Z2760 (-march=bonnell), then runs a few self-tests there
#  3. installs /opt/pocket-tank (program, model, sound bank), the launcher /usr/local/bin/pocket-tank
#     and a "Pocket Tank" entry under Games in the menu
# Usage: plug the stick into this laptop, then:  bash scripts/update-w3-pocket-tank.sh /dev/sdX
# Log: ~/Downloads/w3-pocket-tank-log.txt
set -euo pipefail
DEV="${1:-}"
W="$HOME/w3build"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
A="$REPO/apps/pocket-tank"
PT="$W/pocket-tank"
PTREV=f8eb676                        # pocket-tank main: "Touch builds: Android app (5.0+ and 4.1), W3-810 tablet, auto-keeper (#2)"
C="$W/pt-i386"                       # i386 build chroot
MARCH="-march=bonnell -mtune=bonnell -mfpmath=sse"
# the world 1280 wide, drawn pixel for pixel (40 px bands above and below). The default 1152 x 720 fills the
# screen but is stretched 1.11x every frame, and on this Atom that took 15 ms a frame: 20.5 fps scaled, 28.6 at 1280.
PTWIDTH=1280
LOG="$HOME/Downloads/w3-pocket-tank-log.txt"
mkdir -p "$(dirname "$LOG")"
exec > >(tee -a "$LOG") 2>&1
echo "===== $(date) update-w3-pocket-tank.sh $DEV ====="
die() { echo; echo "ERROR: $*"; echo "(log: $LOG)"; exit 1; }
step() { echo; echo "##### $* #####"; }

[ -n "$DEV" ] || die "usage: bash $0 /dev/sdX"
[ "$(lsblk -dno TRAN "$DEV")" = usb ] || die "$DEV is not a USB disk"
[ -f "$A/pocket-tank" ] && [ -f "$A/pocket-tank.desktop" ] || die "missing files in $A"
P1="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="W3BOOT"{print $1}')"
P2="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="W3ROOT"{print $1}')"
[ -b "$P1" ] && [ -b "$P2" ] || die "$DEV does not look like the W3 Linux stick (no W3BOOT/W3ROOT)"
sudo -v

step "1/5 pocket-tank source ($PTREV)"
mkdir -p "$W"
if [ ! -d "$PT/.git" ]; then
	git clone -b main https://github.com/furryalien/pocket-tank.git "$PT"
fi
git -C "$PT" fetch -q origin main:refs/remotes/origin/main || true
git -C "$PT" am --abort >/dev/null 2>&1 || true
# detached at PTREV: the clone's own branches are left as they are
git -C "$PT" checkout -q -f --detach "$PTREV" || die "pocket-tank $PTREV is not in $PT"
git -C "$PT" log --oneline -1
[ -f "$PT/model/out/model_q4.bin" ] && [ -f "$PT/model/out/tokenizer.bin" ] || die "the model files are missing from the clone"
[ -f "$PT/apktank/third_party/SDL3/CMakeLists.txt" ] || sh "$PT/apktank/scripts/fetch_sdl3.sh"

step "2/5 i386 build chroot (first run: about 10 minutes)"
if [ ! -x "$C/usr/bin/gcc" ]; then
	sudo debootstrap --arch=i386 --variant=buildd --keyring=/usr/share/keyrings/debian-archive-keyring.gpg \
		bookworm "$C" http://deb.debian.org/debian
fi
mounted=()
cleanup() {
	for ((i=${#mounted[@]}-1; i>=0; i--)); do sudo umount -l "${mounted[$i]}" 2>/dev/null || true; done
	mounted=()
}
trap cleanup EXIT
for m in dev dev/pts proc sys; do sudo mount --bind "/$m" "$C/$m"; mounted+=("$C/$m"); done
sudo mkdir -p "$C/src"; sudo mount --bind "$PT" "$C/src"; mounted+=("$C/src")
sudo cp /etc/resolv.conf "$C/etc/resolv.conf"
sudo chroot "$C" /bin/bash -e <<'CHROOT' || die "installing the build tools in the chroot failed (see above)"
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
apt-get update -qq
apt-get install -y -qq --no-install-recommends build-essential cmake pkg-config git ca-certificates \
	libx11-dev libxext-dev libxrandr-dev libxcursor-dev libxi-dev libxfixes-dev libxss-dev libxtst-dev \
	libxkbcommon-dev libpulse-dev libasound2-dev libudev-dev libdbus-1-dev >/dev/null
CHROOT

step "3/5 building SDL3 and Pocket Tank for the Atom"
sudo chroot "$C" /bin/bash -e <<CHROOT || die "the build or its self-tests failed (see above; full compiler output: $C/tmp/pt-build.log)"
export LC_ALL=C
if [ ! -f /opt/sdl3/lib/pkgconfig/sdl3.pc ]; then
	rm -rf /tmp/sdl3b
	cmake -S /src/apktank/third_party/SDL3 -B /tmp/sdl3b -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/opt/sdl3 \
		-DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DSDL_TEST_LIBRARY=OFF \
		-DSDL_X11=ON -DSDL_WAYLAND=OFF -DSDL_PULSEAUDIO=ON -DSDL_ALSA=ON \
		-DCMAKE_C_FLAGS="$MARCH" >/tmp/sdl3cfg.log
	cmake --build /tmp/sdl3b -j"\$(nproc)" >/tmp/sdl3build.log
	cmake --install /tmp/sdl3b >/dev/null
fi
grep -E '^Version' /opt/sdl3/lib/pkgconfig/sdl3.pc
cd /src/sim
export PKG_CONFIG_PATH=/opt/sdl3/lib/pkgconfig
git config --global --add safe.directory /src
rm -rf build-w3tank fishsim-w3tank   # objects from an earlier source or flags would be reused as they are
# make's own status decides (a warning can quote source text with the word "error" in it); the full output is kept
if ! make W3TANK=1 W3TANK_W=$PTWIDTH ARCH="$MARCH" SDL_LIBS="\$(pkg-config --static --libs sdl3)" -j"\$(nproc)" fishsim-w3tank >/tmp/pt-build.log 2>&1; then
	grep -E ': error:|undefined reference|Error [0-9]' /tmp/pt-build.log | head -20; exit 1
fi
echo "built: \$(grep -c ': warning:' /tmp/pt-build.log) warnings (none of them errors)"
test -x fishsim-w3tank
PF="\$(printf 'pf:\n\t@echo \$(CFLAGS)\n' | make -s -f Makefile -f - W3TANK=1 W3TANK_W=$PTWIDTH pf)"
echo "\$PF" | grep -q -- -malign-double || { echo "the build is missing -malign-double (32-bit save layout)"; exit 1; }
echo "\$PF" | grep -q -- -DTANK_W=$PTWIDTH || { echo "the build is not $PTWIDTH wide"; exit 1; }
file fishsim-w3tank 2>/dev/null || true
echo "-- libraries it needs:"; ldd fishsim-w3tank
echo "-- self-tests (i386 build):"
export HOME=/tmp/pt-home; rm -rf \$HOME; mkdir -p \$HOME
for t in --selftest-llm --selftest-touch --selftest-home --selftest-ten --selftest-autokeep; do
	n=\$(./fishsim-w3tank \$t 2>&1 | grep -c '^FAIL' || true); echo "  \$t: \$n failures"; [ "\$n" = 0 ] || exit 1
done
CHROOT
cleanup

step "4/5 installing on the stick"
for p in $(lsblk -lnpo NAME "$DEV" | tail -n +2); do udisksctl unmount -b "$p" >/dev/null 2>&1 || sudo umount "$p" 2>/dev/null || true; done
R="$W/root"; mkdir -p "$R"
sudo mount "$P2" "$R"; mounted+=("$R")
O="$R/opt/pocket-tank"
sudo install -d "$O/sim" "$O/model/out" "$O/assets/sounds"
sudo install -m 755 "$PT/sim/fishsim-w3tank" "$O/sim/pocket-tank"
sudo install -m 644 "$PT/model/out/model_q4.bin" "$PT/model/out/tokenizer.bin" "$O/model/out/"
sudo install -m 644 "$PT/assets/sounds/sounds.bin" "$O/assets/sounds/"
sudo install -m 644 "$PT/LICENSE" "$PT/NOTICE" "$O/" 2>/dev/null || true
sudo install -m 755 "$A/pocket-tank" "$R/usr/local/bin/pocket-tank"
sudo install -m 644 "$A/pocket-tank.desktop" "$R/usr/share/applications/pocket-tank.desktop"
ICON="$PT/apktank/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png"
[ -f "$ICON" ] && sudo install -D -m 644 "$ICON" "$R/usr/share/icons/hicolor/192x192/apps/pocket-tank.png"
sudo chroot "$R" gtk-update-icon-cache -q /usr/share/icons/hicolor 2>/dev/null || true

step "5/5 verifying"
sync
cmp "$PT/sim/fishsim-w3tank" "$O/sim/pocket-tank"
cmp "$PT/model/out/model_q4.bin" "$O/model/out/model_q4.bin"
sudo test -x "$R/usr/local/bin/pocket-tank" || die "launcher missing"
du -sh "$O"
cleanup; trap - EXIT
echo
echo "DONE. On the tablet: Applications menu > Games > Pocket Tank (or run 'pocket-tank' in a terminal)."
echo "The menu button at the top left has Feed, Lights, Keeper, Shop, Help and Quit."
echo "Log on the tablet: ~/.cache/pocket-tank/pocket-tank.log"
