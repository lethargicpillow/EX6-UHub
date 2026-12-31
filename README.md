<div align="center">
  <img src="ui/ex6.png" width="72" alt="">
  <h1>EX6-UHub</h1>
  <p>Use the Phanteks EX6 Max LCD as a sensor dashboard or a third monitor on Linux.</p>
  <p><strong>Kubuntu x86_64 · KDE Plasma Wayland · LCD10-HD · NexLinq Hub V3</strong></p>
  <p><a href="https://github.com/lethargicpillow/EX6-UHub/releases/download/v0.7.2/EX6-0.7.2-x86_64.AppImage"><strong>Download AppImage 0.7.2</strong></a> &nbsp;·&nbsp; <a href="https://github.com/lethargicpillow/EX6-UHub/releases/tag/v0.7.2">Release notes</a> &nbsp;·&nbsp; <a href="dist/0.7.2/SHA256SUMS">SHA-256</a> &nbsp;·&nbsp; <a href="docs/installation.md">Installation guide</a></p>
</div>

> [!WARNING]
> **Upgrading from 0.6.0–0.7.1?** Run the full installer and reboot before using **Third monitor**. Older drivers can crash the kernel. Versions 0.6.0 and 0.7.0 can also leave fans at low speed when the hub is open, even for lighting.

## Quick start

Connect the LCD and quit EX6 from the tray. Run the downloaded AppImage as your desktop user. The installer asks for `sudo` to configure USB access, the driver and shutdown service.

```bash
cd ~/Downloads
chmod +x EX6-0.7.2-x86_64.AppImage
./EX6-0.7.2-x86_64.AppImage --appimage-extract-and-run --install
```

**Reboot**, then open **Phanteks EX6 Max** from the KDE application menu. If CoolerControl manages your fans, leave **Fan control** off. You can use the LCD independently.

[Check the driver](docs/installation.md#after-reboot) · [Other downloads](dist/README.md) · [Troubleshooting](docs/troubleshooting.md)

## Inside the app

<p align="center">
  <a href="docs/images/widgets.png"><img src="docs/images/widgets.png" width="49%" alt="Display settings with a three-widget temperature and load preview"></a>
  <a href="docs/images/lighting.png"><img src="docs/images/lighting.png" width="49%" alt="Four lighting zones with palettes, brightness, speed and direction"></a>
  <br><sub>EX6-UHub 0.7.2 with simulated sensor readings. Select a screenshot to enlarge it.</sub>
</p>

| Control | What you can do |
| --- | --- |
| [Display](docs/controls.md#display) | Choose from ten widget layouts or add a 1600 × 720 desktop to Plasma. |
| [Lighting](docs/controls.md#lighting) | Sync four zones, edit each one separately or hand the hub to OpenRGB. |
| [Fans](docs/cooling.md) | Monitor RPM, assign CoolerControl profiles or opt into experimental hub control. |
| [Settings](docs/controls.md#profiles-and-startup) | Save profiles, set a login delay and choose how the tray and window behave. |

[Version history](CHANGELOG.md) · [Build and test](docs/build.md) · [Third-party software](docs/build.md#credits-and-licenses) · [Report an issue](https://github.com/lethargicpillow/EX6-UHub/issues)

Independent community project. Unaffiliated with Phanteks.
