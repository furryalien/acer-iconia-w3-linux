#!/usr/bin/env bash
# Wi-Fi speed on the W3-810. The setup scripts put this on the stick as /usr/local/sbin/w3-wifi-tune and run
# "config" on it. On the tablet:  sudo w3-wifi-tune install|undo|status   (or: sudo bash w3-wifi-tune.sh ...)
#
# Wi-Fi and Bluetooth share one radio in the BCM4330. While a paired Bluetooth LE device (a mouse, say) is away,
# the kernel listens for it 30 ms out of every 60 ms, and Wi-Fi reception collapses. "install" makes it listen
# for 30 ms every 640 ms instead (BlueZ settings, in units of 0.625 ms). Bluetooth restarts once.
# Options go after sudo, as in "sudo W3_SCAN=2048,48 w3-wifi-tune install":
#   W3_SCAN=interval,window  other scan values
#   W3_POWERSAVE=off         also turn Wi-Fi power saving off (it made no measurable difference)
# Results: docs/wifi-bcm4330.md.
# "config ROOT" only writes the setting into the system mounted at ROOT. "undo" puts everything back.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
ROOT=
if [ "${1:-}" = config ]; then
	ROOT="${2:-}"; [ -n "$ROOT" ] && [ -d "$ROOT/etc" ] || { echo "usage: $0 config ROOT"; exit 1; }
fi
CONF="$ROOT/etc/bluetooth/main.conf"
SCAN="${W3_SCAN:-1024,48}"; [[ "$SCAN" =~ ^[0-9]+,[0-9]+$ ]] || { echo "bad W3_SCAN"; exit 1; }
NMC=/etc/NetworkManager/conf.d/50-w3-wifi-powersave.conf
grep -qE '^#?ScanIntervalAutoConnect=' "$CONF" && grep -qE '^#?ScanWindowAutoConnect=' "$CONF" ||
	{ echo "no scan settings in $CONF"; exit 1; }

# scan INTERVAL WINDOW, or "scan default"
scan() {
	if [ "$1" = default ]; then
		sed -i -E 's/^#?(Scan(Interval|Window)AutoConnect)=.*/#\1=/' "$CONF"
	else
		sed -i -E "s/^#?ScanIntervalAutoConnect=.*/ScanIntervalAutoConnect=$1/; s/^#?ScanWindowAutoConnect=.*/ScanWindowAutoConnect=$2/" "$CONF"
	fi
}
# The kernel keeps the last values it was given, so its own defaults (60/30 ms) have to be sent once to go back.
restart_bt() { systemctl restart bluetooth; sleep 3; bluetoothctl power on >/dev/null 2>&1 || true; sleep 1; }
[ -n "$ROOT" ] || IF="$(basename "$(ls -d /sys/class/net/wl* | head -1)")"
ps_set() { iw dev "$IF" set power_save "$1"; }
status() {
	grep -E '^#?Scan(Interval|Window)AutoConnect=' "$CONF"
	iw dev "$IF" get power_save; [ -f "$NMC" ] && echo "$NMC installed" || echo "no $NMC"
	echo "bluetooth: $(systemctl is-active bluetooth)"
}

case "${1:-}" in
config)
	scan "${SCAN%,*}" "${SCAN#*,}"
	grep -qx "ScanIntervalAutoConnect=${SCAN%,*}" "$CONF" && grep -qx "ScanWindowAutoConnect=${SCAN#*,}" "$CONF" ||
		{ echo "scan settings not written to $CONF"; exit 1; }
	echo "Bluetooth LE background scan: ${SCAN#*,} of every ${SCAN%,*} slots (0.625 ms) in $CONF" ;;
install)
	scan "${SCAN%,*}" "${SCAN#*,}"; restart_bt
	if [ "${W3_POWERSAVE:-on}" = off ]; then
		mkdir -p "${NMC%/*}"
		printf '# W3-810: Wi-Fi power saving off (2 = disable); see docs/wifi-bcm4330.md\n[connection]\nwifi.powersave=2\n' > "$NMC"
		ps_set off; nmcli general reload conf
	fi
	status; echo W3-WIFI-TUNE-INSTALLED ;;
undo)
	scan 96 48; restart_bt; scan default
	rm -f "$NMC"; nmcli general reload conf; ps_set on; status; echo W3-WIFI-TUNE-UNDONE ;;
status) status ;;
*) echo "usage: sudo $0 install|undo|status, or config ROOT"; exit 1 ;;
esac
