#!/usr/bin/env bash
set -eu
cd -- "$(dirname -- "$0")"
if [[ ${1:-} != --ui ]];then
    cargo test --locked --offline
    cargo build --locked --offline --release
    cp target/release/{ex6,ex6-monitor} .
fi
qt=${QT_ROOT:-/usr}
inc=$qt/include/x86_64-linux-gnu/qt6
"$qt/lib/qt6/libexec/moc" ui/main.cpp -o ui/main.moc
g++ -std=c++17 -O2 -Wall -fPIC -I"$inc" -I"$inc/QtWidgets" -I"$inc/QtCore" -I"$inc/QtGui" -I"$inc/QtQml" -I"$inc/QtQuick" -I"$inc/QtNetwork" ui/main.cpp -o ex6-ui -l:libQt6Widgets.so.6 -l:libQt6Network.so.6 -l:libQt6Quick.so.6 -l:libQt6Qml.so.6 -l:libQt6Gui.so.6 -l:libQt6Core.so.6
rm ui/main.moc
