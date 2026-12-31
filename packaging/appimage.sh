#!/usr/bin/env bash
# Build on Debian 13 amd64 with Qt 6.8.2, squashfs-tools, AppImage type2-runtime.
set -euo pipefail
cd "$(dirname "$0")/.."
runtime=$(realpath "${1:?type2 runtime-x86_64}")
out=$(realpath -m "${2:-EX6-0.7.3-x86_64.AppImage}")
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
p=$tmp/AppDir
mkdir -p "$p"/{lib,plugins/{platforms,imageformats},licenses}
cp -r Cargo.* src tests ex6 ex6-ui ex6-monitor ui packaging install.sh build.sh driver modules ex6.patch README.md get-render "$p/"
cp packaging/AppRun packaging/phanteks-ex6.desktop "$p/"
cp ui/ex6.png "$p/phanteks-ex6.png"
ln -s phanteks-ex6.png "$p/.DirIcon"
cat > "$p/qt.conf" <<'QT'
[Paths]
Prefix=.
Plugins=plugins
QmlImports=qml
Libraries=lib
QT
qt=/usr/lib/x86_64-linux-gnu/qt6
addon=${ADDON:-}/usr/lib/x86_64-linux-gnu
cp -r "$qt/qml" "$p/"
rm -rf "$p/qml"/{org,SSO,QtMultimedia} "$p/qml/QtQuick/Controls"/{designer,Universal,Material,Imagine,Fusion}
cp "$qt/plugins/platforms"/{libqoffscreen,libqxcb}.so "$addon/qt6/plugins/platforms"/libqwayland*.so "$p/plugins/platforms/"
cp "$qt/plugins/imageformats"/libq*.so "$addon/qt6/plugins/imageformats/libqwebp.so" "$p/plugins/imageformats/"
cp -r "$qt/plugins/xcbglintegrations" "$addon"/qt6/plugins/wayland-*client "$addon"/qt6/plugins/wayland-shell-integration "$p/plugins/"
export LD_LIBRARY_PATH="$addon:${LD_LIBRARY_PATH:-}"
find "$p/plugins" "$p/qml" -type f -name '*.so' -print0 | xargs -0 ldd ./ex6-ui > "$tmp/deps"
if grep 'not found' "$tmp/deps";then exit 2;fi
awk '$1 ~ /^lib(Qt6|icu|double-conversion|b2\.|md4c|pcre2-16|webp|sharpyuv|jpeg\.)/ && $2=="=>" {print $1,$3}' "$tmp/deps" |sort -u |while read -r name path;do cp -L "$path" "$p/lib/$name";done
for f in /usr/share/doc/{libqt6core6t64,libqt6quick6,libicu*,libdouble-conversion*,libb2-*,libmd4c*,libpcre2-16*,libwebp*,libsharpyuv*,libjpeg*}/copyright "${ADDON:-}"/usr/share/doc/{qt6-wayland,qt6-image-formats-plugins,libqt6svg6}/copyright;do
    [[ -e $f ]] || continue
    cp -L "$f" "$p/licenses/$(basename "$(dirname "$f")").copyright"
done
cp /usr/share/common-licenses/{GPL-2,GPL-3,LGPL-2.1,LGPL-3} "$p/licenses/"
(cd "$p";find . -type f ! -name SHA256SUMS -print0 |sort -z| xargs -0 sha256sum > "$tmp/manifest"); mv "$tmp/manifest" "$p/SHA256SUMS"
cp "$runtime" "$tmp/pkg"
mksquashfs "$p" "$tmp/pkg" -offset "$(stat -c%s "$runtime")" -noappend -all-root -processors 3 -comp zstd -Xcompression-level 13 -no-progress > "$tmp/log"
dd if="$runtime" of="$tmp/pkg" conv=notrunc status=none
chmod +x "$tmp/pkg"
mv "$tmp/pkg" "$out"
sha256sum "$out"
