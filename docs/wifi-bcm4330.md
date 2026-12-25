# Wi-Fi: Broadcom BCM4330 on the W3-810

## Hardware

| | |
|---|---|
| Chip | Broadcom BCM4330 rev 4 (B2), SDIO `02d0:4330`, functions 1 and 2 |
| Module | AzureWave NH660 (from the Windows settings file header: `# Azurewave Release 2012/10/01 / NH660 bgn+BT+FM`) |
| SDIO host | ACPI `INT33BB` UID 2 (`\_SB.SDC1`, Wi-Fi child `\_SB.SDC1.BRCM`), mmc2, 1.8 V only, 50 MHz, 4-bit, SD high-speed |
| Chip RAM | 288 KB (`0x48000`) in three SOCRAM banks: 128 KB, 112 KB and 48 KB (SOCRAM core rev 13); chipcommon rev 39, PMU rev 12 |
| Linux driver | `brcmfmac` (SDIO), firmware `brcm/brcmfmac4330-sdio.bin` from Debian `firmware-brcm80211` |
| Settings (nvram) | `bcm94330fcbga_EVT5.txt` from the Windows driver `bcmdhd63.inf`; copied at first boot to `/lib/firmware/brcm/brcmfmac4330-sdio.txt` |
| Windows driver folder | `Windows\System32\DriverStore\FileRepository\bcmdhd63.inf_x86_*`, which also holds Broadcom's Windows firmware `4330b2rtecdc.bin` |

The ElitePad 900 has an Atheros AR6004 on the same SDIO host type, so its kernel config only enables `ath6kl`.
On the W3-810, `scripts/update-w3-wifi.sh` adds `CONFIG_BRCMFMAC=m` and `CONFIG_BRCMFMAC_SDIO=y`.
ElitePad patch 0006 (power the 1.8 V-only SDIO host at 1.8 V, but advertise 3.3 V to the card) is what makes the BCM4330 enumerate at all.

## Symptom

```
brcmfmac: brcmf_fw_alloc_request: using brcm/brcmfmac4330-sdio for chip BCM4330/4
brcmfmac: brcmf_sdiod_ramrw: membytes transfer failed
brcmfmac: brcmf_sdio_download_nvram: error -110 on writing 708 nvram bytes at 0x00047d3c
brcmfmac: brcmf_sdio_download_firmware: dongle nvram file download failed
brcmfmac: brcmf_sdio_htclk: Failed access turning clock off: -16
brcmfmac: brcmf_sdio_htclk: HT Avail request error: -16
```

## Investigation, in order

Each step changed one thing and was measured on the tablet.

1. **Settings file missing at first probe.** This was fixed by copying it from Windows before the driver loads.
   Reloading the driver afterwards does **not** power-cycle the chip, so the helper reboots once after copying the file instead.
   Result: same `-110`.
2. **SDIO ADMA off** (`sdhci.debug_quirks=0x40`, plain DMA). Result: same `-110`, so ADMA is not the cause.
3. **Debug build** (`CONFIG_BRCMDBG` plus `-DDEBUG` for brcmfmac only), with an MMC core command trace through dynamic debug (`file drivers/mmc/core/core.c +p`). Results:
   - HT clock: turned on cleanly.
   - Firmware (223,581 bytes, `0x0`-`0x36d5d`): written **and read back with no mismatch** by `brcmf_sdio_verifymemory`. The SDIO link works at 50 MHz, 4-bit.
   - Window `0x40000`: set by three CMD52s, all OK.
   - The nvram write is one CMD53 (`arg 9dfa780b`: write, function 1, block mode, incrementing address `0xfd3c`, 11 blocks of 64). The command is accepted (`resp 0`), but the data phase never completes: after 1.3 s, `0 bytes transferred: -110`. After that, every access fails with `-16`.
4. **Patch 0100 (diagnostic): RAM bank power-down?** It logged the SOCRAM and PMU state before the nvram write:
   - All PMU resources were up: `res_state = min_res_mask = max_res_mask = 0xfbf`.
   - The three banks have no power-down array. `bankpda` does not exist on this core and reads fail with `-84`.
   - Single-word reads at `0x3fff0`, `0x3fffc`, `0x40000` and `0x47ffc` all succeeded.

   Ruled out: the top of RAM is powered and readable.
