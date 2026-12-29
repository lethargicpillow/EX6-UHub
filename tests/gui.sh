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
control|control-fans) echo 'HUB 1140 33 0';while read -r line;do echo "hub $line">>"$HOME/calls";[[ $line == quit ]] && exit 0;done;;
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
     case 0:
       if(opts.fans||opts.external)Qt.exit(11)
       change("grid",5);option("auto",true);option("delay",0);option("display",2);option("hub",2)
       saveName("fan1","Radiator");save();light();dashboard();break
     case 1:chooseMonitor();break
     case 2:chooseWidgets();break
     case 3:tab=1;setExternal(true);break
     case 4:
       if(hub.running||!opts.external)Qt.exit(12)
       light();desktop.action("lighting");openFan();break
     case 5:
       if(hub.running)Qt.exit(13)
       setExternal(false);tab=2;openFan();break
     case 6:
       if(hub.running)Qt.exit(14)
       setFans(true);openFan();break
     case 7:
       if(!fanSession||!hub.running)Qt.exit(15)
       setFans(false);break
     case 8:
       if(hub.running||opts.fans)Qt.exit(16)
       setExternal(true);endSession();break
    }
  }
}
}
QML
timeout -k 2 10 ./ex6-ui
cat config/autostart/* calls
grep -q 'mon quit' calls
test "$(grep -c ^dashboard calls)" = 2
if grep -q '^hub fan ' calls;then exit 1;fi
test "$(grep -c '^dashboard --layout 5 --widgets cpu,load,gpu,cpu-load ' calls)" = 2
test "$(grep -c '^control-fans$' calls)" = 1
test "$(grep -c '^hub quit' calls)" = 2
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
test "$(grep -c '^hub sync' calls)" = 1
test "$(grep -c '^control' calls)" = 2
grep -q Radiator config/phanteks-ex6/ex6-ui.conf
echo 'GUI TEST OK'
