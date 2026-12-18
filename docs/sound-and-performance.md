# Sound, cameras, speed and the internal-storage install

Measurements below come from the stick's inspection report (`tune/w3-inspect`); the excerpt is in [evidence/perf-inspect.txt](evidence/perf-inspect.txt).

## Sound

| What | State |
|---|---|
| Internal speakers, headphone jack, microphones | ❌ |
| Bluetooth headphones and speakers | set up (PipeWire with Bluetooth audio), not yet tested with a headset |
| USB sound adapters on the OTG hub | set up (`snd-usb-audio`), not yet tested |

The tablet's own audio is a Realtek RT5640 codec on `\_SB.I2C5` at `0x1c` (ACPI `RTEK`, `INTCCFFD`), behind the Cloverview audio DSP. The DSP is ACPI `AUD0` (`INT33B3`), described as the "Cloverview Low Power Audio Engine", at `0xFFAE0000`.
Linux has no driver for this DSP. The upstream Intel Atom audio driver covers Bay Trail, Cherry Trail and Merrifield, not Clover Trail.
The HP ElitePad 900 project, on the same chip, reaches the codec but has not yet powered the DSP's memory; see its `docs/audio-sst-cloverview.md`.
Until then, sound goes out over Bluetooth or USB. `scripts/update-w3-sound-perf.sh` sets this up:
- PipeWire, `pipewire-pulse`, WirePlumber and `libspa-0.2-bluetooth`;
- pavucontrol and the Xfce panel volume plugin;
- `snd-usb-audio` in the kernel.

## Cameras

❌, not possible at the moment. The DSDT lists two OmniVision OV2722 sensors (`CAM0` on `\_SB.I2C1`, `CAM3` on `\_SB.I2C4`, ACPI `INT33FB`). Their images go through Clover Trail's image processor (ISP2300), which has two problems:
- Its firmware (`shisp_css15.bin`) is not in linux-firmware.
- The kernel's `atomisp` driver handles only the later ISP2400/2401.

## Speed

Measured on the tablet (kernel 6.12.117, root file system on the USB stick):

| Item | Value |
|---|---|
| CPU frequency | `acpi-cpufreq`, 600-1800 MHz, runs at 1.8 GHz (`intel_pstate` does not support this CPU) |
| CPU idle | `acpi_idle`. With `idle=poll` the cores never rest; with `processor.max_cstate=1 intel_idle.max_cstate=1` they use C1 (HLT) |
| Busy-loop test | about 13% faster with C1 than with `idle=poll`, most likely because polling hyper-threads take execution resources from the busy one |
| USB stick | read 24 MB/s, **write 2.3 MB/s** |
| Internal storage (eMMC, `MCG8GA`, 4-bit 50 MHz) | read 24 MB/s |
| Boot to desktop | about 22 s (firmware 3.3 s, GRUB 6.9 s, kernel 3.5 s, userspace 8.2 s) |
| Temperature | not readable: the ACPI thermal zone reports -273 °C |

`update-w3-sound-perf.sh` and `update-w3-internal.sh` add the following:

- **C1 idle by default** in every boot entry. A test session with C1 ran without a freeze. An `idle=poll` entry is kept in case one appears.
- **zram swap**: compressed swap in RAM, half of the 2 GB, using `lzo-rle`. That is the compressor the kernel's zram has; `lz4` is not built in, and zram failed with it.
- **Fewer writes to the stick**:
  - the system journal is kept in RAM;
  - write-back happens in small batches (`vm.dirty_bytes` 32 MB), so a large write no longer stalls the desktop.
- **Less background work**:
  - no automatic apt runs;
  - no waiting for the network at boot;
  - blueman's helper starts on demand instead of at boot (it took 5.6 s);
  - the window compositor is off, because with software rendering it costs CPU on every redraw. It has not been tried on the GPU yet.
- **Inspection report** `w3-inspect`, run on request with `systemctl start w3-inspect`. It covers storage layout, CPU frequency and idle, memory, disk speeds, boot time and sound.

GPU acceleration is a separate update: kernel 7.3.4 with the open PowerVR driver, on Debian 13. See [gpu-sgx545.md](gpu-sgx545.md).

## Installing on the internal storage

> **Status: prepared, not yet run on the tablet.** This section will be updated with the result.

The biggest remaining limit is the stick's 2.3 MB/s writes. The internal layout is:

| Partition | Size | Contents |
|---|---|---|
| p1 "Recovery" | 400 MB | Windows recovery |
| p2 ESP | 100 MB | Windows boot manager; Acer firmware file |
| p3 MSR | 128 MB | |
| p4 "Acer" | 49 GiB | Windows, 21 GB used |
| p5 | 350 MB | the Windows Recovery Environment (`Recovery/WindowsRE/Winre.wim`), so not spare |
| p6 "Push Button Reset" | 8.3 GB | Acer factory-reset image |

The chosen layout shrinks Windows to 30 GiB and puts Linux in the freed space, keeping every Windows partition.
`update-w3-internal.sh` installs `ntfs-3g`, `gdisk` and `rsync` on the stick, plus the installer `tune/w3-install-internal`.
The installer runs only from the boot entry **"INSTALL Linux to internal storage"** (`w3install` on the kernel command line). It goes through these steps:

1. **Checks.** It stops, without changing anything, if:
   - the system is not running from USB;
   - partition 4 is not the NTFS "Acer" volume;
   - `ntfsresize --info` refuses, which usually means Windows was not fully shut down (Fast Startup);
   - Windows would be left with less than 4 GiB free.
2. **Countdown.** It waits 20 seconds; holding the power button cancels.
3. **Backup.** It saves the GPT to the stick: `w3diag/gpt-before-install.bin`.
4. **Resize.** `ntfsresize` shrinks Windows to 30 GiB. Partition 4 is then recreated with the same start sector, type, name and unique GUID, which is what Windows' boot configuration refers to.
5. **New partition.** It creates partition 7, `W3LINUX` (ext4, about 19 GiB), between p4 and p5, and copies the running system there with rsync.
6. **Boot menu.** It adds "W3 Linux (internal storage)" as the first, default entry on the stick's menu and logs to `w3install.txt` on the stick.

The kernel and GRUB stay on the stick, so the stick is still needed to start Linux. Windows runs a one-time disk check after the resize.
