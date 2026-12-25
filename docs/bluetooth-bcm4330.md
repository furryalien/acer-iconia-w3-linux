# Bluetooth: BCM4330 on the Cloverview UART

**Result:** Bluetooth works. The controller comes up at 4 Mbit/s with its Windows patch file, and a Bluetooth mouse pairs and works through Blueman.
Evidence: [evidence/bt-verified.txt](evidence/bt-verified.txt).

## What the hardware is

The BCM4330 is a Wi-Fi + Bluetooth combo chip. Wi-Fi uses SDIO ([wifi-bcm4330.md](wifi-bcm4330.md)); Bluetooth uses a UART.
The module appears to be an AzureWave NH661: the controller's factory address has AzureWave's prefix `D0:E7:82`, and the Windows driver installs the "AZW NH661" patch file for it.

From the DSDT:

| ACPI device | What it is |
|---|---|
| `\_SB.URT0`, `URT1`, `URT2` | `INT33BC` "Cloverview UART Controller": 16550-compatible high-speed UARTs at `0xFFA28080` / `0xFFA28100` / `0xFFA28180`, IRQs 0x3c-0x3e |
| `\_SB.UDMS` | `INTL0004`, the UART DMA engine at `0xFFA28400` (not used) |
| `\_SB.URT0.BTH1` | `BCM2E12`, the Bluetooth controller |

`BTH1`'s resources are:
- a `UartSerialBus` at 115200 baud on `\_SB.URT0`
- a `GpioInt`: GPO0 pin 40, edge, active low (host wake)
- three `GpioIo` outputs: GPO1 pins 73, 58 and 14

The Windows driver's INF (`btwserialbus.inf`, section `Pinole_Shutdown2.NT.AddReg`) names those three outputs, in order, as:
- `BT_WAKE`, active high
- `BT_RST_N`
- `BT_SHUTDOWN_N`

The same INF sets `RAMPatchFileName` to `BCM4330B1_002.001.003.0967.0973.hcd`.

## What was missing in Linux, and the two patches

The Bluetooth side was already there: `hci_bcm` lists `BCM2E12`, and `btbcm` knows the BCM4330B1 (subversion `0x4103`) and loads `brcm/BCM4330B1.hcd`.
The serial port under it was the gap.

**Patch 0200: `8250_clv`, a driver for `INT33BC`.**
No kernel driver matches `INT33BC`. `8250_dw` has the Bay Trail/Lynx Point IDs, and `8250_mid` binds the same UART block only when it appears on PCI (Medfield/Penwell).
The register layout is the Penwell HSU's: three ports 0x80 apart, DMA at +0x400, and a fractional baud clock at PS (0x30), MUL (0x34) and DIV (0x38).
`8250_clv` is a small ACPI platform driver that reuses `8250_mid`'s Penwell setup:
- PORT_16750, MMIO;
- a 50 MHz reference clock, with `8250_clv.freq=` to override it;
- the same PS/MUL/DIV arithmetic, which gives exact rates for 115200, 921600, 3000000 and 4000000 baud;
- PIO only, with no DMA.

It registers the port with the ACPI platform device as parent. That is what lets serdev find `BTH1` and hand it to `hci_bcm`.
At probe it also logs the UART registers and a scratch-register test, so an unpowered port would be obvious. All three ports respond.

**Patch 0201: `hci_bcm` options (`hci_uart.*`).**
`hci_bcm` expects either 2 GPIOs plus an IRQ, or 3 GPIOs with the interrupt first or last. This DSDT has a `GpioInt` followed by **three** `GpioIo`.
The patch adds three opt-in parameters, and logs the ACPI resources and GPIOs it found:

| Parameter | Effect |
|---|---|
| `w3_gpios=1` | maps them as host-wake (pin 40), device-wakeup (pin 73), shutdown (pin 58) and an active-low reset (pin 14) |
| `w3_no_irq=1` | ignores the host-wake interrupt, which also turns off runtime PM, so the controller stays powered |
| `w3_oper_speed=N` | overrides the 4 Mbit/s operating speed |

With `w3_gpios=1`, all three outputs are driven **high** while the controller is on. That matches the Windows INF:
- pin 73 is `BT_WAKE`, which is active high;
- pin 58 is `BT_RST_N` and pin 14 is `BT_SHUTDOWN_N`, which are both active low, so high means released.

The mapping was designed before the INF was read: it drives every line high while on, which is right whichever role each pin has. The INF later confirmed the roles.

## Firmware

The Windows driver store has 13 BCM4330B1 patch files, one per module vendor (AzureWave, USI, Mitsumi, Murata, Ampak, Semco, Foxconn…). Each file names its module inside.
A wrong file still starts the controller; the first test ran with the "AZW Module665" file. It may tune the radio for a different module, though.
The helper therefore reads `btwserialbus.inf` (UTF-16) and takes the file named by `RAMPatchFileName` for `ACPI\BCM2E12`. It copies that file, read-only, to `/lib/firmware/brcm/BCM4330B1.hcd`.
The patch file is not redistributed here.

The chip holds its own factory address in OTP, so no address needs to be set.
If a chip only reported Broadcom's default `43:30:B1:00:00:00`, the kernel would look for a `BDADDR` EFI variable, but this tablet boots with `noefi`. For that case the helper sets the Wi-Fi address + 1.

## How it runs on the stick (`bluetooth/`)

| File | Role |
|---|---|
| `w3-bt.conf` (modprobe.d) | `blacklist hci_uart`, so it is not loaded before the patch file is in place |
| `w3-bt-setup` + `.service` | runs at boot, after the root and EFI partitions are mounted, then: |

`w3-bt-setup` does the following at each boot:
1. On the first boot only, it resolves and copies the patch file.
2. It loads `hci_uart` with `w3_gpios=1 w3_no_irq=1`. If the controller does not come up, it falls back through 115200 baud and the stock GPIO mapping, and it remembers the settings that worked.
3. It runs a short device scan that records only counts and signal strengths.
4. It writes everything to `w3bt.txt` on the EFI partition, and copies the Windows INF and patch files to `w3diag/bt/` for reference.

`scripts/update-w3-bluetooth.sh` does the rest on the PC:
- applies patches 0200 and 0201;
- enables `SERIAL_DEV_BUS` and `SERIAL_DEV_CTRL_TTYPORT` (built in), plus `SERIAL_8250_CLV`, `BT`, `BT_HCIUART` (with `SERDEV` and `BCM`), RFCOMM, BNEP, HIDP and `UHID` as modules;
- raises `SERIAL_8250_RUNTIME_UARTS` to 8, so the three new ports get free slots;
- installs `bluez`, `blueman` and `rfkill`;
- makes the background scan for paired Bluetooth LE devices gentler, so it does not stall Wi-Fi ([why](wifi-bcm4330.md#slow-wi-fi-while-a-bluetooth-le-device-is-away-2026-12-23));
- verifies the result on the stick.

## Limits

- Bluetooth audio: `update-w3-sound-perf.sh` adds PipeWire with Bluetooth audio; not yet tested with a headset ([sound-and-performance.md](sound-and-performance.md)).
- The host-wake interrupt is not used (`w3_no_irq=1`), so the controller is never put to sleep. That costs some battery, but avoids depending on the Cloverview GPIO driver's edge interrupts for wake-up. It has not been tested with the IRQ enabled.
- The UART runs without DMA. At 4 Mbit/s with a 64-byte FIFO this is fine for input devices and file transfer, but has not been load-tested.
