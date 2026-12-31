[EX6-UHub](../README.md) / Cooling

# Fan control

> [!WARNING]
> Hub control is experimental. The 0.7.2 supervisor has been tested with simulated devices. Versions 0.6.0 and 0.7.0 could leave the hub at 10% PWM even at 100 °C. Quit those versions and verify that external cooling responds before starting workloads.

## Choose a controller

| Setup | Recommended action |
| --- | --- |
| CoolerControl or firmware already manages cooling | Leave **Fan control** off. EX6 can display RPM and save local channel names. It sends no hub commands, even during a thermal event. |
| Assign a CoolerControl profile from EX6 | Enable **Fan control** and choose **Connect** for CoolerControl. Keep the USB hub disconnected from EX6. |
| EX6 manages the NexLinq Hub V3 | Follow the first connection procedure below. The hub has one shared PWM port and one tachometer. |
| OpenRGB owns the hub | EX6 releases all hub controls. Check that external cooling resumes. |

### Motherboard channels

EX6 uses the [CoolerControl API](https://docs.coolercontrol.org/) at `127.0.0.1:11987`. Enter a session token if required. Choose a channel, its temperature source and a matching Graph profile, then confirm **Assign profile**. Create or edit curves and sensor inputs in CoolerControl.

CoolerControl continues to apply the profile after disconnect. EX6 never writes motherboard PWM directly. Board channels and the Hub V3 port are separate.

## First connection

1. Confirm that motherboard cooling works when EX6 is closed. Stop other programs accessing the hub. Keep the PC idle.
2. Select **Fans → Fan control → Connect hub → Start check**.
3. Watch the fans and RPM readout. **Release the hub immediately if speed fails to rise.** Verify that external control resumes. Never induce overheating to test the override.
4. Review the selected source and five-point curve. EX6 replaces older curves below its minimums in memory. All fans on the hub port share the same PWM signal.

## What EX6 checks

| State | Behavior while EX6 owns the hub |
| --- | --- |
| Connection | Check firmware V1.00.01 and CPU package data. Request full speed and verify source, PWM and RPM for at least 2.5 seconds and two samples. Require ≥98% PWM, ≥1000 RPM and ≥75% of the observed peak. |
| Normal | Apply a 40% floor and reach 100% by 80 °C on EX6 curves. Compare feedback with the expected response. For motherboard PWM, monitor a minimum. |
| Hot | At 80 °C on CPU or a valid GPU reading, request a flat 100% CPU curve regardless of source. Return to normal only after 10 continuous seconds at or below 70 °C with full-speed feedback. |
| Fault | Missing or stale CPU data, a missing required GPU reading or speed faults latch a full-speed request. Very low PWM or RPM triggers it immediately. Other shortfalls must persist. |
| Feedback lost | If EX6 cannot confirm full speed, it attempts full speed and releases the session, alerts you and stays disconnected. Check external cooling immediately. |

The worker samples CPU independently of NVIDIA and keeps monitoring while the window is hidden. You can request full speed for the rest of the session.

These are software safeguards. A single tachometer cannot confirm every fan or the pump. USB failure, forced termination, lost power or ignored firmware commands can prevent recovery.
