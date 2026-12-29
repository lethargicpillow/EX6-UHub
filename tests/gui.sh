#!/bin/bash
set -eu
d=$(mktemp -d)
export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software HOME=$d XDG_RUNTIME_DIR=$d XDG_DATA_HOME=$d/data XDG_STATE_HOME=$d/state XDG_CONFIG_HOME=$d/config XDG_CACHE_HOME=$d/cache
cp -r ui ex6-ui "$d/"
cd "$d"
trap 'rm -rf -- "$d"' EXIT
cat >ex6 <<'MOCK'
#!/bin/bash
echo "$*" >>"$HOME/calls"
case "$1" in
watch) echo 'STAT 38 47 27 9 23.7 64 0 965 0 0 2880 - - 1 1'; exec sleep 15;;
control) echo 'HUB 1140 33 0';while read -r line;do echo "hub $line">>"$HOME/calls";[[ $line == quit ]] && exit 0;done;;
dashboard) echo 'Layout sent, brightness 70%';exec sleep 20;;
esac
MOCK
cat >ex6-monitor <<'MOCK'
#!/bin/bash
echo "mon $*" >>"$HOME/calls"
echo 'CARD /dev/dri/card3'
echo 'RATE 45.9 5.2 0 100'
read -r line
echo "mon $line" >>"$HOME/calls"
echo RESTORED
MOCK
chmod +x ex6 ex6-monitor
sed -i '$d' ui/Main.qml
cat >>ui/Main.qml <<'QML'
Timer{
  interval:450;repeat:true;running:true;property int step:0
  onTriggered:{
    console.log("STEP",step,win.status,phase,rate,readings,win.visible)
    switch(step++){
     case 0:option("auto",true);option("delay",0);option("display",2);option("hub",2);save();light();dashboard();break
     case 1:startMonitor();break
     case 2:monitor.stop();break
     case 3:tab=1;break
     case 4:tab=2;confirm.open();break
     case 5:confirm.reject();endSession();break
    }
  }
}
}
QML
timeout -k 2 7 ./ex6-ui
cat config/autostart/* calls
grep -q 'mon quit' calls
test "$(grep -c ^dashboard calls)" = 2
! grep -q '^hub fan ' calls
sed -i '/^Timer{$/,$d' ui/Main.qml
echo '}' >>ui/Main.qml
./ex6-ui --autostart &
pid=$!
sleep 2
./ex6-ui
kill -TERM "$pid"
wait "$pid"
cat calls
test "$(grep -c '^mon quit' calls)" = 2
test "$(grep -c '^hub sync' calls)" = 2
echo 'GUI TEST OK'
