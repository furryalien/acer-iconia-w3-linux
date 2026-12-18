# Known issues and next steps

| Issue | Details | Possible way forward |
|---|---|---|
| No battery level in the desktop | `\_SB.I2C2.BATC._BIX` (battery information) reads over I2C through an ACPI GenericSerialBus region; Linux returns `AE_BAD_PARAMETER`. The charge and status still read from `/sys/class/power_supply/BATC` (`capacity`, `status`: tested 33%, Charging), and Pocket Tank shows them. UPower fails on the battery and is masked: every program that asked it waited 25 s. xfce4-power-manager crashed on it (`libupower-glib.so`) and was removed, which also removes brightness keys | a small panel indicator that reads `/sys`; an ACPI table override, or a battery driver that talks to the fuel gauge over I2C directly |
| No suspend | Clover Trail cannot resume from s2idle (ElitePad notes agree); sleep targets are masked and the lid is ignored | none known |
| GPU buffers in low memory only | powervr_sgx 0.2.4 takes GPU buffers from the roughly 830 MB the i386 kernel maps directly; a heavy GPU user such as a web browser can run out ([details](gpu-sgx545.md)) | a later driver release with high-memory buffers; ElitePad's kernel patches 0008-0009 for it are already in the 7.3.4 kernel |
| No built-in sound | Realtek RT5640 behind the Cloverview audio DSP (`INT33B3`), which has no Linux driver; Bluetooth and USB audio work | in progress in the ElitePad project |
| No cameras | two OV2722 sensors (`INT33FB`) behind the ISP2300: no `atomisp` support for it and its firmware (`shisp_css15.bin`) is not in linux-firmware | none known |
| Runs from USB | the stick writes at 2.3 MB/s | installer prepared (shrinks Windows to 30 GiB), not yet run; GRUB and the kernel stay on the stick |
| No temperature reading | the ACPI thermal zone reports -273 °C | none known |
| No Wi-Fi Direct (p2p) | the 2013 BCM4330 firmware times out creating `p2p-dev-wlan0`; normal Wi-Fi works | none needed for normal use |
| Bluetooth audio untested | PipeWire with Bluetooth audio is installed, no headset tried yet | |
| Bluetooth never sleeps | the host-wake IRQ is ignored (`hci_uart.w3_no_irq=1`), so runtime PM is off | test `w3_no_irq=0` with the Cloverview GPIO driver's edge interrupts |
| Bluetooth patches are local | 0200 (new UART driver) and 0201 (hci_bcm options) | 0200 is a candidate for upstream as an `INT33BC` ID in a Penwell-aware 8250 driver; 0201 would become a DMI quirk |
| Wi-Fi patch is local | patch 0102 changes all brcmfmac SDIO transfers that start unaligned | see the upstreaming notes in [wifi-bcm4330.md](wifi-bcm4330.md) |
