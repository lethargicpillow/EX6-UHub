[EX6-UHub](../README.md) / Troubleshooting

# Troubleshooting

## Driver and panel

Run the following after a full install and reboot.

```bash
uname -r
cat /sys/module/aic_drm_ud/version
systemctl status phanteks-ex6-drm.service phanteks-ex6-panel.service --no-pager
journalctl -b -u phanteks-ex6-drm.service --no-pager
```

| Symptom | Next step |
| --- | --- |
| AppImage 0.7.2 reports `cannot stat` with `Permission denied` | Quit EX6. Use 0.7.3 or retry the same file with `--appimage-extract-and-run --install` as your desktop user. Reboot after success. |
| Missing version or anything other than 0.7.2 | Keep **Third monitor** off. Check kernel headers, Secure Boot and the [full installation](installation.md). A user-only update cannot replace the driver. |
| Changed kernel or moved the cable | Reinstall with the LCD connected, then reboot. The driver binds only to the configured LCD USB port. |
| Missing renderer | Run `~/.local/lib/phanteks-ex6/get-render` or use the [offline package](installation.md#renderer-and-offline-setup). |
| LCD stuck in monitor mode | Quit EX6 and stop `ex6-native`. For an AppImage install, run `~/.local/lib/phanteks-ex6/start --restore`. |
| Lighting controls disabled | Check [who owns the hub](controls.md#lighting). Leave EX6 fan control off if another app handles cooling. |
| Unexpected fan speed | Release the hub and confirm external control immediately. Avoid load until cooling responds. See [fan control](cooling.md). |

## Test shutdown blanking

The system service runs even if EX6 is closed. During an orderly shutdown it waits for the configured USB port, returns the LCD to widget mode, checks LCD10-HD rev 0200 with firmware V1.0.0.3, sends a black background and full-screen layout, then requests power off. It leaves the fan hub alone.

To test without shutting down, first confirm the service is active. Quit EX6 from the tray, then run the following. **The LCD should go dark.**

```bash
sudo systemctl restart phanteks-ex6-panel.service
journalctl -b -u phanteks-ex6-panel.service --no-pager
```

Restarting runs the stop action and arms the service again. Apply widgets or start monitor mode to wake the LCD. Inspect a previous shutdown with `journalctl -b -1 -u phanteks-ex6-panel.service --no-pager`.

USB writes alone cannot confirm physical blanking under standby power. A kernel hang or sudden power loss can prevent the service from running.

## Collect diagnostics

For an AppImage installation, check the installed files and scan the USB devices.

```bash
~/.local/lib/phanteks-ex6/start --check
~/.local/lib/phanteks-ex6/start --scan
tail -n 50 ~/.local/state/phanteks-ex6/ex6.log
```

| Device | USB ID |
| --- | --- |
| LCD10-HD in Widgets | `1f3a:6504` |
| LCD10-HD in Third monitor | `33c3:0e05` |
| NexLinq Hub V3 | `0416:737f` |

Preferences live in `~/.config/phanteks-ex6/ex6-ui.conf`. When [reporting an issue](https://github.com/lethargicpillow/EX6-UHub/issues), include the kernel and app versions, selected mode and relevant log lines. Remove private paths and tokens first.
