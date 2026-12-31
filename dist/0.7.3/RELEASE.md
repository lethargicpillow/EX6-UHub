**Fixes AppImage installation on systems with multiple kernels.** The installer now copies all required kernel modules and the LCD shutdown helper out of the user-only FUSE mount before invoking `sudo`. This resolves `install: cannot stat … Permission denied`.

### If installation stopped partway

Quit EX6 from the tray, connect the LCD and run the full installer as your desktop user.

```bash
cd ~/Downloads
chmod +x EX6-0.7.3-x86_64.AppImage
./EX6-0.7.3-x86_64.AppImage --install
```

**Reboot before using Third monitor.** The app reports 0.7.3. The display driver remains at 0.7.2. If the full 0.7.2 installation already succeeded, no reinstall is required.

The AppImage includes Qt. The smaller archive uses system Qt 6.8+. If FUSE is unavailable, use `--appimage-extract-and-run --install`.

[Installation guide](https://github.com/lethargicpillow/EX6-UHub/blob/main/docs/installation.md) · [Troubleshooting](https://github.com/lethargicpillow/EX6-UHub/blob/main/docs/troubleshooting.md)
