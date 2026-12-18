# Acer Iconia W3-810: hardware as seen by Linux

Values below were read on the tablet with kernel 6.12.117 plus the ElitePad patches, unless noted otherwise. Raw excerpt: [evidence/hardware-ids.txt](evidence/hardware-ids.txt).

| Part | Identification | Linux driver / state |
|---|---|---|
| CPU | Intel Atom Z2760, 2 cores / 4 threads, **32-bit only** ([Intel ARK](https://www.intel.com/content/www/us/en/products/sku/70105.html)) | i386 kernel; `idle=poll` required (deep idle never wakes) |
| Firmware | **32-bit UEFI**, Secure Boot on by default | GRUB `bootia32.efi`; set a supervisor password before Secure Boot can be turned off |
| RAM | 2 GB | |
| GPIO | ACPI `INT33B2` | ElitePad Cloverview GPIO driver (patch 0004). Stock kernels bind pinctrl-baytrail to it, which breaks GPIO lookups and the lid state |
| I2C | ACPI `INT33B1` | `i2c-designware` with ElitePad patch 0005; the battery (`\_SB.I2C2.BATC`) uses an ACPI GenericSerialBus access that Linux rejects |
| Touchscreen | HID over I2C | `i2c-hid-acpi` + `hid-multitouch`: works |
| USB (micro-USB OTG) | EHCI, ACPI-enumerated | ElitePad patches 0001-0002 (ACPI IDs, `_DSM` to host mode after reset): keyboard, hub and USB stick work |
| eMMC | ACPI `INT33BA`, mmc0, card name `MCG8GA`, 58.2 GiB | `sdhci-acpi`, 50 MHz 4-bit. Partitions: p1 "Recovery" (NTFS), p2 ESP (FAT32), p3 (no file system, probably MSR), p4 "Acer" (NTFS, holds Windows), p5 (NTFS), p6 "Push Button Reset" (NTFS) |
| microSD | ACPI `INT33BB` UID 0 (mmc1) | detected, not tested |
| Wi-Fi | ACPI `INT33BB` UID 2 (mmc2), **Broadcom BCM4330** SDIO `02d0:4330` | `brcmfmac` + patch 0102, see [wifi-bcm4330.md](wifi-bcm4330.md) |
| UART | ACPI `INT33BC` ×3 (`\_SB.URT0`-`URT2`), Penwell-type HSU at `0xFFA28080`/`…100`/`…180` | `8250_clv` (this repo's patch 0200): ttyS4-ttyS6, PIO |
| Bluetooth | ACPI `BCM2E12` (`\_SB.URT0.BTH1`), BCM4330B1, AzureWave module (factory address prefix `D0:E7:82`) | `hci_uart` (hci_bcm) with patch 0201 options `w3_gpios=1 w3_no_irq=1`, see [bluetooth-bcm4330.md](bluetooth-bcm4330.md) |
| GPU | PowerVR SGX545 (`8086:08cf`), 533 MHz, core revision 1.0.14 | kernel 7.3.4: open `powervr_sgx` driver, render only, with the screen on `simpledrm` ([gpu-sgx545.md](gpu-sgx545.md)); kernel 6.12: EFI framebuffer only (software rendering) |
| TPM | `MSFT0101` | firmware bug message at boot, harmless |

## Stock-kernel symptoms, from the Debian 12 installer kernel 6.1 (unpatched)

- `sdhci-acpi INT33BA/INT33BB: error -ENXIO: IRQ index 0 not found`: storage and Wi-Fi hosts get no interrupt.
- `gpio gpiochip1 (INT33B2:01): failed to get GPIO descriptor`: pinctrl-baytrail has bound the Clover Trail GPIO controller.
- `ACPI Error: No handler for Region [ERAM] … GenericSerialBus` under `\_SB.I2C2.BATC`: the I2C controller has no driver.
- USB keyboard works in GRUB but not in Linux, because EHCI is not in host mode.
- Without `idle=poll`, the system freezes at the first idle moment.
