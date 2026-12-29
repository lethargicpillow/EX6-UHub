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
    property string status: "Выбери режим экрана или открой настройки хаба"
    property string phase: ""
    property string rate: ""
    property bool pending: false
    property bool stopping: false
    property bool closingApp: false
    property bool resumeWidgets: false
    property bool sending: false
    property bool reconnect: false
    property bool sdk: false
    property var readings: []
    property string rpm: "—"
    property string pwm: "—"
    property string upstream: "—"
    property int slot: 0
    property var bank: [null,null,null,null,null]
    readonly property var names: ["Основной","Игры","Ночь","Работа","Свой"]
    readonly property var source: ["cpu","gpu","load","cpu-load","ram","fan1","fan2","fan3","fan4","fan5","fan6","fan7"]
    readonly property var labels: ["CPU · температура","GPU · температура","GPU · загрузка","CPU · загрузка","Оперативная память","Вентилятор 1","Вентилятор 2","Вентилятор 3","Вентилятор 4","Вентилятор 5","Вентилятор 6","Вентилятор 7"]
    readonly property var curves: [[0,20,50,25,75,50,90,100,100,100],[0,30,50,40,70,60,90,100,100,100],[0,60,50,60,75,75,90,100,100,100]]
    readonly property var presetNames: ["Океан","Лава","Аврора","Север","Сакура","Закат","Лес","Синтвейв"]
    readonly property var presets: ["041031,102986,0669F4,00DDF0,4AFFBF,00A7AF,1642AA,0A1945","34101C,780512,CE2406,FF5708,FFBA29,FFE2A0,FF8210,B32300","4505B5,D017D4,FF3270,FF9233,642CFF","E0F6FF,71BAFF,1755CC","FFE4EF,FF99AE,FC5698,B32D88","FF3520,FF7611,FECA45,F72F88,8715D5","063A30,118968,3AF79B,C9FF93","11004A,6501F2,ED00F1,00EFFF"]
    readonly property var zoneKeys: ["fans","top","middle","bottom"]
    readonly property var zoneNames: ["Вентиляторы","Верхняя полоса","Центральная","Нижняя полоса"]
    readonly property var effects: ["Постоянный","Радуга","Дыхание","Волна","Два цвета","Переход","Метеор","От платы","Выкл."]
    readonly property var inputs: ["CPU","GPU","Максимум CPU и GPU","PWM от платы"]
    readonly property var fanModes: ["Тихий","Баланс","Производительность","Свой"]
    function clone(o){return JSON.parse(JSON.stringify(o))}
    function fresh(){
        let z={mode:3,pal:0,a:"24D6C1",b:"8369FF",speed:2,dir:1,level:70}
        return {count:3,ids:[0,2,1,3,4,0,1,2],colors:["2DD9C5","7CA6FF","FFAB62","EB86BB","A995FF","FF7183","67E8F9","FCD34D"],bg:"09141C",img:"",light:70,zones:[clone(z),clone(z),clone(z),clone(z)],sync:true,src:2,mode:1,curve:curves[1].slice(),sdkLevel:70}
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
    function stat(i){return val(i<5?i:i+1,i<2?"°":i<4?"%":i===4?" ГБ":"")}
    function save(){
        let x=bank.slice(); x[slot]=clone(cfg)
        if(desktop.save(JSON.stringify({slot:slot,bank:x}))){bank=x;status="Профиль «"+names[slot]+"» сохранён"}else status="Ошибка сохранения профиля"
    }
    function loadSlot(i){
        slot=i;cfg=bank[i]?clone(bank[i]):fresh()
        status=(bank[i]?"Профиль загружен":"Пустой слот · стандартные настройки")+" · изменения ещё не отправлены"
    }
    function startMonitor(){
        startLCD=false;resumeWidgets=lcd.running; status="Запуск монитора…";sending=false;reconnect=false;phase="Подготовка…";rate=""
        if(lcd.running){pending=true;lcd.stop()}else monitor.start(["session"])
    }
    function dashboard(){
        startLCD=false;let ids=cfg.ids.slice(0,cfg.count)
        for(let i of ids)if(i>=5 && stat(i)==="—"){status=labels[i]+" · датчик недоступен";return}
        sending=true;status="Передаю макет на LCD…"
        if(lcd.running){reconnect=true;lcd.stop();return}
        lcd.start(["dashboard","--widgets",ids.map(i=>source[i]).join(","),"--colors",cfg.colors.slice(0,cfg.count).join(","),"--brightness",String(cfg.light),cfg.img?"--image":"--background",cfg.img||cfg.bg])
    }
    function command(v){
        startHub=false;if(!hub.running)hub.start(["control"])
        if(v)hub.send(v)
    }
    function spec(z){
        let mult=z.pal===8?z.a+","+z.b:presets[z.pal]
        return [z.a,"rainbow","breathe:"+z.a,"wave:"+mult,"duo:"+z.a+","+z.b,"fade:"+mult,"meteor:"+mult,"board","off"][z.mode]+"@"+z.speed+","+z.dir+" "+z.level
    }
    function light(){
        if(cfg.sync)command("sync "+spec(cfg.zones[0]))
        else for(let i=0;i<4;i++)command(zoneKeys[i]+" "+spec(cfg.zones[i]))
    }
    property var opts: ({auto:false,tray:true,hide:false,keep:true,mini:false,delay:5,display:0,hub:0})
    property bool forceQuit:false
    property bool waitTray:false
    property bool startLCD:false
    property bool startHub:false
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
            opts=x;desktop.setTray(x.tray);status="Настройки сохранены"
        }else status="Не удалось записать настройки KDE"
    }
    function endSession(){
        forceQuit=true;closingApp=true;resumeWidgets=false;reconnect=false
        startLCD=false;startHub=false
        if(monitor.running){stopping=true;monitor.stop();status="Возвращаю LCD в режим виджетов…"}
        else Qt.quit()
    }
    function beginStartup(){
        try{
            let pref=JSON.parse(desktop.options())
            for(let key in opts)if(typeof pref[key]===typeof opts[key])opts[key]=pref[key]
        }catch(e){}
        let o=clone(opts);o.auto=desktop.automatic();opts=o
        desktop.setTray(opts.tray)
        waitTray=opts.tray&&opts.hide
        if(!waitTray)win.show()
        else if(!desktop.trayReady)trayGrace.start()
        startLCD=opts.display>0;startHub=opts.hub>0
        if(startLCD||startHub){initialDelay.interval=opts.delay*1000+300;initialDelay.start()}
    }
    Timer{id:trayGrace;interval:12000;onTriggered:if(waitTray&&!desktop.trayReady)reveal()}
    Timer{id:initialDelay;onTriggered:retry.start()}
    Timer{
        id:retry;interval:1000;repeat:true;triggeredOnStart:true
        onTriggered:{
            if(startLCD&&lcdType>0&&!lcd.running&&!busyMode){
                startLCD=false
                if(opts.display===1){if(lcdType===2){requestedWidgets=true;monitor.start(["restore"])}else dashboard()}
                if(opts.display===2)startMonitor()
            }
            if(startHub&&hubPresent&&!hub.running){
                startHub=false
                if(opts.hub===1)command("")
                if(opts.hub===2)light()
                if(opts.hub===3)command("sdk "+cfg.sdkLevel)
            }
            if(++retries>=30){
                if(startLCD||startHub)status="Автозапуск · проверь подключение устройств и режим LCD"
                startLCD=false;startHub=false
            }
            if(!startLCD&&!startHub)stop()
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
            if(op==="lighting")light()
            if(op==="monitor"&&!busyMode&&!sending&&lcdType>0)startMonitor()
            if(op==="widgets"&&!stopping&&!sending&&!pending){
                if(monitor.running){requestedWidgets=true;stopping=true;monitor.stop()}
                else if(lcdType===2){requestedWidgets=true;monitor.start(["restore"])}else dashboard()
            }
        }
    }
    Component.onCompleted:{
        if(!shot){
            try{
                let p=JSON.parse(desktop.load())
                if(p.bank.length===5&&p.slot>=0&&p.slot<5){bank=p.bank;slot=p.slot;if(bank[slot])cfg=clone(bank[slot])}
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
        function onLine(s){if(s.startsWith("STAT ")){readings=s.substring(5).split(" ");if(desktop.trayReady)desktop.hint("EX6 Max · CPU "+stat(0)+" · GPU "+stat(1)+(rate?"\n"+rate:""))}}
    }
    Connections{
        target:monitor
        function onLine(s){
            if(s.startsWith("PHASE "))phase=s.substring(6)
            if(s.startsWith("CARD ")){phase="DRM подключён   ·   "+s.substring(5);status=phase}
            if(s.startsWith("RATE ")){
                let a=s.split(" ");rate=a[4]==="0"?"Кадров пока нет. Проверь выход в KDE.":a[1]+" кадр/с   ·   "+a[2]+" МБ/с   ·   ошибок "+a[3]
            }
            if(s.startsWith("ERROR ")){phase=s.substring(6);status=phase;resumeWidgets=false;if(!win.visible&&!closingApp)reveal()}
            if(s==="RESTORED"){phase="LCD готов к виджетам";status=phase}
        }
        function onDone(ok){
            stopping=false;pending=false;rate=""
            if(closingApp){Qt.quit();return}
            if(ok&&(resumeWidgets||requestedWidgets))Qt.callLater(dashboard)
            requestedWidgets=false
            resumeWidgets=false
        }
    }
    Connections{
        target:lcd
        function onLine(s){
            if(s.startsWith("Layout sent")){status="Виджеты обновляются · "+cfg.light+"%";sending=false;phase=""}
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
                let a=s.split(" ");rpm=a[1];pwm=a[2];upstream=a[3]==="1"?"Плата":a[3]==="0"?"Хаб":"—"
            }else if(s.startsWith("SDK ")){sdk=s==="SDK ON";status=sdk?"OpenRGB · ожидаю клиента на 127.0.0.1:6743":"Включено ручное управление"}
            else if(!s.startsWith("Hub V3 отвечает"))status=s
        }
        function onDone(ok){rpm="—";pwm="—";upstream="—";sdk=false}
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
        title:"Выбор цвета"
        function choose(rgb,fn){applyColor=fn;selectedColor="#"+rgb;open()}
        onAccepted:applyColor(selectedColor.toString().slice(-6).toUpperCase())
    }
    FileDialog{
        id:bgDialog
        title:"Фон виджетов"
        nameFilters:["Изображения (*.jpg *.jpeg *.png *.webp *.JPG *.PNG)"]
        onAccepted:change("img",desktop.path(selectedFile))
    }
    ColumnLayout{
        anchors.fill:parent;spacing:0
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
                model:["Экран","Подсветка","Вентиляторы","Настройки"]
                Btn{text:modelData;chosen:tab===index;onClicked:tab=index;Layout.fillWidth:true;Layout.minimumWidth:implicitWidth}
            }
            Item{Layout.fillWidth:true}
            Btn{text:"Журнал";onClicked:desktop.log()}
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
                        Cap{text:"СИСТЕМА"}
                        RowLayout{Layout.fillWidth:true;spacing:0;Dial{idx:0}Dial{idx:1}}
                        Repeater{
                            model:3
                            ColumnLayout{
                                spacing:7;Layout.fillWidth:true
                                RowLayout{
                                    Layout.fillWidth:true
                                    Txt{Layout.fillWidth:true;font.pixelSize:13;text:[cpuName||"CPU",gpuName||"GPU","Память"][index]}
                                    Txt{font.weight:Font.DemiBold;font.pixelSize:13;text:[stat(3),stat(2),stat(4)][index]}
                                }
                                Meter{value:index===2?100*(Number(readings[4])||0)/(Number(readings[5])||1):Number(readings[3-index])||0}
                            }
                        }
                        Rule{Layout.topMargin:7}
                        Cap{text:"ОХЛАЖДЕНИЕ"}
                        Repeater{
                            model:7
                            RowLayout{
                                visible:Number(readings[6+index])>0;Layout.fillWidth:true
                                Txt{text:"Плата  /  FAN "+(index+1);color:sub;Layout.fillWidth:true;font.pixelSize:13}
                                Txt{text:val(6+index," об/мин");font.pixelSize:13}
                            }
                        }
                        RowLayout{Layout.fillWidth:true;Txt{text:"Hub V3";color:sub;Layout.fillWidth:true}Txt{text:rpm==="—"?"—":rpm+" об/мин"}}
                        Meter{value:Number(pwm)||0}
                        RowLayout{Layout.fillWidth:true;Txt{text:"PWM";color:sub;Layout.fillWidth:true}Txt{text:pwm==="—"?"—":pwm+"%"}}
                        Rule{Layout.topMargin:5}
                        Cap{text:"УСТРОЙСТВА"}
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
                        Btn{Layout.fillWidth:true;text:hub.running?"Завершить сеанс хаба":"Подключить хаб";onClicked:hub.running?hub.stop():command("")}
                        Note{text:hub.running?"Хаб получает температуры CPU и GPU.":"Для чтения оборотов открой сеанс хаба."}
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
                                spacing:5;Layout.fillWidth:true
                                Cap{text:"LCD10-HD     /     USB 2.0"}
                                Txt{text:"Третий монитор";font.pixelSize:23;font.bold:true}
                            }
                            Item{Layout.fillWidth:true}
                            Btn{visible:lcdType===2&&!busyMode;text:"Вернуть виджеты";onClicked:{requestedWidgets=true;monitor.start(["restore"])}}
                            Btn{
                                text:busyMode?(stopping?"Остановка…":"Остановить"):"Подключить"
                                high:!busyMode;enabled:!pending&&!stopping&&!sending
                                onClicked:{
                                    if(monitor.running){stopping=true;monitor.stop()}
                                    else startMonitor()
                                }
                            }
                        }
                        RowLayout{
                            Layout.fillWidth:true;spacing:14
                            ColumnLayout{
                                Layout.fillWidth:true;spacing:6
                                Txt{text:"1600 × 720    /    60 Гц    /    DRM";color:accent;font.weight:Font.DemiBold}
                                Note{text:stopping?"Возвращаю LCD в режим виджетов…":rate||phase||(lcdType===2?"Панель в режиме монитора. Останови внешний сеанс перед возвратом.":"Отдельный рабочий стол. Положение и обои задаются в KDE.")}
                            }
                            Btn{text:"Экраны KDE";onClicked:if(!desktop.displays())status="Открой настройки дисплеев в KDE"}
                        }
                    }
                    Panel{
                        visible:tab===0
                        RowLayout{
                            Layout.fillWidth:true
                            Txt{text:"Виджеты";font.pixelSize:21;font.bold:true;Layout.fillWidth:true}
                            Btn{text:"Стоп";visible:lcd.running;enabled:!sending&&!busyMode;onClicked:{lcd.stop();status="Обновление виджетов остановлено"}}
                            Btn{text:sending?"Передача…":lcd.running?"Обновить макет":"Применить";high:true;enabled:!busyMode&&!sending&&lcdType!==2;onClicked:dashboard()}
                        }
                        RowLayout{
                            Layout.fillWidth:true;spacing:18
                            Rectangle{
                                Layout.fillWidth:true;Layout.preferredWidth:400;Layout.preferredHeight:width*0.45
                                color:"#"+cfg.bg;radius:7;clip:true
                                Image{anchors.fill:parent;source:desktop.url(cfg.img);sourceSize.width:1200;fillMode:Image.PreserveAspectCrop;asynchronous:true;visible:cfg.img!==""}
                                Repeater{
                                    model:cfg.count
                                    Rectangle{
                                        width:parent.width/4-5;height:parent.height/2-5;radius:6
                                        x:(cfg.count===3?0.5+index:index%4)*parent.width/4+2.5
                                        y:(cfg.count===3?0.5:Math.floor(index/4))*parent.height/2+2.5
                                        color:"#401c2b36";border.color:"#353c6066"
                                        property int n:cfg.ids[index]
                                        Column{
                                            anchors.centerIn:parent;spacing:4
                                            Txt{anchors.horizontalCenter:parent.horizontalCenter;text:["CPU","GPU","GPU %","CPU %","RAM","FAN 1","FAN 2","FAN 3","FAN 4","FAN 5","FAN 6","FAN 7"][parent.parent.n];font.bold:true;color:"#"+cfg.colors[index];font.pixelSize:Math.max(11,parent.parent.width*0.105)}
                                            Txt{anchors.horizontalCenter:parent.horizontalCenter;text:stat(parent.parent.n);font.bold:true;font.pixelSize:parent.parent.width*(parent.parent.n===4?0.16:0.23)}
                                        }
                                    }
                                }
                            }
                            ColumnLayout{
                                Layout.preferredWidth:Math.min(295,scroll.width*0.35);spacing:11
                                Cap{text:"МАКЕТ LCD"}
                                RowLayout{
                                    Layout.fillWidth:true
                                    Repeater{
                                        model:[3,8]
                                        Btn{
                                            Layout.fillWidth:true;text:modelData===3?"Три":"Сетка 4 × 2";chosen:cfg.count===modelData
                                            onClicked:change("count",modelData)
                                        }
                                    }
                                }
                                RowLayout{
                                    Swatch{rgb:cfg.bg;onClicked:picker.choose(cfg.bg,function(v){change("bg",v);change("img","")})}
                                    Btn{Layout.fillWidth:true;text:cfg.img?"Сменить фон":"Фон из файла";onClicked:bgDialog.open()}
                                    Btn{visible:cfg.img!=="";text:"×";onClicked:change("img","")}
                                }
                                Note{text:"Яркость виджетов"}
                                Level{from:10;value:cfg.light;onEdited:n=>change("light",n)}
                            }
                        }
                        Rule{}
                        Cap{text:"ДАТЧИКИ И ЦВЕТА"}
                        GridLayout{
                            Layout.fillWidth:true;columns:width>730?3:2;columnSpacing:14;rowSpacing:10
                            Repeater{
                                model:cfg.count
                                RowLayout{
                                    Layout.fillWidth:true;Layout.preferredWidth:230;spacing:7
                                    Txt{text:index+1;color:sub;font.pixelSize:13}
                                    Pick{Layout.fillWidth:true;Layout.minimumWidth:140;model:labels;currentIndex:cfg.ids[index];onActivated:n=>swap("ids",index,n)}
                                    Swatch{rgb:cfg.colors[index];onClicked:{let i=index;picker.choose(cfg.colors[i],function(v){swap("colors",i,v)})}}
                                }
                            }
                        }
                        Note{text:busyMode?"Останови монитор, чтобы отправить макет.":"Предпросмотр схематичный. Цвет меняется нажатием на образец."}
                    }
                    Panel{
                        visible:tab===1
                        RowLayout{
                            Layout.fillWidth:true
                            Txt{text:"Подсветка";font.pixelSize:22;font.bold:true;Layout.fillWidth:true}
                            Btn{text:"Все вместе";chosen:cfg.sync;onClicked:change("sync",true)}
                            Btn{text:"По зонам";chosen:!cfg.sync;onClicked:change("sync",false)}
                            Btn{text:"Применить";high:true;onClicked:light()}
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
                                Cap{text:"ЭФФЕКТ"}
                                Pick{Layout.fillWidth:true;model:effects;currentIndex:selected.mode;onActivated:n=>changeZ("mode",n)}
                            }
                            ColumnLayout{
                                Layout.fillWidth:true;visible:[3,5,6].includes(selected.mode)
                                Cap{text:"ПАЛИТРА"}
                                Pick{Layout.fillWidth:true;model:presetNames.concat(["Свои цвета"]);currentIndex:selected.pal;onActivated:n=>changeZ("pal",n)}
                            }
                            ColumnLayout{
                                visible:[0,2,4].includes(selected.mode)||([3,5,6].includes(selected.mode)&&selected.pal===8)
                                Cap{text:"ЦВЕТ"}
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
                                Layout.fillWidth:true;Cap{text:"ЯРКОСТЬ"}
                                Level{value:selected.level;onEdited:n=>changeZ("level",n)}
                            }
                            ColumnLayout{
                                visible:selected.mode>0;Cap{text:"СКОРОСТЬ"}
                                Pick{implicitWidth:166;model:["Медленно","Средне","Быстро"];currentIndex:selected.speed-1;onActivated:n=>changeZ("speed",n+1)}
                            }
                            ColumnLayout{
                                visible:[1,3,6].includes(selected.mode);Cap{text:"НАПРАВЛЕНИЕ"}
                                Pick{implicitWidth:155;model:["Обратное","Прямое"];currentIndex:selected.dir;onActivated:n=>changeZ("dir",n)}
                            }
                        }
                        Note{text:cfg.sync?"Все три полосы следуют за подсветкой вентиляторов.":"Выбери зону для редактирования. Кнопка «Применить» отправит настройки всех четырёх зон."}
                    }
                    Panel{
                        visible:tab===1
                        RowLayout{
                            Layout.fillWidth:true
                            Txt{text:"OpenRGB";font.pixelSize:19;font.bold:true;Layout.fillWidth:true}
                            Cap{text:sdk?"SDK АКТИВЕН":"SDK"}
                            Btn{text:sdk?"Пауза":"Включить";onClicked:command(sdk?"manual":"sdk "+cfg.sdkLevel)}
                        }
                        Note{text:"В OpenRGB подключись как клиент к 127.0.0.1 на порту 6743. EX6 появится как устройство с четырьмя зонами. Ручная отправка приостанавливает синхронизацию."}
                        RowLayout{Layout.fillWidth:true;Txt{text:"Яркость SDK"}Level{value:cfg.sdkLevel;onEdited:n=>{change("sdkLevel",n);if(sdk)command("sdk "+n)}}}
                    }
                    Panel{
                        visible:tab===2
                        RowLayout{
                            Layout.fillWidth:true
                            ColumnLayout{
                                Layout.fillWidth:true
                                Cap{text:"NEXLINQ HUB V3    /    ПОРТ 1"}
                                Txt{text:"Кривая вентиляторов";font.pixelSize:21;font.bold:true}
                            }
                            Item{Layout.fillWidth:true}
                            Btn{text:"Отправить кривую";high:true;enabled:hub.running&&rpm!=="—"&&rpm!=="-";onClicked:confirm.open()}
                        }
                        RowLayout{
                            Layout.fillWidth:true;spacing:14
                            ColumnLayout{
                                Layout.fillWidth:true
                                Cap{text:"ИСТОЧНИК"}
                                Pick{Layout.fillWidth:true;model:inputs;currentIndex:cfg.src;onActivated:n=>change("src",n)}
                            }
                            ColumnLayout{
                                Layout.fillWidth:true;enabled:cfg.src!==3
                                Cap{text:"РЕЖИМ"}
                                Pick{Layout.fillWidth:true;model:fanModes;currentIndex:cfg.mode;onActivated:n=>{change("mode",n);if(n<3)change("curve",curves[n].slice())}}
                            }
                            ColumnLayout{
                                Cap{text:"СЕЙЧАС"}
                                Txt{text:upstream+"   /   "+(pwm==="—"?"—":pwm+"%");Layout.preferredHeight:40}
                            }
                        }
                        Rectangle{
                            visible:cfg.src!==3;Layout.fillWidth:true;implicitHeight:240;radius:8;color:"#10191e"
                            Canvas{
                                id:graph;anchors.fill:parent
                                property var points:cfg.curve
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
                                    let a=points;c.beginPath();c.moveTo(X(a[0]),Y(a[1]))
                                    for(let i=2;i<10;i+=2)c.lineTo(X(a[i]),Y(a[i+1]))
                                    c.lineWidth=3;c.strokeStyle="#24d6c1";c.stroke();c.lineTo(X(100),Y(0));c.lineTo(X(0),Y(0));c.closePath();c.fillStyle="#163a3b";c.globalAlpha=0.56;c.fill();c.globalAlpha=1
                                    for(let i=0;i<10;i+=2){c.beginPath();c.arc(X(a[i]),Y(a[i+1]),5,0,Math.PI*2);c.fillStyle=i>=6?"#ffaa6c":"#eaffff";c.fill()}
                                }
                            }
                        }
                        GridLayout{
                            visible:cfg.src!==3;Layout.fillWidth:true;columns:width>695?5:3
                            Repeater{
                                model:5
                                ColumnLayout{
                                    Layout.fillWidth:true
                                    Cap{text:"ТОЧКА  "+(index+1)}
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
                                        from:index===0?20:cfg.curve[index*2-1]
                                        to:index===4?100:cfg.curve[index*2+3]
                                        value:cfg.curve[index*2+1]
                                        textFromValue:function(v){return v+" %"}
                                        valueFromText:function(t){return parseInt(t)}
                                        onValueModified:swap("curve",index*2+1,value)
                                    }
                                }
                            }
                        }
                        Note{text:!hub.running?"Сначала подключи хаб в боковой панели. Кривая управляет только портом хаба.":cfg.src===3?"Подключи провод PWM от материнской платы к хабу. Управление перейдёт плате.":"Хаб получает температуры во время сеанса. В режиме «Свой» доступны три точки. С 90 °C задано 100% PWM."}
                    }
                    Panel{
                        visible:tab===3
                        Txt{text:"Запуск и окно";font.pixelSize:21;font.bold:true}
                        Repeater{
                            model:["Запускать при входе в KDE","Значок в системном трее","Запускать со скрытым окном","Закрывать окно в трей","Сворачивать в трей"]
                            RowLayout{
                                property string key:["auto","tray","hide","keep","mini"][index]
                                Layout.fillWidth:true;enabled:index<2||opts.tray;opacity:enabled?1:0.45
                                Txt{text:modelData;Layout.fillWidth:true}
                                Switch{
                                    id:toggle;checked:opts[parent.key];onClicked:option(parent.key,checked)
                                    indicator:Rectangle{
                                        x:toggle.leftPadding;y:(toggle.height-height)/2;implicitWidth:48;implicitHeight:25;radius:13
                                        color:toggle.checked?accent:"#394956"
                                        Rectangle{
                                            width:19;height:19;radius:10;x:toggle.checked?26:3;y:3
                                            color:toggle.checked?"#073736":"#e6f0f3"
                                        }
                                    }
                                }
                            }
                        }
                        Note{text:!opts.tray?"Закрытие окна завершит работу EX6.":desktop.trayReady?"Для полной остановки выбери «Завершить EX6» в меню значка.":"Трей пока недоступен. Окно останется доступным."}
                    }
                    Panel{
                        visible:tab===3
                        Cap{text:"ПРИ ЗАПУСКЕ EX6"}
                        GridLayout{
                            Layout.fillWidth:true;columns:2;columnSpacing:25;rowSpacing:10
                            Txt{text:"Задержка, с";Layout.fillWidth:true}
                            SpinBox{Layout.fillWidth:true;from:0;to:60;value:opts.delay;onValueModified:option("delay",value)}
                            Txt{text:"Экран"}
                            Pick{Layout.fillWidth:true;model:["Не менять","Виджеты профиля","Третий монитор"];currentIndex:opts.display;onActivated:n=>option("display",n)}
                            Txt{text:"Хаб"}
                            Pick{Layout.fillWidth:true;model:["Не подключать","Только сеанс хаба","Подсветка профиля","Мост OpenRGB"];currentIndex:opts.hub;onActivated:n=>option("hub",n)}
                        }
                        Note{text:"При запуске используется последний сохранённый профиль. Кривая PWM отправляется только вручную. После задержки EX6 ждёт устройства до 30 секунд."}
                        Rule{}
                        RowLayout{
                            Note{text:"Настройки окна сохраняются сразу. Для возврата LCD при выходе дождись завершения EX6."}
                            Btn{text:"Завершить EX6";onClicked:endSession()}
                        }
                    }
                }
            }
        }
        Rule{}
        RowLayout{
            Layout.fillWidth:true;Layout.leftMargin:18;Layout.rightMargin:18;Layout.preferredHeight:66;spacing:10
            Pick{model:names;currentIndex:slot;implicitWidth:158;onActivated:n=>loadSlot(n)}
            Btn{text:"Сохранить профиль";onClicked:save()}
            Txt{text:win.status;Layout.fillWidth:true;Layout.minimumWidth:80;wrapMode:Text.Wrap;maximumLineCount:2;color:sub;font.pixelSize:13}
            Cap{text:"0.6.0"}
        }
    }
    Dialog{
        id:confirm;modal:true;anchors.centerIn:parent;width:480;title:"Изменить охлаждение Hub V3?"
        contentItem:Txt{
            wrapMode:Text.WordWrap;elide:Text.ElideNone
            text:inputs[cfg.src]+"  /  "+(cfg.src===3?"Проверь подключение кабеля PWM.":fanModes[cfg.mode]+". Оставь сеанс хаба открытым для передачи температур.")+"\n\nНовая команда для прошивки V1.00.01. Проверь обороты после записи. Реакция хаба при потере связи не проверена."
        }
        footer:DialogButtonBox{
            Btn{text:"Отмена";DialogButtonBox.buttonRole:DialogButtonBox.RejectRole}
            Btn{text:"Отправить";high:true;DialogButtonBox.buttonRole:DialogButtonBox.AcceptRole}
        }
        onAccepted:if(hub.running&&rpm!=="—"&&rpm!=="-")hub.send("fan "+cfg.src+" "+cfg.mode+" "+cfg.curve.join(" "))
    }
}
