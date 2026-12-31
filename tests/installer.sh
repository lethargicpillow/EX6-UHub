#!/usr/bin/env bash
# Simulate a user-only AppImage mount. No sudo, hardware or network required.
set -euo pipefail
cd "$(dirname "$0")/.."
(( EUID != 0 )) || { echo "Run the installer test as a normal user." >&2; exit 1; }
sandbox=$(mktemp -d)
trap 'rm -rf -- "$sandbox"' EXIT
mount=$sandbox/.mount_EX6
mkdir "$mount"
cp -r modules ui packaging ex6-monitor README.md "$mount/"
cd "$mount"
# Keep the real module files. Replace only system discovery and the renderer download.
printf '#!/bin/sh\nexit 0\n' >get-render
chmod +x get-render
touch sample.AppImage
export EX6_APPIMAGE="$mount/sample.AppImage" HOME="$sandbox/home" TMPDIR=/tmp
unset XDG_DATA_HOME XDG_CONFIG_HOME
mkdir -p "$HOME" "$sandbox/kernel" "$sandbox/root/etc/"{udev/rules.d,systemd/system}
sed -e 's@/lib/modules/@$sandbox/kernel/@g' \
    -e 's@port=$(./ex6-monitor port)@port=1-13.2.2@' \
    -e 's@/sys/module/aic_drm_ud@$sandbox/unloaded@g' \
    -e 's@/sys/class/hidraw@$sandbox/no-usb@g' \
    "$OLDPWD/install.sh" > install.sh
sha256sum install.sh ex6-monitor modules/*/*.ko >SHA256SUMS
uname() { echo 7.3.0-23-generic; }
pgrep() { return 1; }
ldd() { return 0; }
modinfo() {
    if [[ $2 == signer ]]; then echo test; return; fi
    strings "$3" | sed -n "s/^$2=//p"
}
sudo() {
    echo "$*" >>"$sandbox/admin.log"
    case $1 in
        install)
            shift
            local mode=$1 dst=${!#} src
            shift
            for src in "${@:1:$#-1}"; do
                if [[ $src != /tmp/* || $src == "$mount/"* || ! -f $src ]]; then
                    echo "install: cannot stat '$src': Permission denied" >&2
                    return 1
                fi
                command install "$mode" "$src" "$sandbox/root$dst"
                echo "$src" >>"$sandbox/staged"
            done ;;
        systemctl|udevadm) ;;
        *) echo "Unexpected admin action" >&2; return 1 ;;
    esac
    if [[ $PWD == "$mount"* ]]; then echo "cwd in mount" >>"$sandbox/cwd"; fi
}
export sandbox mount
export -f uname pgrep ldd modinfo sudo
run_install() { bash ./install.sh "$@"; }
run_install --user-only
test ! -f "$sandbox/admin.log"
sys=$sandbox/root/usr/local/lib/phanteks-ex6/0.7.2
for extra in 7.3.0-10-generic none all; do
    case $extra in
        none) rmdir "$sandbox/kernel/7.3.0-10-generic" ;;
        all) export TMPDIR="$mount"; for mod in modules/*; do mkdir -p "$sandbox/kernel/${mod##*/}"; done ;;
        *) mkdir "$sandbox/kernel/$extra" ;;
    esac
    rm -rf "$sys"
    run_install
    cmp ex6-monitor "$sys/ex6-monitor"
    test -x "$sys/ex6-monitor"
    for mod in modules/*; do
        ver=${mod##*/}
        if [[ $ver == "$(uname -r)" || -d "$sandbox/kernel/$ver" ]]; then
            cmp "$mod/aic_drm_ud.ko" "$sys/$ver/aic_drm_ud.ko"
        else
            test ! -f "$sys/$ver/aic_drm_ud.ko"
        fi
    done
    grep -q 'shutdown-lcd 1-13.2.2' "$sandbox/root/etc/systemd/system/phanteks-ex6-panel.service"
    grep -q 'ex6_port=1-13.2.2' "$sandbox/root/etc/systemd/system/phanteks-ex6-drm.service"
    while read -r src; do test ! -e "$src"; done <"$sandbox/staged"
    test ! -e "$sandbox/cwd"
    echo "Installer PASS · fallback kernels $extra"
done
