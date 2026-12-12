# Linux on the Acer Iconia W3-810 (Atom Z2760 "Clover Trail")

Run a current 32-bit Debian Linux, with touch and Wi-Fi, on the Acer Iconia W3-810 (model ZEIV4), an 8.1" Windows 8 tablet from 2013.
It runs entirely from a USB stick on the tablet's micro-USB OTG port, so Windows on the internal storage stays as it is.

The kernel side stands on the [HP ElitePad 900 Linux project](https://github.com/servidorjarvis1-svg/elitepad-900-linux), which did the hard bring-up work for the same chip (Atom Z2760).
This repository adds what the W3-810 needed on top of that: the boot chain for its 32-bit UEFI, a root filesystem, and a fix for its **Broadcom BCM4330** Wi-Fi.
The ElitePad uses an Atheros chip instead.

## Status

| Part | Status | Notes |
|---|---|---|
| Boot from USB (32-bit UEFI) | ✅ | GRUB 2.12 `bootia32.efi` from Mageia 10, Secure Boot off |
| Kernel | ✅ Linux 6.12.117 i386 | ElitePad 900 patches 0001-0006 + config; boot options `noefi idle=poll button.lid_init_state=open` |
| USB (OTG port: keyboard, stick, hub) | ✅ | ElitePad patches 0001-0002 (EHCI host mode) |
| Touchscreen | ✅ | ElitePad patches 0004-0005 (GPIO `INT33B2`, I2C `INT33B1`) |
| Internal eMMC (64 GB) | ✅ visible | read-only use so far (Windows partitions are read for the Wi-Fi settings file) |
| **Wi-Fi (Broadcom BCM4330, SDIO 02d0:4330)** | ✅ scans and connects (WPA2) | **this repo's patch 0102**; Debian firmware 5.90.195.114 + the tablet's own Wi-Fi settings file copied from the Windows driver ([details](docs/wifi-bcm4330.md)). Wi-Fi Direct (p2p) is not available |
| Desktop | ✅ | Xfce on X11 (software rendering), Onboard on-screen keyboard |
| Battery level | ❌ | battery is read over I2C in a way Linux does not support (`AE_BAD_PARAMETER for GenericSerialBus`); xfce4-power-manager removed because it crashed on it |
| Suspend | ❌ | the chip cannot resume; sleep is masked |
| GPU (PowerVR SGX545) | ❌ not attempted | the ElitePad project has a working open stack; see [known issues](docs/known-issues.md) |
| Sound, cameras, Bluetooth | ❌ not attempted | |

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
5. **On the tablet**: F2 at the Acer logo → *Security*: set a supervisor password → *Boot*: Secure Boot **disabled**. Then boot the stick with F12.
   - On the **first** normal boot, the helper copies the Wi-Fi settings file from Windows and reboots once.
   - Optionally boot **"W3 Linux, Wi-Fi DIAGNOSTIC"** once. It tries the fix, saves a full report plus ACPI tables to the stick, and stores the working driver options.
   - Log in as `w3`, password `w3810`, and change it with `passwd`.

The scripts are re-runnable. Each one checks its own work: checksums, patch markers in the built module, and files read back from the stick.

## Repository layout

```
scripts/   get-bootia32.sh, make-w3-linux-usb.sh, update-w3-wifi.sh, update-w3-wifi-debug.sh
patches/   0100, 0101 (Wi-Fi diagnostics), 0102 (the Wi-Fi fix) for drivers/net/wireless/broadcom/brcm80211/brcmfmac
wifi/      w3-wifi-nvram helper + systemd unit (settings file from Windows, reports, diagnostic runs)
boot/      grub.cfg.example (the menu on a working stick)
docs/      wifi-bcm4330.md, hardware.md, boot-history.md, bootloader.md, known-issues.md, evidence/
```

## The Wi-Fi fix in one paragraph

On this tablet, an SDIO function-1 CMD53 **block-mode** transfer whose start address is not on a block boundary never completes. It ends in a data timeout (`-110`) and leaves the BCM4330 unresponsive.
Byte-mode transfers, and block-mode transfers that start on a block boundary, work.
brcmfmac writes the chip's settings file (nvram) at `ramsize - len`, which is never block-aligned, so the firmware download always failed right after a verified firmware upload.
Patch 0102 makes brcmfmac send the unaligned head of such transfers in byte mode, so every block-mode part starts aligned (`brcmfmac.w3align=1`, the default).
The full investigation, with the SDIO command traces that pin it down, is in [docs/wifi-bcm4330.md](docs/wifi-bcm4330.md).

## Credits and sources

This project would not exist without:

- **[servidorjarvis1-svg/elitepad-900-linux](https://github.com/servidorjarvis1-svg/elitepad-900-linux)** (MIT): Linux on the HP ElitePad 900 G1, the same Atom Z2760. Its work underpins this project:
  - the kernel 6.12 patches (EHCI host mode, the Cloverview GPIO and I2C drivers, SDIO 1.8 V, SCU reset) and kernel config, used here unchanged at commit `bb8adbf`
  - the boot options, especially `idle=poll`, and the note that pinctrl-baytrail must be disabled
  - the lab notes on Clover Trail drivers and EFI framebuffer debugging, which shaped every diagnosis step here
- **[The1TrueJoe/powervr_sgx](https://github.com/The1TrueJoe/powervr_sgx)**: an open driver stack for the PowerVR SGX545, referenced by the ElitePad project. It is the path to GPU acceleration on this chip.
- **The Linux kernel and the brcmfmac driver**, part of the kernel's [brcm80211](https://wireless.docs.kernel.org/en/latest/en/users/drivers/brcm80211.html) code. Its built-in debug code (`CONFIG_BRCMDBG`, firmware read-back verification) and the MMC core's dynamic-debug trace made the root cause visible.
- **[Debian](https://www.debian.org/)**: Debian 12 "bookworm" i386, `debootstrap`, and the `firmware-brcm80211` package. That package ships `brcmfmac4330-sdio.bin` from [linux-firmware](https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git).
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
- The ElitePad patches and config are downloaded from their repository at build time and are not redistributed here. Firmware and the tablet's Wi-Fi settings file are not redistributed either: the scripts fetch the firmware from Debian and copy the settings file from the tablet's own Windows installation.
