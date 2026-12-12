# What was tried before the working setup

This page records each attempt and why it failed, so nobody has to repeat them.

| Attempt | Result | Why |
|---|---|---|
| postmarketOS / Ubuntu Touch | not attempted | no port exists for x86 Windows tablets; Ubuntu Touch needs a device-specific Halium port |
| Android-x86 9.0 r2 (32-bit) with a self-built `bootia32.efi` | "boot failed" | the GRUB build step failed and left a 0-byte `bootia32.efi`. Android-x86 would in any case have no GPU acceleration (no free PowerVR driver) |
| Mageia 10 Live Xfce i686 (`dd` of the ISO) | stuck at "Starting Mageia live system…" | GRUB worked (the menu appeared); the kernel never printed anything |
| Mageia + `noefi`, `gfxpayload=keep`, `earlyprintk=efi,keep` | blank screen | GRUB's boot-loader debug output showed it handed over to the kernel cleanly; the kernel cleared the screen and died silently |
| Mageia + `linuxefi` (EFI handover) | blank screen | same as above |
| Debian 12 i386 installer kernel (6.1), Mageia's GRUB, `noefi acpi=off nosmp hpet=disable nokaslr mem=1536M` | reached the language screen **once**; other boots stalled at "frame buffer" | the stall was the slow `earlyprintk=efi,keep` console; dropping it fixed that |
| Debian installer, same options with ACPI on | language screen, but **no keyboard** | stock EHCI is not in host mode (needs ElitePad patches 0001-0002) |
| Debian installer + an on-screen diagnostic add-on | never ran | the system froze when idle: needs `idle=poll` |
| **ElitePad-patched kernel 6.12.117 + Debian 12 i386 rootfs on USB** | ✅ boots, keyboard and touch work | the setup in this repository |
| + `ath6kl` (ElitePad Wi-Fi) | no Wi-Fi | the W3-810 has a Broadcom BCM4330, not Atheros |
| + `brcmfmac` | `-110` writing nvram | unaligned SDIO block writes, fixed by patch 0102 ([wifi-bcm4330.md](wifi-bcm4330.md)) |

## Takeaways for other Clover Trail tablets

- Boot through a 32-bit UEFI GRUB (`bootia32.efi`). The `linux` command (firmware loader) is what is used with the patched kernel; `linuxefi` is in the menu but has not been tested with it.
- Use `noefi idle=poll button.lid_init_state=open` (from the ElitePad project).
- A stock distribution kernel boots at best to a screen with no USB, no storage and no touch. The ElitePad patches are needed.
- The Debian installer's own kernel cannot finish an install. Build the root filesystem with `debootstrap --arch=i386` from another PC instead.
