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
control-fans)
 echo 'GUARD Spinup 41 35'
 echo 'HUB 2100 100 0 100 41'
 echo 'GUARD Tracking 41 35'
 while read -r line;do
   echo "hub $line">>"$HOME/calls"
   if [[ $line == simulate ]];then
       echo 'GUARD Hot 100 35'
       echo 'HUB 200 10 0 100 100'
   elif [[ $line == fail ]];then
       echo 'ex6: Full speed not confirmed. Check fan RPM and motherboard control immediately.'
       exit 1
   elif [[ $line == quit ]];then exit 0;fi
 done;;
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
       if(!controlReady)Qt.exit(15)
       light();hub.send("simulate");break
     case 8:
       if(controlReady||guardState!=="Hot"||pwm!=="10"||targetDuty!=="100"||protection==="")Qt.exit(16)
       desktop.action("lighting");light();hub.send("fail");break
     case 9:
       if(guardError===""||hub.running)Qt.exit(17)
       openFan();break
     case 10:
       if(!controlReady)Qt.exit(18)
       setFans(false);break
     case 11:
       if(hub.running||opts.fans)Qt.exit(19)
       setFans(true);openFan();break
     case 12:setExternal(true);break
     case 13:
       if(hub.running||!opts.external)Qt.exit(20)
       setExternal(false);option("hub",2);endSession();break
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
test "$(grep -c '^control-fans 2 1 0 45 45 55 65 80 80 100 100 100$' calls)" = 3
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
test "$(grep -c '^control' calls)" = 3
grep -q Radiator config/phanteks-ex6/ex6-ui.conf
grep -q 'ALERT · High temperature' state/phanteks-ex6/ex6.log
grep -q 'ALERT · ex6: Full speed not confirmed' state/phanteks-ex6/ex6.log
echo 'GUI TEST OK'
