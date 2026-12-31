[EX6-UHub](../README.md) / Downloads

# EX6-UHub 0.7.2

**Linux x86_64 · KDE Plasma Wayland** · [Release notes](0.7.2/RELEASE.md) · [Install or upgrade](../docs/installation.md)

| Download | Size | Choose this for |
| --- | ---: | --- |
| [**AppImage**](https://github.com/lethargicpillow/EX6-UHub/releases/download/v0.7.2/EX6-0.7.2-x86_64.AppImage) | 34.5 MiB | Most installations. Includes Qt, QML, the installer and display modules. |
| [Linux archive](https://github.com/lethargicpillow/EX6-UHub/releases/download/v0.7.2/ex6-0.7.2-linux-x86_64.tar.gz) | 822 KiB | System Qt 6.8+. Includes source and prebuilt programs. |
| [SHA256SUMS](https://github.com/lethargicpillow/EX6-UHub/releases/download/v0.7.2/SHA256SUMS) | | Verify the package before installation. |

**Reboot after a full upgrade.** Older versions can crash the kernel in monitor mode. See the [version history](../CHANGELOG.md) for affected builds.

<details>
<summary>Already have a Git checkout?</summary>

Run these commands from the repository root to assemble the same AppImage locally and check both packages.

```bash
./dist/0.7.2/assemble.sh
(cd dist/0.7.2 && sha256sum --check SHA256SUMS)
cp dist/0.7.2/EX6-0.7.2-x86_64.AppImage ~/Downloads/
```

The files in `parts/` are chunks of the AppImage. Only the assembled file is executable.

</details>
