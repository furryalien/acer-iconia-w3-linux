# Known issues and next steps

| Issue | Details | Possible way forward |
|---|---|---|
| No battery level | `\_SB.I2C2.BATC._BIX` reads over I2C through an ACPI GenericSerialBus region; Linux returns `AE_BAD_PARAMETER`. xfce4-power-manager crashed on it (`libupower-glib.so`) and was removed, which also removes brightness keys | an ACPI table override, or a small battery driver that talks to the fuel gauge over I2C directly |
| No suspend | Clover Trail cannot resume from s2idle (ElitePad notes agree); sleep targets are masked and the lid is ignored | none known |
| Software rendering only | PowerVR SGX545 | ElitePad's open SGX545 stack (kernel 7.x, Mesa from [The1TrueJoe/powervr_sgx](https://github.com/The1TrueJoe/powervr_sgx)); this would need a kernel 7.x build |
| No sound | Realtek RT5640 + Intel SST DSP | in progress in the ElitePad project |
| No cameras | ISP firmware not in linux-firmware | none known |
| Runs from USB only | the internal eMMC still holds Windows | installing to eMMC is possible now that it is visible; not done |
| No Wi-Fi Direct (p2p) | the 2013 BCM4330 firmware times out creating `p2p-dev-wlan0`; normal Wi-Fi works | none needed for normal use |
| No Bluetooth audio | no sound server on the stick and no sound driver for the tablet | add PipeWire once sound works |
| Bluetooth never sleeps | the host-wake IRQ is ignored (`hci_uart.w3_no_irq=1`), so runtime PM is off | test `w3_no_irq=0` with the Cloverview GPIO driver's edge interrupts |
| Bluetooth patches are local | 0200 (new UART driver) and 0201 (hci_bcm options) | 0200 is a candidate for upstream as an `INT33BC` ID in a Penwell-aware 8250 driver; 0201 would become a DMI quirk |
| Wi-Fi patch is local | patch 0102 changes all brcmfmac SDIO transfers that start unaligned | see the upstreaming notes in [wifi-bcm4330.md](wifi-bcm4330.md) |