5. **Patch 0101 (diagnostic): write tests, stopping at the first failure:**
   - **T1**: 704 bytes at `0x37800` (SDIO address `0xf800`, block-aligned, 11 blocks). **Write OK, readback matches.**
   - **T2**: 708 bytes at `0x37d3c`, in the same healthy bank as T1 but with the same SDIO address pattern as the nvram write (`0xfd3c`, 11 blocks + 4 bytes). **Hangs: `-110`.**

   T1 and T2 are the same command (CMD53 write, function 1, block size 64, 11 blocks) except for the start address.
   The raw trace is in [evidence/wifi-write-tests.txt](evidence/wifi-write-tests.txt).

## Root cause

On this tablet, an SDIO function-1 **block-mode CMD53 whose start address is not a multiple of the block size never completes**: it ends in a data timeout and wedges the chip.
Byte-mode CMD53s at any address, and block-mode CMD53s at block-aligned addresses, work.

brcmfmac places the nvram at `rambase + ramsize - nvram_len`. That address is almost never block-aligned, and for this nvram (708 bytes) it is `0x47d3c`, SDIO address `0xfd3c`.
Everything before it (firmware upload and read-back) starts at window offset 0, which is block-aligned.
Other BCM4330 boards on other SDIO hosts handle unaligned block transfers, which is why this has not been seen upstream.
It is not known whether the hang comes from the Clover Trail SDIO host or from the chip's function-1 backplane access as this host drives it.
The fix sidesteps the transfer pattern either way.

## Fix: patch 0102

`patches/0102-w3-brcmfmac-sdio-aligned-block-writes.patch` changes `brcmf_sdiod_ramrw()` in `bcmsdh.c`.
Function-1 RAM transfers go through `brcmf_sdiod_ramxfer()`, which:
- sends any unaligned head up to the next block boundary in byte mode
- sends the aligned middle as whole blocks
- sends the tail of a block or less in byte mode

The total length is rounded to 32 bits, as the original code does.

| Transfer | Before | With `w3align=1` |
|---|---|---|
| nvram, 708 bytes at `0xfd3c` | block `0xfd3c` × 11 (**hangs**), byte `0xfffc` × 4 | byte `0xfd3c` × 4, block `0xfd40` × 11 |
| firmware chunk, 32 KB at `0x8000` | block × 511, block × 1 | unchanged |
| verify read, 2 KB at `0xe800` | block × 32 | unchanged |

Module option `brcmfmac.w3align`:
- `1` (default): aligned block mode
- `2`: byte mode only
- `0`: original behaviour

The split was simulated against a copy of the MMC core's byte/block decision (`sdio_io_rw_ext_helper`) for every transfer seen in the traces.
Unpatched, the simulation reproduces the exact hanging command.

## Result (verified on the tablet, 2026-12-12)

The diagnostic boot (v4 helper) succeeded on **attempt 1**: Debian's firmware with patch 0102 at its default `w3align=1`. The byte-mode-only and Windows-firmware fallbacks were not needed.

- **All four write tests pass**, including **T2**, the exact pattern that used to hang. The driver now sends it as one 4-byte byte-mode CMD53 at `0xfd3c` (`arg 95fa7804`), then 11 aligned blocks at `0xfd40` (`arg 9dfa800b`), and both complete. This matches the simulation command for command.
- **Firmware:** `BCM4330/4 wl0: Jan 23 2013 17:46:35 version 5.90.195.114 FWID 01-cafa6b3e`.
- **Networks:** `wlan0` came up, NetworkManager listed about 20 networks in range, and connecting to a WPA2 network worked.
- **Saved setting:** `options brcmfmac w3align=1` in `/etc/modprobe.d/w3-brcmfmac.conf`. That is the same as the default.

Evidence: [evidence/wifi-fix-verified.txt](evidence/wifi-fix-verified.txt).

Harmless messages that remain:
- `p2p-dev-wlan0 … timeout`: this 2013 firmware cannot create the Wi-Fi Direct device that NetworkManager asks for. Normal Wi-Fi is unaffected.
- `ND offload err = -52` and several `feature check failed: -23`: the firmware predates those features.
- `mmc2: CMD8 -110` at boot: normal SDIO card detection.

The Windows driver's setup file (`bcmdhd63.inf`) sets only Wi-Fi options, such as power saving and roaming, and no SDIO bus settings.
So Windows avoids the hang inside its own SD bus driver, not through a driver setting that Linux could copy.

## Slow Wi-Fi while a Bluetooth LE device is away (2026-12-23)

