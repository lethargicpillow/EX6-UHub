# EX6-UHub

Independent Linux controller for the Phanteks EX6 Max, NexLinq Hub V3 and LCD10-HD. Built for Kubuntu x86_64 on KDE Plasma Wayland. Rust handles USB and monitoring. The desktop app uses Qt Quick and C++.

## Version 0.7.1

**Cooling advisory.** Do not use 0.6.0 or 0.7.0 to open the hub, including for lighting. One system reported 10% PWM at 100 °C with the session open. Motherboard control returned after exiting EX6. Quit those versions and check that external cooling responds before starting workloads. The 0.7.1 supervisor has been tested with simulated devices only. Leave Fan control off on systems using external cooling.

[Source and prebuilt programs](https://github.com/lethargicpillow/EX6-UHub/raw/refs/heads/main/dist/0.7.1/ex6-0.7.1-linux-x86_64.tar.gz) · [Checksums](dist/0.7.1/SHA256SUMS)

To assemble the prebuilt AppImage from this checkout, run the following from the repository root. The script verifies SHA-256 before making the file executable.

```bash
./dist/0.7.1/assemble.sh
cp dist/0.7.1/EX6-0.7.1-x86_64.AppImage ~/Downloads/
```

### Upgrade from 0.6.0 or 0.7.0

Choose **Quit EX6** in the tray. If you already installed the DRM module and udev rules for this kernel and USB port, update just the app. Display and lighting profiles are retained. Earlier hub curves are replaced in memory with updated presets. Review them before connecting. The old SDK startup option migrates to external lighting control.

```bash
cd ~/Downloads
chmod +x EX6-0.7.1-x86_64.AppImage
./EX6-0.7.1-x86_64.AppImage --appimage-extract-and-run --install --user-only && ~/.local/lib/phanteks-ex6/start
```

### First installation or new kernel

Stop ex6-native with Enter if it is running. Connect the LCD and save open work before loading a third-party kernel module. Run as your desktop user. The installer uses sudo for udev rules, the module and the system service.

```bash
cd ~/Downloads
chmod +x EX6-0.7.1-x86_64.AppImage
./EX6-0.7.1-x86_64.AppImage --appimage-extract-and-run --install && ~/.local/lib/phanteks-ex6/start
```

Launch Phanteks EX6 Max from the KDE application menu. Launching again shows the existing window. Under **Settings**, choose login startup, delay, tray visibility, window behavior and display mode. Hub access is never restored automatically, including from old lighting preferences.

## Controls

- **Display** switches between **Widgets** and **Third monitor**. Choose one of ten layouts and configure the slots in the preview. The monitor is an independent 1600 × 720 DRM output. Arrange it in KDE Display Configuration and choose its wallpaper in Plasma. The advertised 60 Hz mode does not measure rendered FPS.
- **Lighting** offers synchronized or per-zone effects for the fans and three strips. Select a color or palette and, where supported, direction and speed. **Apply** only works inside an explicitly confirmed, supervised hub session. The standalone lighting commands have been disabled because the shared session can take over cooling.
- **OpenRGB integration** releases the entire Hub V3 HID session and hides the lighting editor. Select the physical device in OpenRGB and rescan there if necessary. This requires native hub support in OpenRGB. No SDK server runs. Hub fan commands are unavailable during handoff because lighting and fan control share the interface. Stop external access before switching back.
- **Fan control** defaults to off. Leave it off if another program manages cooling. EX6 can still display RPM and save local channel names. In this state EX6 does not open the hub, even for lighting or a thermal event. Display and system monitoring work independently.
- **Motherboard fans** use the optional local [CoolerControl API](https://docs.coolercontrol.org/). Enable fan control and press **Connect** to query 127.0.0.1 on port 11987. If required, enter a CoolerControl access token for this session. Choose a channel, a temperature source and an existing Graph profile, then confirm **Assign profile**. Only profiles for that source appear. Create or edit curves and their sensor inputs in CoolerControl. Disconnecting leaves CoolerControl in charge of the assigned profile. EX6 does not write motherboard PWM directly.
- **Hub V3** exposes one PWM port. Fans on that port share the same signal. Connect the hub explicitly to configure its source and curve. The board's FAN 1 and FAN 7 are separate from that port.

### Guarded hub sessions (experimental)

Only use with a known working motherboard fallback. Do the first check at idle, with no other USB hub controller active. Select **Fans → Fan control → Connect hub → Start check**. Check physical fan response and the RPM readout. Release immediately if speed fails to rise. Do not induce overheating to test the override.

- The controller checks the V1.00.01 product identity and CPU package sensor before starting. It requests a flat 100% curve, checks the hub source, PWM and tachometer, then enables the selected input. Startup needs at least two full-speed samples, at least 2.5 seconds, reported PWM ≥ 98% and RPM ≥ 1000 and ≥ 75% of the observed full-speed peak.
- Normal operation uses the V3 five-point curve, at least 40% duty and 100% by 80 °C. EX6 computes the expected response independently. For motherboard PWM, EX6 monitors a minimum instead of predicting the board's curve. Very low PWM or RPM triggers a full-speed request immediately on receipt. Other persistent shortfalls trigger the same override.
- **80 °C on CPU or a valid GPU reading overrides every hub profile**, including motherboard and GPU inputs. The override requests 100% using a flat CPU curve. Recovery requires 10 continuous seconds at or below 70 °C and full-speed feedback. Full speed can also be requested manually for the rest of the session.
- The Rust worker samples CPU separately from NVIDIA, supervises the hub even when the window is hidden and checks incoming PWM and RPM. Missing or stale CPU data, loss of a required GPU reading or a speed fault latches a 100% request. If full speed cannot be confirmed or feedback disappears, EX6 attempts full speed and session release, alerts the user and does not reconnect. Check that external control actually resumes. The log shows measured values and targets.
- These limits are application choices for this build. Commands, tachometer feedback and session release are not guaranteed by hardware. Software cannot protect against power loss, USB failure, forced termination, firmware ignoring commands, or loss of cooling despite fan rotation. The hub reports one tachometer and cannot verify each fan or the pump.

## Runtime and driver

The AppImage bundles Qt 6.8.2, Qt Network, QML, Wayland and XCB plugins, ICU, image plugins, source code and prebuilt modules. It relies on desktop libraries including libproxy.so.1, systemd, udev, kmod and procps. FFmpeg is optional for widget background files. Install missing utilities with `sudo apt install ffmpeg curl jq libproxy1v5 kmod`.

Monitor mode requires the original aic-render 1.5.2. The installer reuses a verified installed copy or one in ~/Downloads/ex6-native-0.1.0. Otherwise get-render retrieves the [ArtInChip release](https://gitee.com/artinchip/d215/tree/master/release_package/20251217/Linux) and verifies checksums. It extracts the renderer without installing the DEB or running its scripts. For offline installation put UsbDisplay_Linux_1.5.2_amd64_20261027.deb in ~/Downloads. Retry with `~/.local/lib/phanteks-ex6/get-render`.

Prebuilt modules cover Ubuntu 7.3.0-9, -10, -11, -15, -23, -24 and -28 generic. For other kernels the installer attempts a local build. Install matching build tools and headers with `sudo apt install build-essential linux-headers-$(uname -r)`. Compatibility with future kernels is unverified. Secure Boot requires a trusted module signature. EX6 does not change Secure Boot policy. There is no DKMS update. Repeat full installation after a kernel or LCD USB port change. Reboot after changing ports.

The phanteks-ex6-drm.service unit loads the module for the detected LCD port at boot independently of desktop autostart. The service does not switch display mode or set fan speeds. Disable loading with `sudo systemctl disable phanteks-ex6-drm.service` and reboot.

## Diagnostics

```bash
~/.local/lib/phanteks-ex6/start --check
~/.local/lib/phanteks-ex6/start --scan
tail -n 50 ~/.local/state/phanteks-ex6/ex6.log
systemctl status phanteks-ex6-drm.service --no-pager
```

If the LCD remains in monitor mode (33c3:0e05) after a crash, quit EX6 and ex6-native and run `~/.local/lib/phanteks-ex6/start --restore`. Widget mode is 1f3a:6504. The hub is 0416:737f. Qt profiles and preferences live in ~/.config/phanteks-ex6/ex6-ui.conf.

## Build and verification

The tarball includes prebuilt binaries. Use `./install.sh` from its extracted directory with system Qt 6.8+ and QML modules QtQuick, Controls, Dialogs, Layouts, Templates, Window, QtQml WorkerScript and Qt.labs.folderlistmodel. To build from source use Rust 1.85+, Cargo, g++, qt6-base-dev, qt6-base-dev-tools and qt6-declarative-dev.

```bash
./build.sh
cargo test --locked
bash tests/gui.sh
```

GUI tests use a temporary home and simulated hardware. For AppImage builds on Debian 13 amd64, also install qt6-wayland, qt6-image-formats-plugins, squashfs-tools and the QML modules above. Run `./packaging/appimage.sh /path/to/runtime-x86_64`. Extract the image with `./EX6-0.7.1-x86_64.AppImage --appimage-extract` to inspect or replace shared libraries.

The device behavior and layouts were informed by the supplied NexLinq Windows package and UI examples. No Windows application code or DLLs are bundled. The patched ArtInChip UsbDisplay 1.5.2 module source, GPL-2.0 terms and changes are in driver/, driver/COPYING and ex6.patch. The patch limits device matching and adds counters. For the original package see ArtInChip above. Library notices are in the AppImage licenses directory. Qt 6.8.2 sources for qt6-base, qt6-declarative, qt6-wayland, qt6-imageformats, qt6-svg and dependency sources are available from [Debian Sources](https://sources.debian.org/). The [AppImage runtime](https://github.com/AppImage/type2-runtime/commit/fedfad5) license is in packaging/runtime-COPYING.
