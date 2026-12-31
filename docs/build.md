[EX6-UHub](../README.md) / Development

# Build and test

Rust handles USB and monitoring. The desktop client uses Qt Quick and C++17. The optional USB display driver builds against the running kernel.

## Dependencies

| Component | Requirements |
| --- | --- |
| Programs | Rust 1.85+, Cargo, g++, qt6-base-dev, qt6-base-dev-tools and qt6-declarative-dev |
| Desktop | Qt 6.8+ with QtQuick, Controls, Dialogs, Layouts, Templates, Window, QtQml WorkerScript and Qt.labs.folderlistmodel |
| Driver regression test | GCC, binutils, AddressSanitizer and UBSan |
| AppImage | Debian 13 amd64, Qt 6.8.2, qt6-wayland, qt6-image-formats-plugins, squashfs-tools and a type 2 runtime |

## Local checks

Run these commands from a clean checkout. The installer checks the packaged files against `SHA256SUMS`. Building locally replaces the checked-in programs, so use a separate checkout for installation.

```bash
sha256sum --quiet --check SHA256SUMS
./build.sh
bash tests/gui.sh
bash tests/installer.sh
bash tests/framebuffer.sh
```

The build runs the Rust tests before compiling. To run just those tests, use `cargo test --locked`. The GUI tests use a temporary home and simulated hardware.

The framebuffer test compiles the production cache functions with a userspace DRM test double and checks the bundled module symbols. Hardware validation still requires KWin and an LCD on the target kernel.

## Display driver

On Ubuntu 7.3.0-23-generic the old module's `aic_ud_record_cur_fb.isra.0.cold+0x157` maps to the return address of `drm_gem_free_mmap_offset`. The two framebuffer slots retained borrowed pointers.

Version 0.7.2 holds GEM references under a mutex and keeps renderer handles per open file. DRM owns mmap offset destruction. The driver drains USB submissions before teardown. See the [driver source](../driver/) and [patch against UsbDisplay 1.5.2](../ex6.patch).

## Package an AppImage

```bash
./packaging/appimage.sh /path/to/runtime-x86_64
./EX6-0.7.3-x86_64.AppImage --appimage-extract
```

Inspect the extracted tree to review or replace shared libraries. For the existing prebuilt image, use the [download instructions](../dist/README.md).

## Credits and licenses

- The supplied NexLinq examples informed the device behavior and layouts. The package includes no Windows application code or DLLs.
- [ArtInChip UsbDisplay 1.5.2](https://gitee.com/artinchip/d215/tree/master/release_package/20251217/Linux) provides the original driver and renderer. The patched module uses [GPL-2.0](../driver/COPYING). The installer fetches the renderer separately.
- The AppImage includes library notices in `licenses/`. [Debian Sources](https://sources.debian.org/) provides sources for Qt 6.8.2 components qt6-base, qt6-declarative, qt6-wayland, qt6-imageformats, qt6-svg and their dependencies.
- [AppImage runtime](https://github.com/AppImage/type2-runtime/commit/fedfad5) · [Runtime license](../packaging/runtime-COPYING)

## Publish a version

1. Set the version in `Cargo.toml` and prepare `dist/<version>/` on `main`. Include `RELEASE.md`, the Linux archive, the image parts and an executable `assemble.sh`.
2. Run the assembler. Generate `SHA256SUMS` from the AppImage followed by the Linux archive in that order. Check that the installer and system services reference the bundled driver version.
3. Review the release notes and download links. Run **Actions → Publish EX6 → Run workflow** on `main` when ready to publish.

The workflow checks both SHA-256 values before creating the release and its tag at the selected commit. It marks the release as latest and refuses to replace an existing release.
