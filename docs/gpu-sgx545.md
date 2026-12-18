# GPU: PowerVR SGX545

The W3-810's GPU is a PowerVR SGX545 (`8086:08cf`, 533 MHz). It runs with the open [powervr_sgx](https://github.com/The1TrueJoe/powervr_sgx) stack: a kernel DRM driver, an open microkernel firmware, and a Mesa driver ("sgx"). The [HP ElitePad 900 project](https://github.com/servidorjarvis1-svg/elitepad-900-linux) brought it up first on the same chip.

## How it fits together

- **Render only.** The driver drives the GPU, not the display. The screen is `simpledrm` (`/dev/dri/card0`) on the firmware's framebuffer, and the GPU is `/dev/dri/renderD128` (its `card1` has no outputs).
- **X**: the `modesetting` driver on `card0` with glamor. Mesa's kmsro pairs the screen with the GPU's render node, so glamor draws on the SGX545.
  - Config: [gpu/20-w3-gpu.conf](../gpu/20-w3-gpu.conf).
- **Boot-time switch**: [gpu/w3-xorg-pick](../gpu/w3-xorg-pick) runs before lightdm, through the drop-in [gpu/lightdm-w3-gpu.conf](../gpu/lightdm-w3-gpu.conf).
  - If `card0` exists (kernel 7.3), it links the X config in and loads `powervr_sgx`.
  - Otherwise (kernel 6.12) it removes the link, so X uses fbdev as before.

| Piece | Version | Where it comes from |
|---|---|---|
| Kernel | Linux 7.3.4 (`7.3.4-w3`), the driver's target | kernel.org, sha256 checked; config [kernel/config-7.3.4-w3](../kernel/config-7.3.4-w3) |
| Kernel patches | ElitePad 7.x patches 0001-0009 (commit `465e241`), this repo's 0100-0102, 0200 (7.3 version in [patches/7.3/](../patches/7.3/)), 0201, and the driver's `drm/shmem` patches | applied by the script, in that order |
| Driver | powervr_sgx release 0.2.4, built into the kernel tree as a module | git tag `v0.2.4` |
| Firmware and Mesa | `sgx545-firmware_0.2.4`, `mesa-sgx_26.2.5+sgx0.2.4` (installs in `/opt/sgx`) | the driver's apt repository, signing key `5C26 DC64 CAEC 6391 0424 E220 E0DD 2B7A D794 C167`; the files are installed directly, with their sha256 pinned in the script, so Mesa cannot move ahead of the kernel driver |
| Debian | 13 "trixie" | the driver's 32-bit Mesa is built for it |

## Installing

Plug the stick into the build laptop, then:

```bash
bash scripts/update-w3-gpu.sh /dev/sdX
```

It takes 2-3 hours, most of it the Debian upgrade, because the stick writes slowly. Its log is `~/Downloads/w3-gpu-log.txt`. The script:

1. Copies the whole stick to `~/w3build/backup/` and checks the copy. `W3_SKIP_BACKUP=1` skips this step.
2. Builds the kernel, or reuses a finished build whose config matches the repository's.
3. Upgrades the stick from Debian 12 to 13 in a chroot. `policykit-1-gnome` is gone in 13, so it adds `lxpolkit` in its place, and also `mesa-utils`.
4. Installs the kernel. The boot menu gets a new first entry, **"W3 Linux (desktop, GPU, kernel 7.3.4-w3)"**. The old entry stays as **"W3 Linux (desktop, kernel 6.12, no GPU)"**. The old menu is saved as `grub.cfg.before-gpu`.
5. Installs the firmware, Mesa and the X files.
6. Checks the files on the stick, then runs a file-system check.

## Tested on the tablet

All with kernel 7.3.4-w3 and Debian 13.8:

- **Driver**: `powervr_sgx` loads and starts the microkernel. dmesg shows `SGX545 1.0.14, 533 MHz` and `open microkernel ukernel-v0.2.4`.
- **OpenGL** (`glxinfo -B`):
  - renderer `PowerVR SGX545`, accelerated;
  - OpenGL 2.1, GLSL 1.20, GLES 2.0.
- **X**: `Xorg.0.log` shows `glamor X acceleration enabled on PowerVR SGX545`. No Mesa version overrides were needed.
- **Everything else**: Wi-Fi, Bluetooth, the on-screen keyboard, SSH and Pocket Tank all work as before.
- **Memory**: about 780 MB in use with the desktop and Pocket Tank open, out of 1966 MB.

Not yet tested:

- Pocket Tank's frame rate on the GPU.
- Turning the window compositor back on.
- The 6.12 fallback entry since the upgrade.

## Limits

- **GPU memory is low memory only.** The i386 kernel maps about 830 MB directly, shared with everything else in the kernel. Driver 0.2.4 has no high-memory support for GPU buffers. ElitePad's kernel patches 0008-0009, which a later driver release needs for that, are already in the kernel.
  - The driver's own notes say a heavy GPU user, such as a web browser, can run out.
- **OpenGL 2.1 / GLES 2.0 only**: no OpenGL 3, no Vulkan.
- **Way back**:
  - pick the 6.12 entry in the boot menu;
  - or set `AccelMethod "none"` in `/usr/local/share/w3/20-w3-gpu.conf` (modesetting without the GPU);
  - or restore the stick from the image in `~/w3build/backup/`.
