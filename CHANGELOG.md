[EX6-UHub](README.md) / Version history

# Version history

## 0.7.3 · 31 December 2026

**AppImage installation fix.** The installer now stages additional kernel modules and the shutdown helper outside the FUSE mount before calling sudo. The display driver remains at 0.7.2.

[Downloads](dist/README.md) · [Release notes](dist/0.7.3/RELEASE.md)

## 0.7.2 · 31 December 2026

**Critical driver update.** Install the full package and reboot before using Third monitor.

- Fixed a kernel crash during framebuffer replacement and blocked legacy display modules.
- Added a shutdown service that clears the LCD and requests power off in either display mode.
- Rebuilt the driver for seven Ubuntu generic kernel versions.

[Downloads](dist/README.md) · [Release notes](dist/0.7.2/RELEASE.md) · [Driver details](docs/build.md#display-driver)

## Earlier versions

> [!CAUTION]
> These builds are archived for reference. All three include the older display driver. Versions 0.6.0 and 0.7.0 also have a reported cooling failure when EX6 opens the hub.

| Version | Main changes |
| --- | --- |
| 0.7.1 · 29 Dec 2026 | Added fan supervision, a startup speed check and thermal overrides during EX6 hub sessions. |
| 0.7.0 · 29 Dec 2026 | Added the English interface, OpenRGB handoff, optional fan control and the display mode switch. |
| 0.6.0 · 29 Dec 2026 | Initial Linux controller with native LCD output, widgets and lighting. |
