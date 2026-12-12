# The boot loader

The W3-810's firmware is 32-bit UEFI, so it only starts `EFI/BOOT/BOOTIA32.EFI`.
The loader used here is **GRUB 2.12 from the Mageia 10 Live Xfce i686 ISO**: the first 32-bit loader that this firmware was seen to start.

| | |
|---|---|
| Source | `Mageia-10-Live-Xfce-i686.iso`, EFI partition `MGAISO-ESP`, `EFI/BOOT/bootia32.efi` |
| ISO SHA-512 | `d7d2622ee8c89c57e1a3489f4a7f49676cb2bd07dfdb4f1b22755d6e2d180cf4cf9ce3dc07fa8ab4be344ea9b47f501b66c67f3b1e162cb11f868b51a656e774` |
| `bootia32.efi` SHA-256 | `1ba009b5f91ebbc40ed046adb4c0d2baf835cdfd5d2a968bc61ac7e1a0c57db1` (692,224 bytes) |
| Config it reads | `EFI/BOOT/grub.cfg` next to itself |

`scripts/get-bootia32.sh` loop-mounts the ISO read-only, copies the file out, and checks both checksums.
The loader binary is not redistributed in this repository, because GRUB is GPL and the source is Mageia's.
The extraction script was written after the fact and has not yet been run against a fresh ISO download; the checksums it enforces are those of the loader that was copied off a Mageia stick and used on the tablet.

On the stick, the menu (see [../boot/grub.cfg.example](../boot/grub.cfg.example)) uses GRUB's `linux` command, the firmware's own EFI loader, with:

```
root=PARTUUID=<root partition> rootfstype=ext4 rootwait rw console=tty0 noefi idle=poll button.lid_init_state=open
```

No initramfs is used: USB storage, EHCI, SCSI disk and ext4 are built into the kernel.
