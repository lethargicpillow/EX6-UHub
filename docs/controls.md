[EX6-UHub](../README.md) / Controls

# Using EX6-UHub

## Display

**Widgets** — Pick a layout from the ten previews. Set a sensor and color for each slot, adjust the background and brightness, then choose **Apply**. Use **Stop** to end updates. Image backgrounds require FFmpeg.

![Widgets with simulated sensor readings](images/widgets.png)

**Third monitor** — [Verify the driver](installation.md#after-reboot) first. Switch modes, then arrange the independent 1600 × 720 output in KDE Display Configuration. Choose its wallpaper in Plasma. The 60 Hz display mode describes the refresh rate. Actual frame delivery depends on the renderer and USB transfer.

**Shutdown** — At shutdown or reboot, the panel service returns the LCD to widget mode, sends a black layout and requests power off. Applying widgets or starting monitor mode wakes the panel. [Test shutdown blanking](troubleshooting.md#test-shutdown-blanking).

## Lighting

The fan lights and top, middle and bottom strips can use **Sync all** or **By zone**. Select an effect, palette or custom colors. Direction and speed depend on the effect.

![Lighting editor with simulated sensor readings](images/lighting.png)

| Who controls the hub? | What to select |
| --- | --- |
| EX6 | Start a [supervised hub session](cooling.md#first-connection) before choosing **Apply**. Lighting and cooling share one USB interface. |
| OpenRGB | Enable **OpenRGB integration**. EX6 releases the entire hub and hides its editor. Select the physical hub in OpenRGB and rescan if needed. |
| External fan controller | Leave **Fan control** off. EX6 keeps the hub closed, including for lighting. |

OpenRGB must support the hub directly. EX6 runs no SDK server. Stop external hub access before switching back. Standalone lighting commands are disabled because opening the hub can take over cooling.

## Profiles and startup

Choose a profile in the bottom bar and use **Save profile**. In **Settings**, choose login startup, startup delay, tray visibility, close behavior and display mode. Launching EX6 again brings the existing window forward.

EX6 starts with hub control off, even with a saved lighting profile. The thermal override applies only while EX6 controls the hub.
