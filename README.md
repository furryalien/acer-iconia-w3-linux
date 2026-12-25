# Linux on the Acer Iconia W3-810 (Atom Z2760 "Clover Trail")

Run a current 32-bit Debian Linux, with touch, Wi-Fi and Bluetooth, on the Acer Iconia W3-810 (model ZEIV4), an 8.1" Windows 8 tablet from 2013.
It runs entirely from a USB stick on the tablet's micro-USB OTG port, so Windows on the internal storage stays as it is.

The kernel side stands on the [HP ElitePad 900 Linux project](https://github.com/servidorjarvis1-svg/elitepad-900-linux), which did the hard bring-up work for the same chip (Atom Z2760).
This repository adds what the W3-810 needed on top of that: the boot chain for its 32-bit UEFI, a root filesystem, a fix for its **Broadcom BCM4330** Wi-Fi, and a driver for the Clover Trail UART that carries its Bluetooth.
The ElitePad uses an Atheros chip instead.

## Status

| Part | Status | Notes |
|---|---|---|
| Boot from USB (32-bit UEFI) | ✅ | GRUB 2.12 `bootia32.efi` from Mageia 10, Secure Boot off |
| Kernel | ✅ Linux 6.12.117 i386; 7.3.4 with the GPU update | ElitePad 900 patches 0001-0006 + config (7.3.4: their 7.x patches 0001-0009, config `kernel/config-7.3.4-w3`); boot options `noefi idle=poll button.lid_init_state=open` |
| USB (OTG port: keyboard, stick, hub) | ✅ | ElitePad patches 0001-0002 (EHCI host mode) |
| Touchscreen | ✅ | ElitePad patches 0004-0005 (GPIO `INT33B2`, I2C `INT33B1`) |
| Internal eMMC (64 GB) | ✅ visible | read-only use so far (Windows partitions are read for the Wi-Fi settings file) |
| **Wi-Fi (Broadcom BCM4330, SDIO 02d0:4330)** | ✅ scans and connects (WPA2) | **this repo's patch 0102**; Debian firmware 5.90.195.114 + the tablet's own Wi-Fi settings file copied from the Windows driver ([details](docs/wifi-bcm4330.md)). Wi-Fi Direct (p2p) is not available |
| **Bluetooth (BCM4330, ACPI `BCM2E12` on UART `INT33BC`)** | ✅ pairs and works (tested with a mouse) | **this repo's patches 0200** (new Cloverview UART driver) **and 0201** (hci_bcm GPIO options); patch file taken from the Windows driver as its INF names it ([details](docs/bluetooth-bcm4330.md)). Bluetooth audio is set up (PipeWire) but not yet tested |
| Desktop | ✅ | Xfce on X11, drawn on the GPU (glamor) after the GPU update, otherwise in software; compositor off |
| On-screen keyboard | 🧪 set up, not yet tested on the tablet | Onboard, docked at the bottom; pops up when a text field gets the focus (accessibility bus), floating icon to show or hide it |
| SSH server | ✅ key login works, password refused | OpenSSH, keys only: the build laptop's public key logs in as `w3`; the password is never accepted over the network |
| Sound | ⚠️ Bluetooth and USB audio only | PipeWire with Bluetooth audio, USB sound adapters; the built-in speakers need the Clover Trail audio DSP, which has no Linux driver ([details](docs/sound-and-performance.md)) |
| Speed tuning | ✅ | light CPU idle (C1) instead of `idle=poll`, about 13% faster on busy work; zram swap; fewer writes to the stick; less background work; boot menu waits 2 s; UPower off |
| Install on internal storage | 🧪 prepared, not yet run | shrinks Windows to 30 GiB and installs into the freed space, from a dedicated boot entry ([details](docs/sound-and-performance.md#installing-on-the-internal-storage)) |
| Battery level | ❌ | battery is read over I2C in a way Linux does not support (`AE_BAD_PARAMETER for GenericSerialBus`); xfce4-power-manager removed because it crashed on it |
| Suspend | ❌ | the chip cannot resume; sleep is masked |
| **GPU (PowerVR SGX545)** | ✅ OpenGL 2.1 / GLES 2.0, X uses glamor on it | kernel 7.3.4 with the open powervr_sgx driver 0.2.4, its firmware and Mesa, on Debian 13; the GPU renders, simpledrm shows the screen; GPU buffers in low memory only ([details](docs/gpu-sgx545.md)) |
| Cameras | ❌ | two OV2722 sensors behind the ISP2300 image processor: no driver and no firmware for it |

## Quick start

You need a Linux PC with internet (tested on Ubuntu 24.04 x86-64), an 8 GB+ USB stick, a micro-USB OTG hub, and a USB keyboard for the first boots.

1. **Get the 32-bit UEFI boot loader** from the official Mageia 10 Live Xfce i686 ISO ([docs/bootloader.md](docs/bootloader.md)):
   ```
   bash scripts/get-bootia32.sh ~/Downloads/Mageia-10-Live-Xfce-i686.iso
   ```
2. **Build the stick**: patched kernel + Debian 12 i386 + Xfce. This takes about an hour, and the stick is erased.
   ```
   bash scripts/make-w3-linux-usb.sh /dev/sdX
   ```
3. **Add Broadcom Wi-Fi**: the driver, firmware, and settings-file helper.
   ```
   bash scripts/update-w3-wifi.sh /dev/sdX
   ```
4. **Add the Wi-Fi fix** (patch 0102), the diagnostic patches and the v4 helper:
   ```
   bash scripts/update-w3-wifi-debug.sh /dev/sdX
   ```
5. **Add Bluetooth**: the UART driver and hci_bcm options (patches 0200/0201), bluez + blueman, the Bluetooth helper,
   and the scan setting that keeps Bluetooth from stalling Wi-Fi ([details](docs/wifi-bcm4330.md#slow-wi-fi-while-a-bluetooth-le-device-is-away-2026-12-23)):
   ```
   bash scripts/update-w3-bluetooth.sh /dev/sdX
   ```
6. **Optional, sound and speed**: PipeWire with Bluetooth audio, USB sound, zram, light CPU idle and other tuning:
   ```
   bash scripts/update-w3-sound-perf.sh /dev/sdX
   bash scripts/update-w3-internal.sh /dev/sdX
   ```
   The second script also adds the **"INSTALL Linux to internal storage"** boot entry, which shrinks Windows (read [the details](docs/sound-and-performance.md#installing-on-the-internal-storage) first).

   **On-screen keyboard and SSH** (a stick built before these were in the main build): Onboard's missing pieces, so it pops up
   on text fields, and an SSH server that takes this laptop's public key (`~/.ssh/id_ed25519.pub` or similar; make one with `ssh-keygen -t ed25519`):
   ```
   bash scripts/update-w3-ssh-keyboard.sh /dev/sdX
   ```
   Then `ssh w3@<the tablet's address>` (`hostname -I` on the tablet shows it).

   **GPU**: kernel 7.3.4 with the open PowerVR driver, Debian 13, Mesa, and X on the GPU. It backs up the stick to this laptop first
   and takes 2-3 hours; the 6.12 kernel stays in the boot menu ([details](docs/gpu-sgx545.md)):
   ```
   bash scripts/update-w3-gpu.sh /dev/sdX
   ```
7. **On the tablet**: F2 at the Acer logo → *Security*: set a supervisor password → *Boot*: Secure Boot **disabled**. Then boot the stick with F12.
   - On the **first** normal boot, the helper copies the Wi-Fi settings file from Windows and reboots once.
   - Optionally boot **"W3 Linux, Wi-Fi DIAGNOSTIC"** once. It tries the fix, saves a full report plus ACPI tables to the stick, and stores the working driver options.
   - Bluetooth comes up about a minute after boot (blue icon in the panel). Its report is `w3bt.txt` on the stick.
   - Log in as `w3`, password `w3810`, and change it with `passwd`.

The scripts are re-runnable. Each one checks its own work: checksums, patch markers in the built module, and files read back from the stick.

## Repository layout

```
scripts/   get-bootia32.sh, make-w3-linux-usb.sh, update-w3-wifi.sh, update-w3-wifi-debug.sh, update-w3-bluetooth.sh,
           update-w3-sound-perf.sh, update-w3-internal.sh, update-w3-pocket-tank.sh, update-w3-ssh-keyboard.sh,
           update-w3-gpu.sh
patches/   0100, 0101 (Wi-Fi diagnostics), 0102 (the Wi-Fi fix) for brcmfmac;
           0200 (Cloverview UART driver, drivers/tty/serial/8250), 0201 (hci_bcm options, drivers/bluetooth);
           7.3/: 0200 for kernel 7.3
kernel/    config-7.3.4-w3 (the kernel with the GPU driver)
gpu/       the X config for the GPU and the boot-time switch between it and fbdev (kernel 6.12)
wifi/      w3-wifi-nvram helper + systemd unit (settings file from Windows, reports, diagnostic runs);
           w3-wifi-tune.sh (keeps Bluetooth from stalling Wi-Fi; used by the setup scripts, and on a running tablet)
bluetooth/ w3-bt-setup helper + systemd unit + modprobe config (patch file from Windows, bring-up, report)
apps/      pocket-tank/: the launcher (one copy at a time) and menu entry for Pocket Tank full screen (scripts/update-w3-pocket-tank.sh)
onboard/   Onboard's defaults (docked, pops up on text fields) and the accessibility-bus setting it needs
ssh/       the SSH server's settings (keys only)
tune/      tuning files (zram, sysctl, journal, session), the w3-inspect report and the internal-storage installer
boot/      grub.cfg.example (the menu on a working stick)
docs/      wifi-bcm4330.md, bluetooth-bcm4330.md, gpu-sgx545.md, sound-and-performance.md, hardware.md, boot-history.md, bootloader.md, known-issues.md, evidence/
```

## The Wi-Fi fix in one paragraph

On this tablet, an SDIO function-1 CMD53 **block-mode** transfer whose start address is not on a block boundary never completes. It ends in a data timeout (`-110`) and leaves the BCM4330 unresponsive.
Byte-mode transfers, and block-mode transfers that start on a block boundary, work.
brcmfmac writes the chip's settings file (nvram) at `ramsize - len`, which is never block-aligned, so the firmware download always failed right after a verified firmware upload.
Patch 0102 makes brcmfmac send the unaligned head of such transfers in byte mode, so every block-mode part starts aligned (`brcmfmac.w3align=1`, the default).
The full investigation, with the SDIO command traces that pin it down, is in [docs/wifi-bcm4330.md](docs/wifi-bcm4330.md).

## Bluetooth in one paragraph

The Bluetooth half of the BCM4330 sits on the SoC's high-speed UART, which ACPI calls `INT33BC`. No Linux driver binds that ID, so serdev never saw the Bluetooth device.
Patch 0200 adds `8250_clv`, an ACPI driver for that UART, reusing the Penwell code in `8250_mid` (same register block and fractional baud clock).
`hci_bcm` then binds `BCM2E12`. Patch 0201 adds options to map this tablet's four GPIOs (host wake plus three outputs, which the Windows INF names `BT_WAKE`, `BT_RST_N` and `BT_SHUTDOWN_N`).
The helper copies the patch file that the Windows INF names. Details: [docs/bluetooth-bcm4330.md](docs/bluetooth-bcm4330.md).

## Apps

**[Pocket Tank](https://github.com/furryalien/pocket-tank)** (`main`): its PC simulator, with the 14M-parameter model as the fishes' brain, runs full screen on the tablet.
`scripts/update-w3-pocket-tank.sh /dev/sdX` clones it at a pinned commit and builds it in a Debian 12 i386 chroot for the Atom (`-march=bonnell`). It then installs it on the stick: Applications > Games > Pocket Tank.
Pocket Tank's own `make W3TANK=1` build (`-DPT_TABLET`, see its `w3tank/README.md`) uses the home tank's 720-row world. We build it 1280 wide (`W3TANK_W=1280`) so it is drawn pixel for pixel, with a 40-pixel band above and below; the default 1152 x 720 fills the 1280 x 800 screen but has to be stretched, and on the Atom that cut it from 28.6 to 20.5 frames a second. It reuses the Android build's touch menu, with Quit added, and the auto-keeper.
The battery is read from `/sys` on its own thread (asking UPower froze the fish every few seconds), and any frame of 250 ms or more is logged as `slow frame` in `~/.cache/pocket-tank/pocket-tank.log`. The launcher starts one copy at a time.

## Credits and sources

This project would not exist without:

- **[servidorjarvis1-svg/elitepad-900-linux](https://github.com/servidorjarvis1-svg/elitepad-900-linux)** (MIT): Linux on the HP ElitePad 900 G1, the same Atom Z2760. Its work underpins this project:
  - the kernel 6.12 patches (EHCI host mode, the Cloverview GPIO and I2C drivers, SDIO 1.8 V, SCU reset) and kernel config, used here unchanged at commit `bb8adbf`
  - the boot options, especially `idle=poll`, and the note that pinctrl-baytrail must be disabled
  - the lab notes on Clover Trail drivers and EFI framebuffer debugging, which shaped every diagnosis step here
- **[The1TrueJoe/powervr_sgx](https://github.com/The1TrueJoe/powervr_sgx)**: an open driver stack for the PowerVR SGX545, referenced by the ElitePad project: the kernel driver, microkernel firmware and Mesa driver used here (release 0.2.4), and its Clover Trail notes.
- **The Linux kernel and the brcmfmac driver**, part of the kernel's [brcm80211](https://wireless.docs.kernel.org/en/latest/en/users/drivers/brcm80211.html) code. Its built-in debug code (`CONFIG_BRCMDBG`, firmware read-back verification) and the MMC core's dynamic-debug trace made the root cause visible.
- **The kernel's serial and Bluetooth code**: `8250_mid` (Intel MID/Penwell UART, Heikki Krogerus and Intel), on which `8250_clv` is based, and the serdev bus and `hci_bcm`/`btbcm` drivers, whose ACPI GPIO handling and BCM4330B1 support made Bluetooth a small patch rather than a new driver.
- **[BlueZ](http://www.bluez.org/)** and **[Blueman](https://github.com/blueman-project/blueman)**: the Bluetooth stack and the pairing UI on the stick.
- **[Debian](https://www.debian.org/)**: Debian 12 "bookworm" i386 (13 "trixie" after the GPU update), `debootstrap`, and the `firmware-brcm80211` package. That package ships `brcmfmac4330-sdio.bin` from [linux-firmware](https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git).
- **[Mageia](https://www.mageia.org/)**: its 32-bit live image carries the GRUB 2.12 `bootia32.efi` that this tablet's firmware starts. The [Mageia wiki's Linx-7 32-bit EFI guide](https://wiki.mageia.org/en/Linx-7_tablet_dual_boot) pointed to it.
- **[franga2000's "Ubuntu on Acer Aspire Switch 10"](https://gist.github.com/franga2000/2154d09f864894b8fe84)**: notes for a related Acer tablet that also has 32-bit UEFI. They cover the `bootia32.efi` approach and the Acer BIOS steps (supervisor password, then Secure Boot off), which apply to the W3-810 too.
- **Debugging references for the SDIO timeout:**
  - The [Infineon community thread on brcmfmac nvram `-110`](https://community.infineon.com/t5/Wi-Fi-Bluetooth-for-Linux/Unable-to-test-CYW43438-on-any-OS-over-SDIO/td-p/151838), where this signature is described as a basic SDIO communication problem.
  - The [meson-mx-sdhc MANUAL_STOP fix](https://patchwork.kernel.org/project/linux-mmc/patch/20211219153442.463863-2-martin.blumenstingl@googlemail.com/), which fixed the same symptom on another host. It pointed the search at multi-block SDIO transfers.
- **[Intel ARK: Atom Z2760](https://www.intel.com/content/www/us/en/products/sku/70105.html)**: the CPU is 32-bit only, which rules out 64-bit distributions.
- **[Android-x86](https://www.android-x86.org/)**: tried first. Clover Trail's PowerVR GPU has no free driver, and its boot path did not get far here. See [docs/boot-history.md](docs/boot-history.md).

## License

- Scripts, the helper, and the docs: MIT (see `LICENSE`).
- Kernel patches in `patches/`: GPL-2.0-only, the same as the Linux kernel they modify.
- The ElitePad patches and config are downloaded from their repository at build time and are not redistributed here. Firmware, the tablet's Wi-Fi settings file and the Bluetooth patch file are not redistributed either: the scripts fetch the Wi-Fi firmware from Debian and copy the settings file and the Bluetooth patch file from the tablet's own Windows installation.
