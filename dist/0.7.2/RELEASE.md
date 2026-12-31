**Upgrade before using Third monitor.** An older USB display driver could crash the kernel when KWin replaced a frame. This release fixes buffer ownership and blocks monitor mode with the old driver.

- **LCD shutdown** — A system service clears the screen and requests power off on shutdown or reboot, even with EX6 closed.
- **Driver packages** — Includes rebuilt modules for seven Ubuntu generic kernels, including `7.3.0-23`. Other kernels require matching headers.

### Install or update

Download **EX6-0.7.2-x86_64.AppImage** from Assets. Connect the LCD, quit EX6 from the tray and run as your desktop user.

```bash
cd ~/Downloads
chmod +x EX6-0.7.2-x86_64.AppImage
./EX6-0.7.2-x86_64.AppImage --appimage-extract-and-run --install
```

**Reboot before enabling Third monitor.** A user-only update leaves the old driver in place. If CoolerControl manages cooling, leave **Fan control** off.

The AppImage bundles Qt. The smaller Linux archive requires system Qt 6.8+. Use `SHA256SUMS` to verify either download. The driver fix and LCD shutdown sequence passed simulated tests. Physical hardware validation is pending.

[Installation guide](https://github.com/lethargicpillow/EX6-UHub/blob/main/docs/installation.md) · [Cooling precautions](https://github.com/lethargicpillow/EX6-UHub/blob/main/docs/cooling.md) · [Changes since 0.7.1](https://github.com/lethargicpillow/EX6-UHub/compare/bc385007fb744a5f4141892bbd69a49f4f64f39d...f5b4140da4fd07eecdc07ddee36c806c906e5a94)
