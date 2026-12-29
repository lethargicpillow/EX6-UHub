#!/usr/bin/env bash
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
cd -- "$(dirname -- "$0")"
(( EUID != 0 )) || { echo 'Запусти установку без sudo.' >&2;exit 1; }
case "${1:-}" in
  ""|--user-only) ;;
  *) echo 'install.sh [--user-only]' >&2;exit 2;;
esac
sha256sum --check --quiet SHA256SUMS
if [[ -n ${EX6_APPIMAGE:-} ]]; then
    missing=$(LD_LIBRARY_PATH="$PWD/lib" ldd ./ex6-ui plugins/platforms/libqwayland-generic.so | awk '/not found/{print $1}' | sort -u)
    if [[ -n $missing ]]; then
        echo "Не хватает системных библиотек · $missing" >&2
        echo "Для libproxy.so.1 установи libproxy1v5 и повтори установку." >&2
        exit 1
    fi
fi
app=$HOME/.local/lib/phanteks-ex6
data=${XDG_DATA_HOME:-$HOME/.local/share}
apps=$data/applications
kernel=$(uname -r)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
if pgrep -u "$UID" -x ex6-ui >/dev/null || pgrep -x aic-render >/dev/null;then
    echo 'Заверши EX6 через трей и останови ex6-native клавишей Enter перед установкой.' >&2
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
"$app/get-render" || echo 'Виджеты и подсветка доступны. Для монитора повтори установку с доступом к Gitee.'
if [[ ${1:-} != --user-only ]];then
    echo 'Установка доступа к HID для активного сеанса KDE'
    cp packaging/70-phanteks-ex6.rules "$tmp/"
    sudo install -m644 "$tmp/70-phanteks-ex6.rules" /etc/udev/rules.d/
    sudo udevadm control --reload-rules
    for node in /sys/class/hidraw/hidraw*;do
        [[ -r "$node/device/uevent" ]] || continue
        if grep -Eiq '^HID_ID=0003:(00001F3A:00006504|00000416:0000737F|000033C3:00000E05)$' "$node/device/uevent";then
            sudo udevadm trigger --settle --action=add "$node" || echo 'Для применения правила перезагрузи ПК.'
        fi
    done
    port=$(./ex6-monitor port) || { echo 'Подключи LCD10-HD и повтори установку для DRM.' >&2;exit 1; }
    [[ $port =~ ^[0-9]{1,3}-[0-9]{1,3}(\.[0-9]{1,3})*$ ]] || exit 1
    ko=modules/$kernel/aic_drm_ud.ko
    if [[ ! -e $ko ]];then
        [[ -d /lib/modules/$kernel/build && -x /usr/bin/make ]] || {
            echo "Нужны заголовки ядра. Выполни sudo apt install build-essential linux-headers-$kernel и повтори установку." >&2;exit 1;
        }
        cp -r driver/. "$tmp/"
        make -C "/lib/modules/$kernel/build" M="$tmp" -j4 modules
    else
        cp "$ko" "$tmp/"
    fi
    ko=$tmp/aic_drm_ud.ko
    [[ $(modinfo -F vermagic "$ko" | cut -d' ' -f1) == "$kernel" ]] || { echo 'vermagic не совпадает.' >&2;exit 1; }
    if [[ -z $(modinfo -F signer "$ko") ]];then
        if grep -Eq '\[(integrity|confidentiality)\]' /sys/kernel/security/lockdown 2>/dev/null || { command -v mokutil >/dev/null && LC_ALL=C mokutil --sb-state 2>/dev/null | grep -q '^SecureBoot enabled'; };then
            echo 'Нужна доверенная подпись модуля для Secure Boot. Настройки загрузки не менялись.' >&2;exit 1
        fi
    fi
    sed "s/@PORT@/$port/" packaging/phanteks-ex6-drm.service > "$tmp/phanteks-ex6-drm.service"
    sudo install -Dm644 "$ko" "/usr/local/lib/phanteks-ex6/$kernel/aic_drm_ud.ko"
    sudo install -m644 "$tmp/phanteks-ex6-drm.service" /etc/systemd/system/
    sudo systemctl daemon-reload
    sudo systemctl enable phanteks-ex6-drm.service
    if [[ ! -d /sys/module/aic_drm_ud ]];then sudo systemctl restart phanteks-ex6-drm.service;fi
    if [[ ! -r /sys/module/aic_drm_ud/parameters/ex6_port || $(cat /sys/module/aic_drm_ud/parameters/ex6_port) != "$port" ]];then
        echo 'Не подтверждён порт модуля. Перезагрузи ПК и проверь systemctl status phanteks-ex6-drm.' >&2;exit 1
    fi
    echo "DRM · $kernel · USB $port · готов"
fi
echo "Готово. Запуск из меню KDE — Phanteks EX6 Max или $app/start"