**Symptom:** very slow downloads and lag, with a strong signal (-33 dBm) and a 65 Mbit/s link rate. Sending worked at about 4 Mbit/s; receiving managed 0.1 Mbit/s or stalled.

**Cause:** Wi-Fi and Bluetooth share the BCM4330's radio. A Bluetooth LE mouse was paired but not connected. For such a device the kernel scans 30 ms out of every 60 ms (`DISCOV_LE_SCAN_WIN_FAST`/`INT_FAST`) for as long as it is away, and Wi-Fi reception collapses above about 0.5 Mbit/s.

**Fix:** a longer scan interval in `/etc/bluetooth/main.conf` (units of 0.625 ms):

```
[LE]
ScanIntervalAutoConnect=1024
ScanWindowAutoConnect=48
```

`scripts/update-w3-bluetooth.sh` sets this as part of the normal setup, and `scripts/update-w3-gpu.sh` adds it to sticks whose Bluetooth was set up earlier.
Both use `wifi/w3-wifi-tune.sh`, which holds the values, and install it on the stick as `w3-wifi-tune`.
The Debian 13 upgrade keeps the changed file, and the internal-storage installer copies it with the rest of the system.

On a tablet that is already set up, copy the script over and run it once; `undo` reverts it:

```
scp wifi/w3-wifi-tune.sh w3@<the tablet's address>:
ssh -t w3@<the tablet's address> 'sudo bash w3-wifi-tune.sh install'
```

Measured from a PC to the tablet, one run of about 7 s per setting, mouse away:

| Scan | Wi-Fi power saving | UDP received at 2 Mbit/s | UDP received at 10 Mbit/s | TCP |
|---|---|---|---|---|
| 30 of 60 ms (kernel default) | on | 10% | 2% | failed |
| **30 of 640 ms** | on | 100% | 90% | 20.6 Mbit/s |
| 30 of 1280 ms | on | 100% | 82% | 27.5 Mbit/s |
| 30 of 1280 ms | off | 100% | 92% | 21.3 Mbit/s |
| 30 of 640 ms | off | 100% | 76% | 24.4 Mbit/s |
| Bluetooth off | off | 100% | 91% | 21.6 Mbit/s |

The rows below the first differ by no more than the runs vary, so 640 ms was chosen because the mouse is found sooner, and power saving stays on.
With the 640 ms setting installed, two later runs gave 14.5 and 25.0 Mbit/s.
Not measured: Wi-Fi speed while a Bluetooth device is connected, or during a device search.

## Running the diagnostics yourself

Boot **"W3 Linux, Wi-Fi DIAGNOSTIC"** from the stick's menu. This entry sets `modprobe.blacklist=brcmfmac log_buf_len=16M w3wifidiag`, and the helper `wifi/w3-wifi-nvram` then:

- Collects the tablet's ACPI tables, the Windows Broadcom driver's `.inf`, settings files and firmware (read-only), and the ACPI power state of `SDC1`/`BRCM`. It also collects GPIOs, interrupts and the SDIO host settings, into `w3diag/` on the stick's boot partition.
- Loads brcmfmac with `debug=0x00120006` (TRACE, INFO, SDIO, FWCON) and the MMC command trace on. It tries, power-cycling the SDIO host between attempts:
  1. `w3align=1` with the write tests (`w3diag=3`)
  2. `w3align=2`
  3. Broadcom's Windows firmware via `alternative_fw_path=w3win`
- Stops at the first attempt that gives a `wl*` interface, saves the options to `/etc/modprobe.d/w3-brcmfmac.conf`, and lists the visible networks.

The summary is `w3wifi-debug.txt`, and each attempt's full kernel log is `w3diag/attemptN.txt`.

**Privacy:** `w3diag/acpi/` contains every ACPI table, including `MSDM`, which holds the tablet's Windows product key.
The summary also lists nearby Wi-Fi network names. Don't publish these files as they are.
Normal boots write a short status to `w3wifi.txt`. On the tablet, these files are under `/boot/efi/` and readable with `sudo`.

## Upstreaming

Patch 0102 applies to all brcmfmac SDIO users when `w3align=1`. That is harmless for aligned transfers, but it adds two or three extra commands to unaligned ones.
An upstream version would more likely be an MMC-host quirk for this SDIO host, or a brcmfmac SDIO setting enabled from DMI or ACPI matching.
Patches 0100 and 0101 are diagnostics only.
