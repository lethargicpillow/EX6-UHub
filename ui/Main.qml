import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import QtQuick.Dialogs

ApplicationWindow {
    id: win
    visible: shot
    width: Math.min(1190,Screen.desktopAvailableWidth-36)
    height: Math.min(830,Screen.desktopAvailableHeight-64)
    minimumWidth: 850
    minimumHeight: 540
    color: "#101519"
    title: "EX6 Max   •   NexLinq Hub V3"
    font.pixelSize: 14
    palette.window: "#191f25"
    palette.base: "#13181c"
    palette.text: "#edf5f7"
    palette.windowText: "#edf5f7"
    palette.buttonText: "#edf5f7"
    palette.button: "#303a42"
    palette.highlight: "#16d2be"
    palette.highlightedText: "#081d1c"
    palette.mid: "#49565d"
    readonly property color accent: "#24d6c1"
    readonly property color ink: "#eef4f7"
    readonly property color sub: "#a6b5c0"
    readonly property color edge: "#334049"
    property int tab: 0
    property string status: "Ready"
    property string phase: ""
    property string rate: ""
    property bool pending: false
    property bool stopping: false
    property bool closingApp: false
    property bool resumeWidgets: false
    property bool sending: false
    property bool reconnect: false
    property var readings: []
    property string rpm: "—"
    property string pwm: "—"
    property string upstream: "—"
    property int slot: 0
    property var bank: [null,null,null,null,null]
    readonly property var names: ["Default","Gaming","Night","Work","Custom"]
    readonly property var source: ["cpu","gpu","load","cpu-load","ram","fan1","fan2","fan3","fan4","fan5","fan6","fan7"]
    readonly property var labels:["CPU temperature","GPU temperature","GPU load","CPU load","Memory"].concat([1,2,3,4,5,6,7].map(n=>shortName("fan"+n,"Board FAN "+n)))
    readonly property var curves: [[0,40,45,45,65,70,80,100,100,100],[0,45,45,55,65,80,80,100,100,100],[0,60,45,70,65,90,80,100,100,100]]
    function migrate(x){
        if(!x.curve || x.curve.length!==10 || x.curve[1]<40 || x.curve[6]!==80 || x.curve[7]!==100){
            x.curve=curves[x.mode<3?x.mode:1].slice()
        }
        return x
    }
    readonly property var presetNames: ["Ocean","Lava","Aurora","Arctic","Sakura","Sunset","Forest","Synthwave"]
    readonly property var presets: ["041031,102986,0669F4,00DDF0,4AFFBF,00A7AF,1642AA,0A1945","34101C,780512,CE2406,FF5708,FFBA29,FFE2A0,FF8210,B32300","4505B5,D017D4,FF3270,FF9233,642CFF","E0F6FF,71BAFF,1755CC","FFE4EF,FF99AE,FC5698,B32D88","FF3520,FF7611,FECA45,F72F88,8715D5","063A30,118968,3AF79B,C9FF93","11004A,6501F2,ED00F1,00EFFF"]
    readonly property var zoneKeys: ["fans","top","middle","bottom"]
    readonly property var zoneNames: ["Fans","Top strip","Middle strip","Bottom strip"]
    readonly property var effects: ["Solid","Rainbow","Breathing","Wave","Two-tone","Fade","Meteor","Motherboard","Off"]
    readonly property var inputs: ["CPU","GPU","Higher of CPU and GPU","Motherboard PWM"]
    readonly property var fanModes: ["Quiet","Balanced","Performance","Custom"]
    function clone(o){return JSON.parse(JSON.stringify(o))}
    function fresh(){
        let z={mode:3,pal:0,a:"24D6C1",b:"8369FF",speed:2,dir:1,level:70}
        return {count:3,ids:[0,2,1,3,4,0,1,2],colors:["2DD9C5","7CA6FF","FFAB62","EB86BB","A995FF","FF7183","67E8F9","FCD34D"],bg:"09141C",img:"",light:70,zones:[clone(z),clone(z),clone(z),clone(z)],sync:true,src:2,mode:1,curve:curves[1].slice()}
    }
    property var cfg: fresh()
    property int zone: 0
    readonly property var selected: cfg.zones[cfg.sync?0:zone]
    readonly property int lcdType: Number(readings[14]||0)
    readonly property bool hubPresent: readings[13]==="1"
    readonly property bool busyMode: pending||monitor.running||stopping
    function change(k,v){let x=clone(cfg);x[k]=v;cfg=x}
    function changeZ(k,v){let a=clone(cfg.zones);a[cfg.sync?0:zone][k]=v;change("zones",a)}
    function swap(k,i,v){let a=cfg[k].slice();a[i]=v;change(k,a)}
    function val(i,suffix){let t=readings[i]; return t===undefined||t==="-"?"—":t+suffix}
    function stat(i){return val(i<5?i:i+1,i<2?"°":i<4?"%":i===4?" GiB":"")}
    function save(){
        let x=bank.slice(); x[slot]=clone(cfg)
        if(desktop.save(JSON.stringify({slot:slot,bank:x}))){bank=x;status="Profile “"+names[slot]+"” saved"}else status="Could not save profile"
    }
    function loadSlot(i){
        slot=i;cfg=bank[i]?migrate(clone(bank[i])):fresh()
        status=(bank[i]?"Profile loaded":"Empty slot · defaults loaded")+" · settings have not been applied"
    }
    function startMonitor(){
        modeKnown=true;displayMonitor=true;startLCD=false;resumeWidgets=lcd.running; status="Starting monitor…";sending=false;reconnect=false;phase="Preparing…";rate=""
        if(lcd.running){pending=true;lcd.stop()}else monitor.start(["session"])
    }
    function dashboard(){
        startLCD=false;let ids=cfg.ids.slice(0,cells.length)
        for(let i of ids)if(i>=5 && stat(i)==="—"){status=labels[i]+" · sensor unavailable";return}
        sending=true;status="Sending layout…"
        if(lcd.running){reconnect=true;lcd.stop();return}
        lcd.start(["dashboard","--layout",String(gridId),"--widgets",ids.map(i=>source[i]).join(","),"--colors",cfg.colors.slice(0,cells.length).join(","),"--brightness",String(cfg.light),cfg.img?"--image":"--background",cfg.img||cfg.bg])
    }
    // Firmware layout numbers 1 to 10, in 4 by 2 logical units.
    readonly property var grids:[
        [[0,0,4,2]],
        [[0,0,1,1],[1,0,1,1],[2,0,1,1],[3,0,1,1],[0,1,1,1],[1,1,1,1],[2,1,1,1],[3,1,1,1]],
        [[0,0,2,2],[2,0,1,1],[3,0,1,1],[2,1,1,1],[3,1,1,1]],
        [[0,0,2,1],[2,0,1,1],[3,0,1,1],[0,1,2,1],[2,1,1,1],[3,1,1,1]],
        [[0,0,2,2],[2,0,1,1],[3,0,1,1],[2,1,2,1]],
        [[0,0,2,1],[2,0,1,1],[3,0,1,1],[0,1,1,1],[1,1,1,1],[2,1,1,1],[3,1,1,1]],
        [[0,0,1,1],[1,0,1,1],[2,0,2,1],[0,1,2,1],[2,1,1,1],[3,1,1,1]],
        [[0,0,2,1],[0,1,2,1],[2,0,2,2]],
        [[0,0,1,1],[1,0,1,1],[2,0,1,1],[3,0,1,1],[0,1,2,1],[2,1,2,1]],
        [[0.5,0.5,1,1],[1.5,0.5,1,1],[2.5,0.5,1,1]]
    ]
    readonly property int gridId:cfg.grid>=1&&cfg.grid<=10?cfg.grid:(cfg.count===8?2:10)
    readonly property var cells:grids[gridId-1]
    property bool displayMonitor:false
    property bool modeKnown:false
    function chooseMonitor(){
        if(sending||busyMode||closingApp)return
        modeKnown=true;displayMonitor=true;startMonitor()
    }
    function chooseWidgets(){
        if(stopping||pending||sending||closingApp)return
        modeKnown=true;startLCD=false
        if(monitor.running){requestedWidgets=true;stopping=true;monitor.stop()}
        else if(lcdType===2){requestedWidgets=true;monitor.start(["restore"])}
        else {displayMonitor=false;dashboard()}
    }
    property bool fanSession:false
    property bool releasing:false
    property string guardState:""
    property string targetDuty:"—"
    property string guardError:""
    property bool controlReady:fanSession&&hub.running&&!releasing&&guardState==="Tracking"&&opts.fans&&!opts.external
    readonly property string protection:guardError || ({
        Spinup:"Checking full speed before applying the curve…",
        Hot:"High temperature · 100% requested. Waiting for 10 s at 70 °C or below.",
        Manual:"100% requested · release the hub to exit full speed.",
        Fault:"Cooling fault · 100% requested. Check RPM and cooling immediately."
    }[guardState]||"")
    function alarm(message){
        if(!closingApp){desktop.alert(message);reveal()}
    }


    property var aliases:({})
    property bool ccBusy:false
    property bool ccReady:false
    property var channels:[]
    property var graphs:[]
    property int ccIndex:-1
    property var choices:({})
    readonly property var currentCC:ccIndex<0?null:(channels[ccIndex]||null)
    readonly property var sensorsCC:{
        let list=[]
        for(let g of graphs)if(!list.some(t=>t.source===g.source))list.push(g)
        return list
    }
    readonly property var choice:currentCC?(choices[currentCC.key]||{}):({})
    readonly property var matching:graphs.filter(g=>g.source===choice.source)
    readonly property int graphIndex:graphs.findIndex(g=>g.uid===choice.uid&&g.source===choice.source)
    function chooseCC(g){
        if(!g||!currentCC)return
        let x=clone(choices);x[currentCC.key]={uid:g.uid,source:g.source};choices=x
    }
    function shortName(k,fallback){return aliases[k]||fallback}
    function labelKey(c){return c.board&&/^fan[1-7]$/.test(c.channel)?c.channel:c.key}
    function saveName(k,v){
        let x=clone(aliases)
        if(v.trim())x[k]=v.trim();else delete x[k]
        aliases=x;desktop.renameFans(JSON.stringify(x))
    }
    function disconnectCooler(){
        cooler.release();ccIndex=-1;ccReady=false;ccBusy=false;channels=[];graphs=[];ccToken.clear()
    }
    Connections{
        target:cooler
        function onReady(devices,profiles){
            ccBusy=false;ccReady=true;channels=Array.from(devices);graphs=Array.from(profiles);ccIndex=devices.length?0:-1
            status=devices.length+" controllable channels · "+profiles.length+" graph profiles"
        }
        function onError(s){ccBusy=false;status=s}
        function onApplied(){ccBusy=false;status="CoolerControl accepted the selected profile"}
    }
    function releaseHub(){
        guardState=""
        if(hub.running&&!releasing){releasing=true;hub.stop()}
    }
    function setExternal(v){
        if(v){releaseHub();disconnectCooler()}
        option("external",v)
        if(opts.external){status=releasing?"Releasing Hub V3…":"Hub V3 released"}
    }
    function setFans(v){
        if(!v){if(fanSession)releaseHub();disconnectCooler()}
        option("fans",v)
    }
    function curveArgs(){return [cfg.src,cfg.mode].concat(cfg.curve).map(v=>String(v))}
    function openFan(){
        if(!opts.fans||opts.external||releasing||closingApp||hub.running||!hubPresent)return
        guardError="";guardState="Spinup";fanSession=true
        status="Starting protected fan control…"
        hub.start(["control-fans"].concat(curveArgs()))
    }
    function command(v){
        if(!controlReady||closingApp||!v){status="Start protected control in Fans first";return}
        hub.send(v)
    }
    function spec(z){
        let mult=z.pal===8?z.a+","+z.b:presets[z.pal]
        return [z.a,"rainbow","breathe:"+z.a,"wave:"+mult,"duo:"+z.a+","+z.b,"fade:"+mult,"meteor:"+mult,"board","off"][z.mode]+"@"+z.speed+","+z.dir+" "+z.level
    }
    function light(){
        if(cfg.sync)command("sync "+spec(cfg.zones[0]))
        else for(let i=0;i<4;i++)command(zoneKeys[i]+" "+spec(cfg.zones[i]))
    }
    property var opts: ({auto:false,tray:true,hide:false,keep:true,mini:false,delay:5,display:0,hub:0,external:false,fans:false})
    property bool forceQuit:false
    property bool waitTray:false
    property bool startLCD:false
    property int retries:0
    property bool requestedWidgets:false
    function reveal(){
        waitTray=false
        win.showNormal()
        win.raise()
        win.requestActivate()
    }
    function option(k,v){
        let x=clone(opts);x[k]=v
        if(desktop.configure(JSON.stringify(x),x.auto)){
            opts=x;desktop.setTray(x.tray);status="Settings saved"
        }else {
            if((k==="external"&&v)||(k==="fans"&&!v))opts=x
            status="Could not save KDE settings"
        }
    }
    function endSession(){
        forceQuit=true;closingApp=true;resumeWidgets=false;reconnect=false
        startLCD=false
        if(monitor.running){stopping=true;monitor.stop();status="Restoring widgets…"}
        else Qt.quit()
    }
    function beginStartup(){
        try{
            let pref=JSON.parse(desktop.options())
            for(let key in opts)if(typeof pref[key]===typeof opts[key])opts[key]=pref[key]
        }catch(e){}
        try{let a=JSON.parse(desktop.fanNames());if(a)aliases=a}catch(e){}
        let o=clone(opts);o.auto=desktop.automatic()
        if(o.hub===3)o.external=true
        o.hub=0; o.fans=false
        opts=o
        desktop.setTray(opts.tray)
        waitTray=opts.tray&&opts.hide
        if(!waitTray)win.show()
        else if(!desktop.trayReady)trayGrace.start()
        startLCD=opts.display>0
        if(startLCD){initialDelay.interval=opts.delay*1000+300;initialDelay.start()}
    }
    Timer{id:trayGrace;interval:12000;onTriggered:if(waitTray&&!desktop.trayReady)reveal()}
    Timer{id:initialDelay;onTriggered:retry.start()}
    Timer{
        id:retry;interval:1000;repeat:true;triggeredOnStart:true
        onTriggered:{
            if(startLCD&&lcdType>0&&!lcd.running&&!busyMode){
                startLCD=false
                if(opts.display===1)chooseWidgets()
                if(opts.display===2)chooseMonitor()
            }
            if(++retries>=30){
                if(startLCD)status="Startup timed out. Check the devices and LCD mode."
                startLCD=false
            }
            if(!startLCD)stop()
        }
    }
    onVisibilityChanged:if(win.visibility===Window.Minimized&&opts.mini&&desktop.trayReady&&!closingApp)Qt.callLater(function(){win.hide()})
    Connections{
        target:desktop
        function onTrayChanged(){
            if(!desktop.trayReady&&!win.visible&&!closingApp&&!trayGrace.running)reveal()
            if(desktop.trayReady)trayGrace.stop()
        }
        function onAction(op){
            if(op==="quit"){endSession();return}
            if(closingApp)return
            if(op==="show"||op==="settings"){if(op==="settings")tab=3;reveal()}
            if(op==="monitor"&&lcdType>0)chooseMonitor()
            if(op==="widgets")chooseWidgets()
        }
    }
    Component.onCompleted:{
        if(!shot){
            try{
                let p=JSON.parse(desktop.load())
                if(p.bank.length===5&&p.slot>=0&&p.slot<5){bank=p.bank;slot=p.slot;if(bank[slot])cfg=migrate(clone(bank[slot]))}
            }catch(e){}
            telemetry.start(["watch"]);beginStartup()
        }
    }
    onClosing: function(event){
        event.accepted=false
        if(!forceQuit&&opts.keep&&desktop.trayReady)win.hide()
        else endSession()
    }
    Connections{
        target:telemetry
        function onLine(s){
            if(!s.startsWith("STAT "))return
            readings=s.substring(5).split(" ")
            if(!modeKnown&&lcdType>0&&!busyMode){modeKnown=true;displayMonitor=lcdType===2}
            if(desktop.trayReady)desktop.hint("EX6 Max · CPU "+stat(0)+" · GPU "+stat(1)+(rate?"\n"+rate:""))
        }
    }
    Connections{
        target:monitor
        function onLine(s){
            if(s.startsWith("PHASE ")){phase=s.substring(6);status=phase}
            if(s.startsWith("CARD ")){phase="DRM connected   ·   "+s.substring(5);status=phase}
            if(s.startsWith("RATE ")){
                let a=s.split(" ");rate=a[4]==="0"?"No frames yet. Check the display in KDE.":a[1]+" FPS queued   ·   "+a[2]+" MB/s   ·   errors "+a[3]
            }
            if(s.startsWith("ERROR ")){phase=s.substring(6);status=phase;resumeWidgets=false;if(!win.visible&&!closingApp)reveal()}
            if(s==="RESTORED"){phase="LCD ready for widgets";status=phase}
        }
        function onDone(ok){
            stopping=false;pending=false;rate=""
            if(closingApp){Qt.quit();return}
            displayMonitor=!ok&&lcdType===2
            if(ok&&(resumeWidgets||requestedWidgets))Qt.callLater(dashboard)
            requestedWidgets=false
            resumeWidgets=false
        }
    }
    Connections{
        target:lcd
        function onLine(s){
            if(s.startsWith("Layout sent")){status="Widgets active · "+cfg.light+"%";sending=false;phase=""}
            if(s.startsWith("ex6:")||s.startsWith("ERROR "))status=s
        }
        function onDone(ok){
            sending=false
            if(closingApp)return
            if(pending){pending=false;monitor.start(["session"])}
            else if(reconnect){reconnect=false;Qt.callLater(dashboard)}
        }
    }
    Connections{
        target:hub
        function onLine(s){
            if(s.startsWith("HUB ")){
                let a=s.split(" ");rpm=a[1];pwm=a[2];upstream=a[3]==="1"?"Board":"Hub";targetDuty=a[4]
            }else if(s.startsWith("GUARD ")&&!releasing){
                guardState=s.split(" ")[1]
                status=guardState==="Tracking"?"Fan supervision active":protection
                if(["Hot","Fault"].includes(guardState))alarm(protection)
            }else if(s.startsWith("ex6:")){guardError=s;status=s}
            else if(!s.startsWith("Cooling ·"))status=s
        }
        function onDone(ok){
            rpm="—";pwm="—";upstream="—";targetDuty="—";guardState=""
            let requested=releasing||closingApp
            fanSession=false;releasing=false
            if(!ok||!requested){
                if(!guardError)guardError="Hub control stopped unexpectedly. Check fan RPM and motherboard control now."
                status=guardError;alarm(guardError)
            }else status="Hub session closed. Check external fan control."
        }
    }
    component Txt: Text{
        color:ink;font.pixelSize:14;verticalAlignment:Text.AlignVCenter
        elide:Text.ElideRight
    }
    component Note: Txt{color:sub;font.pixelSize:13;wrapMode:Text.WordWrap;elide:Text.ElideNone;Layout.fillWidth:true}
    component Cap: Txt{color:accent;font.pixelSize:12;font.weight:Font.Bold;font.letterSpacing:1.2}
    component Rule: Rectangle{Layout.fillWidth:true;implicitHeight:1;color:edge}
    component Btn: Button{
        id:btn
        property bool high:false
        property bool chosen:false
        implicitHeight:39
        implicitWidth:Math.max(46,contentItem.implicitWidth+30)
        opacity:enabled?1:0.43
        contentItem:Txt{text:btn.text;horizontalAlignment:Text.AlignHCenter;font.weight:Font.DemiBold;color:btn.high?"#062622":btn.chosen?accent:ink}
        background:Rectangle{
            radius:7
            color:btn.high?(btn.hovered?"#60ebd7":accent):btn.chosen?"#193a3c":btn.down?"#17232a":btn.hovered?"#394751":"#29333b"
            border.color:btn.visualFocus||btn.chosen?accent:btn.high?"transparent":"#39464e"
        }
    }
    component Pick: ComboBox{
        id:pick
        implicitHeight:40
        implicitWidth:186
        leftPadding:13;rightPadding:35
        contentItem:Txt{text:pick.displayText;opacity:pick.enabled?1:0.45}
        background:Rectangle{color:"#11191f";radius:6;border.color:pick.hovered||pick.activeFocus?accent:"#41505a"}
        indicator:Txt{x:pick.width-25;y:(pick.height-height)/2;text:"⌄";color:accent;font.pixelSize:18}
        delegate:ItemDelegate{
            required property int index
            required property string modelData
            width:ListView.view.width;height:39
            highlighted:pick.highlightedIndex===index
            contentItem:Txt{text:parent.modelData;color:parent.highlighted?accent:ink}
            background:Rectangle{color:parent.highlighted?"#203c40":"#202a31"}
        }
        popup:Popup{
            y:pick.height+3;width:Math.max(pick.width,224);padding:3
            topMargin:8;bottomMargin:8
            onOpened:contentItem.positionViewAtIndex(pick.currentIndex,ListView.Center)
            implicitHeight:Math.min(320,contentItem.implicitHeight+6)
            background:Rectangle{color:"#202a31";border.color:edge;radius:7}
            contentItem:ListView{
                clip:true;implicitHeight:contentHeight
                model:pick.popup.visible?pick.delegateModel:null;currentIndex:pick.highlightedIndex
                ScrollBar.vertical:ScrollBar{policy:pick.count>8?ScrollBar.AlwaysOn:ScrollBar.AsNeeded}
            }
        }
    }
    component Panel: Rectangle{
        default property alias items:body.data
        Layout.fillWidth:true;implicitHeight:body.implicitHeight+36
        radius:12;color:"#1a2229";border.color:"#303b43"
        ColumnLayout{id:body;x:19;y:18;width:parent.width-38;spacing:14}
    }
    component Meter: Rectangle{
        property real value:0
        Layout.fillWidth:true;implicitHeight:5;radius:3;color:"#323f47"
        Rectangle{radius:3;width:parent.width*Math.min(100,Math.max(0,parent.value))/100;height:parent.height;color:accent}
    }
    component Dial: Item{
        id:g
        property int idx
        Layout.fillWidth:true;implicitHeight:106
        property int temp:parseInt(readings[idx])||0
        onTempChanged:arc.requestPaint()
        Canvas{
            id:arc;anchors.centerIn:parent;width:96;height:96
            onPaint:{
                let c=getContext("2d");c.reset();c.lineWidth=7;c.lineCap="round"
                function ring(a,b,color){c.beginPath();c.arc(48,48,41,(0.76+a*1.48)*Math.PI,(0.76+b*1.48)*Math.PI);c.strokeStyle=color;c.stroke()}
                ring(0,1,"#303d45");ring(0.9,1,"#ff746f")
                if(g.temp>0)ring(0,Math.min(g.temp,100)/100,accent)
            }
        }
        Txt{anchors.centerIn:parent;text:stat(g.idx);font.pixelSize:25;font.bold:true}
        Cap{anchors.horizontalCenter:parent.horizontalCenter;y:77;text:g.idx===0?"CPU":"GPU"}
    }
    component Swatch: Button{
        id:swh
        property string rgb
        implicitWidth:40;implicitHeight:40
        background:Rectangle{color:"#"+swh.rgb;radius:7;border.color:swh.hovered?"white":"#5991a3ae";border.width:2}
    }
    component Level: RowLayout{
        id:slide
        property int from:0
        property int value:0
        signal edited(int n)
        Layout.fillWidth:true
        Slider{Layout.fillWidth:true;from:slide.from;to:100;stepSize:1;value:slide.value;onMoved:slide.edited(Math.round(value))}
        Txt{text:slide.value+"%";Layout.preferredWidth:48;horizontalAlignment:Text.AlignRight;font.bold:true}
    }
    ColorDialog{
        id:picker
        property var applyColor
        title:"Select color"
        function choose(rgb,fn){applyColor=fn;selectedColor="#"+rgb;open()}
        onAccepted:applyColor(selectedColor.toString().slice(-6).toUpperCase())
    }
    FileDialog{
        id:bgDialog
        title:"Widget background"
        nameFilters:["Images (*.jpg *.jpeg *.png *.webp *.JPG *.PNG)"]
        onAccepted:change("img",desktop.path(selectedFile))
    }
    component Toggle: Switch{
        id:toggle
        indicator:Rectangle{
            x:toggle.leftPadding;y:(toggle.height-height)/2;implicitWidth:48;implicitHeight:25;radius:13
            color:toggle.checked?accent:"#394956"
            Rectangle{width:19;height:19;radius:10;x:toggle.checked?26:3;y:3;color:toggle.checked?"#073736":"#e6f0f3"}
        }
    }
    component Alias: TextField{
        property string channelKey
        Layout.fillWidth:true;implicitHeight:39;maximumLength:40
        selectByMouse:true;color:ink;leftPadding:12;placeholderTextColor:sub
        background:Rectangle{color:"#11191f";radius:6;border.color:parent.activeFocus?accent:"#41505a"}
        text:aliases[channelKey]||""
        onEditingFinished:{saveName(channelKey,text);focus=false}

    }
    Dialog{
        id:ccConfirm;modal:true;anchors.centerIn:parent;width:490;title:"Assign CoolerControl profile?"
        contentItem:Txt{
            wrapMode:Text.WordWrap;elide:Text.ElideNone
            text:currentCC&&graphIndex>=0?currentCC.device+" / "+currentCC.channel+"  ·  "+graphs[graphIndex].sensor+"\n"+graphs[graphIndex].name+"\n\nThis changes the active profile for this channel in CoolerControl. It stays assigned after EX6 closes.":""
        }
        footer:DialogButtonBox{
            Btn{text:"Cancel";DialogButtonBox.buttonRole:DialogButtonBox.RejectRole}
            Btn{text:"Assign";high:true;DialogButtonBox.buttonRole:DialogButtonBox.AcceptRole}
        }
        onAccepted:if(opts.fans&&ccReady&&graphIndex>=0&&!ccBusy){ccBusy=true;cooler.assign(ccIndex,graphIndex)}
    }
                        component CurveView: Rectangle{
                            property var values:[];Layout.fillWidth:true;implicitHeight:240;radius:8;color:"#10191e"
                            Canvas{
                                id:graph;anchors.fill:parent
                                property var points:parent.values
                                onPointsChanged:requestPaint()
                                onVisibleChanged:requestPaint()
                                onPaint:{
                                    let c=getContext("2d");c.reset()
                                    let X=n=>55+(width-86)*n/100
                                    let Y=n=>height-36-(height-60)*n/100
                                    c.font="12px sans-serif";c.fillStyle="#a6b5c0";c.lineWidth=1;c.strokeStyle="#30404a"
                                    for(let n=0;n<=100;n+=20){
                                        c.beginPath();c.moveTo(X(n),Y(0));c.lineTo(X(n),Y(100));c.moveTo(X(0),Y(n));c.lineTo(X(100),Y(n));c.stroke()
                                        c.fillText(n+"°C",X(n)-10,height-13);c.fillText(n+"%",11,Y(n)+4)
                                    }
                                    let a=points;if(a.length<4)return;c.beginPath();c.moveTo(X(a[0]),Y(a[1]))
                                    for(let i=2;i<a.length;i+=2)c.lineTo(X(a[i]),Y(a[i+1]))
                                    c.lineWidth=3;c.strokeStyle="#24d6c1";c.stroke();c.lineTo(X(a[a.length-2]),Y(0));c.lineTo(X(a[0]),Y(0));c.closePath();c.fillStyle="#163a3b";c.globalAlpha=0.56;c.fill();c.globalAlpha=1
                                    for(let i=0;i<a.length;i+=2){c.beginPath();c.arc(X(a[i]),Y(a[i+1]),5,0,Math.PI*2);c.fillStyle=i>=6?"#ffaa6c":"#eaffff";c.fill()}
                                }
                            }
                        }
    ColumnLayout{
        anchors.fill:parent;spacing:0
        Rectangle{
            visible:protection!=="";color:guardState==="Spinup"?"#184245":"#772c29"
            Layout.fillWidth:true;implicitHeight:Math.max(52,warning.implicitHeight+20)
            RowLayout{
                anchors.fill:parent;anchors.leftMargin:16;anchors.rightMargin:16
                Note{id:warning;text:protection;color:"white";font.bold:true}
                Btn{visible:guardError!==""&&!hub.running;text:"Dismiss";onClicked:guardError=""}
                Btn{visible:fanSession;enabled:!releasing;text:"Release hub";onClicked:releaseHub()}
            }
        }
        RowLayout{
            Layout.fillWidth:true;Layout.preferredHeight:72;Layout.leftMargin:22;Layout.rightMargin:22;spacing:12
            RowLayout{
                Layout.preferredWidth:win.width<960?160:218;Layout.maximumWidth:win.width<960?160:218;spacing:6
                Repeater{
                    model:3
                    Rectangle{implicitWidth:7;implicitHeight:25;rotation:22;color:[accent,"#5ea7fc","#ad83f9"][index]}
                }
                Txt{text:"EX6";font.bold:true;font.pixelSize:24;Layout.leftMargin:7}
                Txt{text:"MAX";font.pixelSize:24;color:accent}
                Item{Layout.fillWidth:true}
            }
            Repeater{
                model:["Display","Lighting","Fans","Settings"]
                Btn{text:modelData;chosen:tab===index;onClicked:tab=index;Layout.fillWidth:true;Layout.minimumWidth:implicitWidth}
            }
            Item{Layout.fillWidth:true}
            Btn{text:"Log";onClicked:desktop.log()}
        }
        Rule{}
        RowLayout{
            Layout.fillWidth:true;Layout.fillHeight:true;spacing:0
            Rectangle{
                Layout.preferredWidth:250;Layout.fillHeight:true;color:"#141b20"
                Flickable{
                    anchors.fill:parent;contentWidth:width;contentHeight:side.implicitHeight+44;clip:true;boundsBehavior:Flickable.StopAtBounds
                    ScrollBar.vertical:ScrollBar{}
                    ColumnLayout{
                        id:side;spacing:12;x:19;y:22;width:parent.width-38
                        Cap{text:"SYSTEM"}
                        RowLayout{Layout.fillWidth:true;spacing:0;Dial{idx:0}Dial{idx:1}}
                        Repeater{
                            model:3
                            ColumnLayout{
                                spacing:7;Layout.fillWidth:true
                                RowLayout{
                                    Layout.fillWidth:true
                                    Txt{Layout.fillWidth:true;font.pixelSize:13;text:[cpuName||"CPU",gpuName||"GPU","Memory"][index]}
                                    Txt{font.weight:Font.DemiBold;font.pixelSize:13;text:[stat(3),stat(2),stat(4)][index]}
                                }
                                Meter{value:index===2?100*(Number(readings[4])||0)/(Number(readings[5])||1):Number(readings[3-index])||0}
                            }
                        }
                        Rule{Layout.topMargin:7}
                        Cap{visible:fanSession||readings.slice(6,13).some(v=>Number(v)>0);text:"COOLING"}
                        Repeater{
                            model:7
                            RowLayout{
                                visible:Number(readings[6+index])>0;Layout.fillWidth:true
                                Txt{text:shortName("fan"+(index+1),"Board / FAN "+(index+1));color:sub;Layout.fillWidth:true;font.pixelSize:13}
                                Txt{text:val(6+index," RPM");font.pixelSize:13}
                            }
                        }
                        RowLayout{visible:fanSession;Layout.fillWidth:true;Txt{text:shortName("hub","Hub V3");color:sub;Layout.fillWidth:true}Txt{text:rpm==="—"?"—":rpm+" RPM"}}
                        Meter{visible:fanSession;value:Number(pwm)||0}
                        RowLayout{visible:fanSession;Layout.fillWidth:true;Txt{text:"PWM";color:sub;Layout.fillWidth:true}Txt{text:pwm==="—"?"—":pwm+"%"}}
                        Rule{Layout.topMargin:5}
                        Cap{text:"DEVICES"}
                        Repeater{
                            model:["NexLinq Hub V3","LCD10-HD"]
                            RowLayout{
                                property bool present:index===0?hubPresent:lcdType>0
                                Layout.fillWidth:true;spacing:9
                                Rectangle{implicitWidth:8;implicitHeight:8;radius:4;color:parent.present?accent:"#566570"}
                                Txt{text:modelData;Layout.fillWidth:true}
                                Txt{text:parent.present?(index===0?"USB":lcdType===1?"HID":"DRM"):"—";color:sub;font.pixelSize:12}
                            }
                        }
                        Btn{Layout.fillWidth:true;visible:fanSession;enabled:!releasing;text:"Full speed · 100%";onClicked:hub.send("full")}
                        Btn{Layout.fillWidth:true;visible:hub.running&&!opts.external;enabled:!releasing;text:"Release hub";onClicked:releaseHub()}
                    }
                }
            }
            Rectangle{Layout.fillHeight:true;implicitWidth:1;color:edge}
            Flickable{
                id:scroll
                Layout.fillWidth:true;Layout.fillHeight:true;clip:true;contentWidth:width;contentHeight:pages.implicitHeight+36
                boundsBehavior:Flickable.StopAtBounds
                ScrollBar.vertical:ScrollBar{}
                Connections{target:win;function onTabChanged(){scroll.contentY=0}}
                ColumnLayout{
                    id:pages;x:19;y:18;width:parent.width-38;spacing:16
                    Panel{
                        visible:tab===0
                        RowLayout{
                            Layout.fillWidth:true
                            ColumnLayout{
                                Layout.fillWidth:true
                                Cap{text:"LCD10-HD    /    1600 × 720"}
                                Txt{text:"Display mode";font.pixelSize:21;font.bold:true}
                            }
                            Item{Layout.fillWidth:true}
                            Btn{text:"Widgets";chosen:!displayMonitor;enabled:!pending&&!stopping&&!sending&&!requestedWidgets;onClicked:if(displayMonitor)chooseWidgets()}
                            Btn{text:"Third monitor";chosen:displayMonitor;enabled:!busyMode&&!sending;onClicked:chooseMonitor()}
                        }
                        RowLayout{
                            visible:displayMonitor||busyMode
                            Layout.fillWidth:true;spacing:14
                            ColumnLayout{
                                Layout.fillWidth:true
                                Txt{text:"DRM    /    60 Hz";color:accent;font.bold:true}
                                Note{text:stopping?"Restoring widgets…":rate||phase||"Select Third monitor to resume the renderer."}
                            }
                            Btn{text:"KDE Displays";onClicked:if(!desktop.displays())status="Open Display Configuration in KDE"}
                        }
                    }
                    Panel{
                        visible:tab===0&&!displayMonitor&&!busyMode
                        RowLayout{
                            Layout.fillWidth:true
                            Txt{text:"Widgets";font.pixelSize:21;font.bold:true;Layout.fillWidth:true}
                            Btn{text:"Stop";visible:lcd.running;enabled:!sending&&!busyMode;onClicked:{lcd.stop();status="Widget updates stopped"}}
                            Btn{text:sending?"Sending…":lcd.running?"Update layout":"Apply";high:true;enabled:!busyMode&&!sending&&lcdType!==2;onClicked:dashboard()}
                        }
                        RowLayout{
                            Layout.fillWidth:true;spacing:18
                            Rectangle{
                                Layout.fillWidth:true;Layout.preferredWidth:400;Layout.preferredHeight:width*0.45
                                color:"#"+cfg.bg;radius:7;clip:true
                                Image{anchors.fill:parent;source:desktop.url(cfg.img);sourceSize.width:1200;fillMode:Image.PreserveAspectCrop;asynchronous:true;visible:cfg.img!==""}
                                Repeater{
                                    model:cells.length
                                    Rectangle{
                                        property var box:cells[index]||[0,0,1,1]
                                        width:parent.width*box[2]/4-5;height:parent.height*box[3]/2-5;radius:6
                                        x:box[0]*parent.width/4+2.5;y:box[1]*parent.height/2+2.5
                                        color:"#401c2b36";border.color:"#353c6066"
                                        property int n:cfg.ids[index]
                                        Column{
                                            anchors.centerIn:parent;spacing:4
                                            Txt{anchors.horizontalCenter:parent.horizontalCenter;text:["CPU","GPU","GPU %","CPU %","RAM","FAN 1","FAN 2","FAN 3","FAN 4","FAN 5","FAN 6","FAN 7"][parent.parent.n];font.bold:true;color:"#"+cfg.colors[index];font.pixelSize:Math.max(11,Math.min(parent.parent.width*0.105,parent.parent.height*0.19))}
                                            Txt{anchors.horizontalCenter:parent.horizontalCenter;text:stat(parent.parent.n);font.bold:true;font.pixelSize:Math.min(parent.parent.height*0.32,parent.parent.width*(parent.parent.n===4?0.16:0.23))}
                                        }
                                    }
                                }
                            }
                            ColumnLayout{
                                Layout.preferredWidth:Math.min(295,scroll.width*0.35);spacing:11
                                Cap{text:"LAYOUT   /   "+cells.length+(cells.length===1?" WIDGET":" WIDGETS")}
                                GridLayout{
                                    columns:5;Layout.fillWidth:true;rowSpacing:5;columnSpacing:5
                                    Repeater{
                                        model:10
                                        Button{
                                            id:tile;property int gridNumber:index+1
                                            implicitWidth:30;implicitHeight:38;Layout.fillWidth:true;padding:4
                                            background:Rectangle{color:tile.gridNumber===gridId?"#194845":"#10191e";radius:5;border.color:tile.hovered||tile.gridNumber===gridId?accent:edge}
                                            contentItem:Item{
                                                Repeater{
                                                    model:grids[tile.gridNumber-1]
                                                    Rectangle{
                                                        x:Math.floor(modelData[0]*parent.width/4)+1;y:Math.floor(modelData[1]*parent.height/2)+1
                                                        width:Math.max(1,Math.floor((modelData[0]+modelData[2])*parent.width/4)-x-1);height:Math.floor((modelData[1]+modelData[3])*parent.height/2)-y-1
                                                        radius:1;color:gridId===tile.gridNumber?accent:"#778b98"
                                                    }
                                                }
                                            }
                                            Accessible.name:"Layout "+gridNumber
                                            ToolTip.visible:hovered;ToolTip.text:"Layout "+gridNumber+" · "+grids[gridNumber-1].length+" widgets"
                                            onClicked:change("grid",gridNumber)
                                        }
                                    }
                                }
                                RowLayout{
                                    Swatch{rgb:cfg.bg;onClicked:picker.choose(cfg.bg,function(v){change("bg",v);change("img","")})}
                                    Btn{Layout.fillWidth:true;text:cfg.img?"Change image":"Image file";onClicked:bgDialog.open()}
                                    Btn{visible:cfg.img!=="";text:"×";onClicked:change("img","")}
                                }
                                Note{text:"Brightness"}
                                Level{from:10;value:cfg.light;onEdited:n=>change("light",n)}
                            }
                        }
                        Rule{}
                        Cap{text:"SENSORS & COLORS"}
                        GridLayout{
                            Layout.fillWidth:true;columns:width>730?3:2;columnSpacing:14;rowSpacing:10
                            Repeater{
                                model:cells.length
                                RowLayout{
                                    Layout.fillWidth:true;Layout.preferredWidth:230;spacing:7
                                    Txt{text:index+1;color:sub;font.pixelSize:13}
                                    Pick{Layout.fillWidth:true;Layout.minimumWidth:140;model:labels;currentIndex:cfg.ids[index];onActivated:n=>swap("ids",index,n)}
                                    Swatch{rgb:cfg.colors[index];onClicked:{let i=index;picker.choose(cfg.colors[i],function(v){swap("colors",i,v)})}}
                                }
                            }
                        }
                    }
                    Panel{
                        visible:tab===1
                        RowLayout{
                            Layout.fillWidth:true
                            Txt{text:"OpenRGB integration";font.pixelSize:19;font.bold:true;Layout.fillWidth:true}
                            Toggle{checked:opts.external;enabled:!releasing;onClicked:setExternal(checked)}
                        }
                        Note{visible:!opts.external&&!controlReady;text:"Lighting requires a supervised hub session. Start it in Fans or use external lighting."}
                    }
                    Panel{
                        visible:tab===1&&!opts.external
                        enabled:!releasing
                        RowLayout{
                            Layout.fillWidth:true
                            Txt{text:"Lighting";font.pixelSize:22;font.bold:true;Layout.fillWidth:true}
                            Btn{text:"Sync all";chosen:cfg.sync;onClicked:change("sync",true)}
                            Btn{text:"By zone";chosen:!cfg.sync;onClicked:change("sync",false)}
                            Btn{text:"Apply";high:true;enabled:controlReady;onClicked:light()}
                        }
                        GridLayout{
                            Layout.fillWidth:true;columns:width>695?4:2;columnSpacing:9;rowSpacing:9
                            Repeater{
                                model:4
                                ColumnLayout{
                                    Layout.fillWidth:true;Layout.preferredWidth:170
                                    Btn{Layout.fillWidth:true;text:zoneNames[index];chosen:cfg.sync||zone===index;onClicked:{zone=index;change("sync",false)}}
                                    Row{
                                        Layout.fillWidth:true;Layout.preferredHeight:5
                                        property var zoneCfg:cfg.zones[cfg.sync?0:index]
                                        property var shades:zoneCfg.mode===1?["f74545","ffb72a","99ef39","21e0e1","6a55ff","ea39ee"]:zoneCfg.mode>=7?["44505a"]:zoneCfg.mode===4?[zoneCfg.a,zoneCfg.b]:zoneCfg.mode===0||zoneCfg.mode===2?[zoneCfg.a]:zoneCfg.pal===8?[zoneCfg.a,zoneCfg.b]:presets[zoneCfg.pal].split(",")
                                        Repeater{model:parent.shades;Rectangle{width:parent.width/parent.shades.length;height:5;color:"#"+modelData}}
                                    }
                                }
                            }
                        }
                        Rule{}
                        RowLayout{
                            Layout.fillWidth:true;spacing:16
                            ColumnLayout{
                                Layout.fillWidth:true
                                Cap{text:"EFFECT"}
                                Pick{Layout.fillWidth:true;model:effects;currentIndex:selected.mode;onActivated:n=>changeZ("mode",n)}
                            }
                            Btn{visible:[3,5,6].includes(selected.mode);text:"Custom colors";chosen:selected.pal===8;onClicked:changeZ("pal",8);Layout.alignment:Qt.AlignBottom}
                            ColumnLayout{
                                visible:[0,2,4].includes(selected.mode)||([3,5,6].includes(selected.mode)&&selected.pal===8)
                                Cap{text:"COLOR"}
                                RowLayout{
                                    Swatch{rgb:selected.a;onClicked:picker.choose(selected.a,function(v){changeZ("a",v)})}
                                    Swatch{visible:![0,2].includes(selected.mode);rgb:selected.b;onClicked:picker.choose(selected.b,function(v){changeZ("b",v)})}
                                }
                            }
                        }
                        GridLayout{
                            visible:[3,5,6].includes(selected.mode);Layout.fillWidth:true;columns:width>650?4:2;columnSpacing:10;rowSpacing:8
                            Repeater{
                                model:8
                                Button{
                                    Layout.fillWidth:true;Layout.preferredWidth:145;implicitHeight:49
                                    background:Rectangle{color:"#11191f";border.color:selected.pal===index||parent.hovered?accent:edge;radius:7}
                                    contentItem:Column{
                                        spacing:6
                                        Txt{text:presetNames[index];font.pixelSize:13;anchors.horizontalCenter:parent.horizontalCenter}
                                        Row{
                                            anchors.horizontalCenter:parent.horizontalCenter;width:parent.width-12
                                            property var shades:presets[index].split(",")
                                            Repeater{model:parent.shades;Rectangle{width:parent.width/parent.shades.length;height:9;color:"#"+modelData}}
                                        }
                                    }
                                    onClicked:changeZ("pal",index)
                                }
                            }
                        }
                        RowLayout{
                            visible:selected.mode<7;Layout.fillWidth:true;spacing:16
                            ColumnLayout{
                                Layout.fillWidth:true;Cap{text:"BRIGHTNESS"}
                                Level{value:selected.level;onEdited:n=>changeZ("level",n)}
                            }
                            ColumnLayout{
                                visible:selected.mode>0;Cap{text:"SPEED"}
                                Pick{implicitWidth:166;model:["Slow","Medium","Fast"];currentIndex:selected.speed-1;onActivated:n=>changeZ("speed",n+1)}
                            }
                            ColumnLayout{
                                visible:[1,3,4,6].includes(selected.mode);Cap{text:"DIRECTION"}
                                RowLayout{
                                    Btn{text:"← Left";chosen:selected.dir===0;onClicked:changeZ("dir",0)}
                                    Btn{text:"Right →";chosen:selected.dir===1;onClicked:changeZ("dir",1)}
                                }
                            }
                        }
                    }
                    Panel{
                        visible:tab===2
                        RowLayout{
                            Layout.fillWidth:true
                            Txt{text:"Fan control";font.pixelSize:21;font.bold:true;Layout.fillWidth:true}
                            Cap{text:opts.fans?"ENABLED":"EXTERNAL"}
                            Toggle{checked:opts.fans;enabled:!releasing;onClicked:setFans(checked)}
                        }
                        Note{visible:opts.external;text:"External lighting owns the hub. EX6 does not control hub fans."}
                        Note{visible:!opts.fans&&!opts.external;text:"EX6 is not controlling the hub. Fan control starts disabled at every launch."}
                        Rule{}
                        Cap{visible:!ccReady||!opts.external;text:"CHANNEL NAMES"}
                        Repeater{
                            model:8
                            RowLayout{
                                property string key:index===7?"hub":"fan"+(index+1)
                                visible:index===7?hubPresent&&!opts.external:(readings[index+6]!==undefined&&readings[index+6]!=="-"&&!channels.some(c=>labelKey(c)==="fan"+(index+1)))
                                Layout.fillWidth:true;spacing:12
                                Txt{Layout.preferredWidth:135;text:index===7?"Hub V3 · Port 1":"Board · FAN "+(index+1);color:sub}
                                Alias{channelKey:parent.key;placeholderText:index===7?"Hub fans":"FAN "+(index+1)}
                                Txt{Layout.preferredWidth:109;horizontalAlignment:Text.AlignRight;text:index===7?(rpm==="—"?"—":rpm+" RPM"):val(index+6," RPM")}
                            }
                        }
                    }
                    Panel{
                        visible:tab===2&&opts.fans
                        RowLayout{
                            Layout.fillWidth:true
                            Txt{text:"CoolerControl";font.pixelSize:19;font.bold:true;Layout.fillWidth:true}
                            Btn{text:"Open CoolerControl";onClicked:desktop.coolerUI()}
                            Btn{
                                text:ccBusy?"Working…":ccReady?"Disconnect":"Connect";enabled:!ccBusy;high:!ccReady
                                onClicked:{
                                    if(ccReady){disconnectCooler();return}
                                    ccBusy=true;cooler.discover(ccToken.text);ccToken.clear()
                                }
                            }
                        }
                        TextField{
                            id:ccToken;Layout.fillWidth:true;visible:!ccReady;echoMode:TextInput.Password
                            placeholderText:"Local access token, if required · session only";selectByMouse:true
                            color:ink;implicitHeight:40
                        }
                        Note{visible:ccReady&&channels.length===0;text:"No writable fan channels reported by CoolerControl."}
                        Note{visible:ccReady&&graphs.length===0;text:"Create a graph profile with a temperature source in CoolerControl, then reconnect."}
                        Repeater{
                            model:channels
                            RowLayout{
                                Layout.fillWidth:true
                                Btn{
                                    Layout.fillWidth:true;Layout.preferredWidth:245;chosen:ccIndex===index
                                    text:modelData.device+" / "+modelData.channel
                                    onClicked:ccIndex=index
                                }
                                Alias{channelKey:labelKey(modelData);placeholderText:modelData.name}
                            }
                        }
                        ColumnLayout{
                            Layout.fillWidth:true;spacing:12;visible:currentCC!==null&&graphs.length>0
                            Cap{text:currentCC?shortName(labelKey(currentCC),currentCC.name).toUpperCase():""}
                            RowLayout{
                                Layout.fillWidth:true;spacing:14
                                ColumnLayout{
                                    Layout.fillWidth:true;Layout.preferredWidth:250
                                    Cap{text:"TEMPERATURE SOURCE"}
                                    Pick{
                                        Layout.fillWidth:true;model:sensorsCC.map(g=>g.sensor)
                                        currentIndex:sensorsCC.findIndex(g=>g.source===choice.source)
                                        displayText:currentIndex<0?"Select a sensor":currentText
                                        onActivated:n=>chooseCC(sensorsCC[n])
                                    }
                                }
                                ColumnLayout{
                                    Layout.fillWidth:true;Layout.preferredWidth:250
                                    Cap{text:"GRAPH PROFILE"}
                                    Pick{
                                        Layout.fillWidth:true;model:matching.map(g=>g.name)
                                        currentIndex:matching.findIndex(g=>g.uid===choice.uid)
                                        enabled:matching.length>0
                                        displayText:currentIndex<0?"Select a profile":currentText
                                        onActivated:n=>chooseCC(matching[n])
                                    }
                                }
                            }
                            CurveView{visible:graphIndex>=0;values:graphIndex<0?[]:graphs[graphIndex].points.reduce((a,b)=>a.concat(b),[])}
                            Btn{
                                Layout.alignment:Qt.AlignRight;high:true;enabled:graphIndex>=0&&!ccBusy
                                text:"Assign profile";onClicked:ccConfirm.open()
                            }
                        }
                    }
                    Panel{
                        visible:tab===2&&opts.fans&&!opts.external&&hubPresent
                        RowLayout{
                            Layout.fillWidth:true
                            ColumnLayout{
                                Layout.fillWidth:true
                                Cap{text:"NEXLINQ HUB V3    /    PORT 1"}
                                Txt{text:shortName("hub","Hub fans");font.pixelSize:21;font.bold:true;Layout.fillWidth:true}
                            }
                            Btn{text:fanSession?"Release hub":"Connect hub";enabled:!releasing;onClicked:fanSession?releaseHub():confirm.open()}
                            Btn{text:"Apply curve";high:true;enabled:controlReady;onClicked:confirm.open()}
                        }
                        ColumnLayout{
                            Layout.fillWidth:true;spacing:12
                        Note{color:accent;text:"CPU or GPU ≥ 80 °C overrides every input and profile with 100% PWM."}
                        Note{visible:fanSession;text:guardState+"   ·   "+rpm+" RPM   ·   "+(cfg.src===3&&controlReady?"Minimum ":"Target ")+targetDuty+"%   ·   Reported "+pwm+"%"}
                        RowLayout{
                            Layout.fillWidth:true;spacing:14
                            ColumnLayout{
                                Layout.fillWidth:true
                                Cap{text:"SOURCE"}
                                Pick{Layout.fillWidth:true;model:inputs;currentIndex:cfg.src;onActivated:n=>change("src",n)}
                            }
                            ColumnLayout{
                                Layout.fillWidth:true;enabled:cfg.src!==3
                                Cap{text:"MODE"}
                                Pick{Layout.fillWidth:true;model:fanModes;currentIndex:cfg.mode;onActivated:n=>{change("mode",n);if(n<3)change("curve",curves[n].slice())}}
                            }
                            ColumnLayout{
                                Cap{text:"LIVE"}
                                Txt{text:upstream+"   /   "+(pwm==="—"?"—":pwm+"%");Layout.preferredHeight:40}
                            }
                        }
                        CurveView{visible:cfg.src!==3;values:cfg.curve}
                        GridLayout{
                            visible:cfg.src!==3;Layout.fillWidth:true;columns:width>695?5:3
                            Repeater{
                                model:5
                                ColumnLayout{
                                    Layout.fillWidth:true
                                    Cap{text:"POINT  "+(index+1)}
                                    SpinBox{
                                        editable:true;Layout.fillWidth:true;enabled:cfg.mode===3&&index>0&&index<3
                                        from:index===0?0:cfg.curve[index*2-2]+1
                                        to:index===4?100:cfg.curve[index*2+2]-1
                                        value:cfg.curve[index*2]
                                        textFromValue:function(v){return v+" °C"}
                                        valueFromText:function(t){return parseInt(t)}
                                        onValueModified:swap("curve",index*2,value)
                                    }
                                    SpinBox{
                                        editable:true;Layout.fillWidth:true;enabled:cfg.mode===3&&index<3
                                        from:index===0?40:cfg.curve[index*2-1]
                                        to:index===4?100:cfg.curve[index*2+3]
                                        value:cfg.curve[index*2+1]
                                        textFromValue:function(v){return v+" %"}
                                        valueFromText:function(t){return parseInt(t)}
                                        onValueModified:swap("curve",index*2+1,value)
                                    }
                                }
                            }
                        }
                        Note{text:cfg.src===3?"Only use with a connected PWM cable. Low feedback triggers full speed.":"Port 1 controls all fans on this hub channel."}
                        }
                    }
                    Panel{
                        visible:tab===3
                        Txt{text:"Startup and window";font.pixelSize:21;font.bold:true}
                        Repeater{
                            model:["Start at KDE login","Show tray icon","Start hidden","Close to tray","Minimize to tray"]
                            RowLayout{
                                property string key:["auto","tray","hide","keep","mini"][index]
                                Layout.fillWidth:true;enabled:index<2||opts.tray;opacity:enabled?1:0.45
                                Txt{text:modelData;Layout.fillWidth:true}
                                Toggle{checked:opts[parent.key];onClicked:option(parent.key,checked)}
                            }
                        }
                        Note{text:!opts.tray?"Closing the window will quit EX6.":desktop.trayReady?"Use Quit EX6 in the tray to exit.":"Tray unavailable. The window will remain accessible."}
                    }
                    Panel{
                        visible:tab===3
                        Cap{text:"ON STARTUP"}
                        GridLayout{
                            Layout.fillWidth:true;columns:2;columnSpacing:25;rowSpacing:10
                            Txt{text:"Delay (seconds)";Layout.fillWidth:true}
                            SpinBox{Layout.fillWidth:true;from:0;to:60;value:opts.delay;onValueModified:option("delay",value)}
                            Txt{text:"Display"}
                            Pick{Layout.fillWidth:true;model:["Leave unchanged","Saved widgets","Third monitor"];currentIndex:opts.display;onActivated:n=>option("display",n)}
                        }
                        Note{text:"Only the display can start automatically. Hub access requires confirmation each session."}
                        Rule{}
                        RowLayout{
                            Note{text:"Settings are saved automatically."}
                            Btn{text:"Quit EX6";onClicked:endSession()}
                        }
                    }
                }
            }
        }
        Rule{}
        RowLayout{
            Layout.fillWidth:true;Layout.leftMargin:18;Layout.rightMargin:18;Layout.preferredHeight:66;spacing:10
            Pick{model:names;currentIndex:slot;implicitWidth:158;onActivated:n=>loadSlot(n)}
            Btn{text:"Save profile";onClicked:save()}
            Txt{text:win.status;Layout.fillWidth:true;Layout.minimumWidth:80;wrapMode:Text.Wrap;maximumLineCount:2;color:sub;font.pixelSize:13}
            Cap{text:"0.7.2"}
        }
    }
    Dialog{
        id:confirm;modal:true;anchors.centerIn:parent;width:510;title:fanSession?"Apply protected curve?":"Take control of hub cooling?"
        contentItem:Txt{
            wrapMode:Text.WordWrap;elide:Text.ElideNone
            text:inputs[cfg.src]+"  /  "+(cfg.src===3?"Verify the PWM cable.":fanModes[cfg.mode])+"\n\n"+(fanSession?"":"This can override motherboard cooling. EX6 will request 100% and check fan feedback first. Test only at idle.\n\n")+"Full speed at 80 °C in all modes. Experimental on V1.00.01. Verify actual RPM. If the check fails, verify that motherboard control resumes."
        }
        footer:DialogButtonBox{
            Btn{text:"Cancel";DialogButtonBox.buttonRole:DialogButtonBox.RejectRole}
            Btn{text:fanSession?"Apply":"Start check";high:true;DialogButtonBox.buttonRole:DialogButtonBox.AcceptRole}
        }
        property bool applying:false
        onAboutToShow:applying=fanSession
        onAccepted:{
            if(!applying)openFan()
            else if(controlReady)hub.send("fan "+curveArgs().join(" "))
        }
    }
}
