[EX6-UHub](../README.md) / Installation

# Install or upgrade

Use the **AppImage** on Kubuntu x86_64 with KDE Plasma Wayland. It includes Qt 6.8.2, QML, Wayland and XCB plugins, and the patched display modules. The renderer for **Third monitor** is fetched separately.

> [!IMPORTANT]
> Save your work. Connect the LCD to the USB port you plan to use and quit EX6 from the tray. If the old `ex6-native` tool is running, press Enter in its terminal to stop it. Do not start monitor mode with a driver from 0.7.1 or earlier.

## Before installing

| Requirement | What to check |
| --- | --- |
| Desktop | systemd, udev, kmod, procps and `libproxy.so.1`. FFmpeg is optional for background images. |
| Ubuntu generic kernel | Prebuilt modules cover 7.3.0-9, -10, -11, -15, -23, -24 and -28. Check with `uname -r`. |
| Other kernels | The installer tries a local build. Install matching headers with `sudo apt install build-essential linux-headers-$(uname -r)`. Compatibility varies. |
| Secure Boot | You need a trusted module signature. EX6 leaves Secure Boot policy unchanged. |

If any required desktop packages or download tools are missing, install them with `sudo apt install curl jq libproxy1v5 kmod procps`. Add `ffmpeg` for image backgrounds.

## AppImage

Download the [AppImage and SHA256SUMS](../dist/README.md) into the same directory. Check for an `OK` result before running the installer.

```bash
cd ~/Downloads
sha256sum --check --ignore-missing SHA256SUMS
chmod +x EX6-0.7.3-x86_64.AppImage
./EX6-0.7.3-x86_64.AppImage --appimage-extract-and-run --install
```

The installer copies the app to `~/.local/lib/phanteks-ex6`, creates a KDE menu entry and requests administrator access for udev rules, the kernel module and two system services. It leaves any loaded driver in memory until reboot. **Do not use `--user-only` for this upgrade.**

## After reboot

```bash
cat /sys/module/aic_drm_ud/version
systemctl is-active phanteks-ex6-panel.service
```

Expect **0.7.2** and **active**. EX6 0.7.3 ships the unchanged 0.7.2 display driver. If either check fails, keep **Third monitor** off and [check the logs](troubleshooting.md#driver-and-panel).

Open **Phanteks EX6 Max** from the KDE menu. Start with **Display → Widgets → Apply**. Review [cooling precautions](cooling.md) before connecting the hub.

## Renderer and offline setup

Monitor mode needs ArtInChip `aic-render` 1.5.2. EX6 reuses a verified installed copy or one in `~/Downloads/ex6-native-0.1.0`. Otherwise it downloads the [vendor package](https://gitee.com/artinchip/d215/tree/master/release_package/20251217/Linux), verifies SHA-256 and extracts the renderer without installing the DEB or running its scripts.

For an offline install, put `UsbDisplay_Linux_1.5.2_amd64_20261027.deb` in `~/Downloads` first. Retry a failed download with `~/.local/lib/phanteks-ex6/get-render`. Widgets work without the renderer.

## Linux archive

The [smaller archive](../dist/README.md) includes prebuilt programs and source. It uses [system Qt and QML modules](build.md#dependencies). Verify the archive with the same checksum command, then run the installer as your desktop user and reboot.

```bash
cd ~/Downloads
tar -xzf ex6-0.7.3-linux-x86_64.tar.gz
cd ex6-0.7.3
./install.sh
```

## Kernel or USB port changes

EX6 uses a port-specific system service. Repeat the full installation after a kernel upgrade or moving the LCD to another USB port, then reboot. There is no automatic DKMS rebuild.

To stop loading the module at boot, quit EX6, run `sudo systemctl disable phanteks-ex6-drm.service` and reboot. The separate LCD shutdown service remains enabled.
