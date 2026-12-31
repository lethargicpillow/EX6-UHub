#!/usr/bin/env bash
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
cd -- "$(dirname -- "$0")"
(( EUID != 0 )) || { echo 'Run the installer without sudo.' >&2;exit 1; }
case "${1:-}" in
  ""|--user-only) ;;
  *) echo 'install.sh [--user-only]' >&2;exit 2;;
esac
sha256sum --check --quiet SHA256SUMS
if [[ -n ${EX6_APPIMAGE:-} ]]; then
    missing=$(LD_LIBRARY_PATH="$PWD/lib" ldd ./ex6-ui plugins/platforms/libqwayland-generic.so | awk '/not found/{print $1}' | sort -u)
    if [[ -n $missing ]]; then
        echo "Missing system libraries · $missing" >&2
        echo "For libproxy.so.1 install libproxy1v5 and retry." >&2
        exit 1
    fi
fi
app=$HOME/.local/lib/phanteks-ex6
data=${XDG_DATA_HOME:-$HOME/.local/share}
apps=$data/applications
kernel=$(uname -r)
tmp=$(mktemp -d /tmp/phanteks-ex6.XXXXXXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
if pgrep -u "$UID" -x ex6-ui >/dev/null || pgrep -x aic-render >/dev/null;then
    echo 'Quit EX6 from the tray and stop ex6-native with Enter before installing.' >&2
    exit 1
fi
install -d "$app" "$apps" "$app/ui"
if [[ -n ${EX6_APPIMAGE:-} ]];then
    if [[ ! $EX6_APPIMAGE -ef $app/EX6.AppImage ]];then
        install -m755 "$EX6_APPIMAGE" "$app/EX6.AppImage.new"
        mv -f "$app/EX6.AppImage.new" "$app/EX6.AppImage"
    fi
    install -m755 packaging/start "$app/start"
else
    install -m755 ex6 ex6-ui ex6-monitor "$app/"
    install -m644 ui/{Main.qml,ex6.png} "$app/ui"
    # shellcheck disable=SC2016
    printf '%s\n' '#!/bin/sh' 'cd -- "$(dirname -- "$0")" || exit 1' 'export EX6_LAUNCHER="$PWD/start"' 'exec ./ex6-ui "$@"' > "$app/start"
    chmod 755 "$app/start"
fi
rm -f -- "$app/ex6-cast"
install -m755 get-render "$app/"
install -m644 README.md "$app/"
install -Dm644 ui/ex6.png "$data/icons/hicolor/128x128/apps/phanteks-ex6.png"
sed "s|^Exec=.*|Exec=\"$app/start\"|" packaging/phanteks-ex6.desktop >"$apps/phanteks-ex6.desktop"
autofile=${XDG_CONFIG_HOME:-$HOME/.config}/autostart/phanteks-ex6.desktop
if [[ -f $autofile ]] && grep -q '^Name=EX6 Max$' "$autofile";then
    sed -i "s|^Exec=.*|Exec=\"$app/start\" --autostart|" "$autofile"
fi
render_sum=9b03bd02680bd5d11eef5b4c2f97291dcf3e12c855d5c4d801fd9b008b616357
for r in "$app/aic-render" "$HOME/Downloads/ex6-native-0.1.0/aic-render" "$PWD/aic-render" "$PWD/../ex6-native-0.1.0/aic-render"; do
    if [[ -f $r && ! -L $r && $(sha256sum "$r" | cut -d' ' -f1) == "$render_sum" ]];then
        if [[ ! $r -ef $app/aic-render ]];then install -m700 "$r" "$app/aic-render";fi
        break
    fi
done
"$app/get-render" || echo 'Widgets and lighting are available. Retry with Gitee access for monitor mode.'
if [[ ${1:-} != --user-only ]];then
    # FUSE may deny even root access to the user's mounted AppImage.
    # Run sudo outside the mount and give it only staged, absolute paths.
    admin() (cd / && sudo "$@")
    echo 'Installing HID access for the active KDE session'
    cp packaging/70-phanteks-ex6.rules "$tmp/"
    admin install -m644 "$tmp/70-phanteks-ex6.rules" /etc/udev/rules.d/
    admin udevadm control --reload-rules
    for node in /sys/class/hidraw/hidraw*;do
        [[ -r "$node/device/uevent" ]] || continue
        if grep -Eiq '^HID_ID=0003:(00001F3A:00006504|00000416:0000737F|000033C3:00000E05)$' "$node/device/uevent";then
            admin udevadm trigger --settle --action=add "$node" || echo 'Reboot to apply the rule.'
        fi
    done
    port=$(./ex6-monitor port) || { echo 'Connect LCD10-HD and retry the DRM installation.' >&2;exit 1; }
    [[ $port =~ ^[0-9]{1,3}-[0-9]{1,3}(\.[0-9]{1,3})*$ ]] || exit 1
    ko=modules/$kernel/aic_drm_ud.ko
    if [[ ! -e $ko ]];then
        [[ -d /lib/modules/$kernel/build && -x /usr/bin/make ]] || {
            echo "Missing headers. Run sudo apt install build-essential linux-headers-$kernel and retry." >&2;exit 1;
        }
        cp -r driver/. "$tmp/"
        make -C "/lib/modules/$kernel/build" M="$tmp" -j4 modules
    else
        cp "$ko" "$tmp/"
    fi
    ko=$tmp/aic_drm_ud.ko
    [[ $(modinfo -F vermagic "$ko" | cut -d' ' -f1) == "$kernel" ]] || { echo 'Kernel version mismatch.' >&2;exit 1; }
    if [[ -z $(modinfo -F signer "$ko") ]];then
        if grep -Eq '\[(integrity|confidentiality)\]' /sys/kernel/security/lockdown 2>/dev/null || { command -v mokutil >/dev/null && LC_ALL=C mokutil --sb-state 2>/dev/null | grep -q '^SecureBoot enabled'; };then
            echo 'Secure Boot requires a trusted module signature. Boot settings were not changed.' >&2;exit 1
        fi
    fi
    sysdir=/usr/local/lib/phanteks-ex6/0.7.2
    [[ $(modinfo -F version "$ko") == 0.7.2 ]] || { echo 'Unpatched DRM module rejected.' >&2;exit 1; }
    for unit in phanteks-ex6-drm.service phanteks-ex6-panel.service;do
        sed -e "s/@PORT@/$port/g" -e "s/@UID@/$UID/g" "packaging/$unit" > "$tmp/$unit"
    done
    cp -- ex6-monitor "$tmp/ex6-monitor"
    # A fallback boot must not load a copy installed by an older release.
    fallback=()
    for mod in modules/*/aic_drm_ud.ko;do
        ver=${mod%/*}
        ver=${ver##*/}
        [[ $ver == "$kernel" || ! -d /lib/modules/$ver ]] && continue
        install -Dm644 "$mod" "$tmp/modules/$ver/aic_drm_ud.ko"
        mod=$tmp/modules/$ver/aic_drm_ud.ko
        [[ $(modinfo -F version "$mod") == 0.7.2 && $(modinfo -F vermagic "$mod" | cut -d' ' -f1) == "$ver" ]] || exit 1
        fallback+=("$ver")
    done
    # Finish staging and validating all fallback modules before installing any.
    for ver in "${fallback[@]}"; do
        admin install -Dm644 "$tmp/modules/$ver/aic_drm_ud.ko" "$sysdir/$ver/aic_drm_ud.ko"
    done
    admin install -Dm644 "$ko" "$sysdir/$kernel/aic_drm_ud.ko"
    admin install -Dm755 "$tmp/ex6-monitor" "$sysdir/ex6-monitor"
    admin install -m644 "$tmp/phanteks-ex6-drm.service" "$tmp/phanteks-ex6-panel.service" /etc/systemd/system/
    admin systemctl daemon-reload
    admin systemctl enable phanteks-ex6-drm.service
    admin systemctl enable --now phanteks-ex6-panel.service
    if [[ ! -d /sys/module/aic_drm_ud ]];then admin systemctl restart phanteks-ex6-drm.service;fi
    if [[ $(cat /sys/module/aic_drm_ud/version 2>/dev/null || true) != 0.7.2 ||
          $(cat /sys/module/aic_drm_ud/parameters/ex6_port 2>/dev/null || true) != "$port" ]];then
        echo 'Installed. Reboot before using Third monitor. The old module was not unloaded.'
        exit 0
    fi
    echo "DRM 0.7.2 · $kernel · USB $port · ready"
else
    echo 'User-only update. To replace the kernel driver and install shutdown blanking, run the full installer.'
fi
echo "Installed. Open Phanteks EX6 Max from KDE or run $app/start"
