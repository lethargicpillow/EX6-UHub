// The GUI owns each worker. Only the Rust processes access the controller.
#include <QApplication>
#include <QSystemTrayIcon>
#include <QMenu>
#include <QSaveFile>
#include <csignal>
static volatile std::sig_atomic_t quitting;
static void handleExit(int){quitting=1;}
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickWindow>
#include <QProcess>
#include <QFile>
#include <QDir>
#include <QDateTime>
#include <QLockFile>
#include <QDesktopServices>
#include <QSettings>
#include <QStandardPaths>
#include <QTimer>
#include <QImage>
#include <unistd.h>
static QString base,logPath;
static bool preview;
static void record(const QString &s){
    if(preview) return;
    QFile f(logPath);
    if(f.size()>4*1024*1024){QFile::remove(logPath+".1");f.rename(logPath+".1");f.setFileName(logPath);}
    if(f.open(QIODevice::WriteOnly|QIODevice::Append)) f.write((QDateTime::currentDateTime().toString(Qt::ISODate)+" "+s+"\n").toUtf8());
}
class Worker : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool running READ running NOTIFY runningChanged)
    QProcess p;
    QString name;
    QByteArray buf;
    void read(bool end=false){
        buf+=p.readAllStandardOutput();
        buf.replace('\r','\n');
        if(end||buf.size()>16384)buf+='\n';
        int i;
        while((i=buf.indexOf('\n'))>=0){
            auto s=QString::fromUtf8(buf.left(i)).trimmed();
            buf.remove(0,i+1);
            if(s.isEmpty()) continue;
            if(name!="watch"&&!s.startsWith("CPU ")&&!s.startsWith("HUB ")&&!s.startsWith("RATE "))record(name+" · "+s);
            emit line(s);
        }
    }
public:
    explicit Worker(QString n):name(n){
        p.setProcessChannelMode(QProcess::MergedChannels);
        connect(&p,&QProcess::readyReadStandardOutput,this,[this]{read();});
        connect(&p,&QProcess::stateChanged,this,[this]{emit runningChanged();});
        connect(&p,&QProcess::finished,this,[this](int code,QProcess::ExitStatus how){
            read(true);
            emit done(how==QProcess::NormalExit&&code==0);
        });
        connect(&p,&QProcess::errorOccurred,this,[this](QProcess::ProcessError e){
            if(e==QProcess::FailedToStart){emit line("ERROR "+p.errorString()); emit done(false);}
        });
    }
    bool running()const{return p.state()!=QProcess::NotRunning;}
    Q_INVOKABLE void start(QStringList args){
        if(running()||preview)return;
        buf.clear();
        record("Starting · "+name);
        p.start(base+(name=="monitor"?"/ex6-monitor":"/ex6"),args);
    }
    Q_INVOKABLE void send(QString s){if(running())p.write((s+"\n").toUtf8());}
    Q_INVOKABLE void stop(){
        if(!running()||!p.isWritable())return;
        if(name=="monitor"||name=="hub"){send("quit"); p.closeWriteChannel();}
        else p.terminate();
    }
    ~Worker(){
        if(!running())return;
        stop();
        if(!p.waitForFinished(name=="monitor"?49000:2500)){p.terminate();p.waitForFinished(3000);}
    }
signals:
    void runningChanged();
    void line(QString s);
    void done(bool ok);
};
#include <QNetworkAccessManager>
#include <QNetworkRequest>
#include <QNetworkReply>
#include <QNetworkProxy>
#include <QJsonDocument>
#include <QJsonArray>
#include <QJsonObject>
#include <QRegularExpression>
#include <functional>

// Opt-in, loopback only. No recurring writes, login, config editing or raw hwmon access.
class Cooler:public QObject{
    Q_OBJECT
    QNetworkAccessManager net;
    QPointer<QNetworkReply> inFlight;
    QByteArray bearer;
    QJsonArray channels,profiles;
    QHash<QString,QString> temps;
    bool enabled=false;
    static QString key(QString uid,QString name){return uid+"/"+name;}
    static bool valid(QString id){
        static const QRegularExpression safe("^[a-zA-Z0-9_-]{1,128}$");
        return safe.match(id).hasMatch();
    }
    void request(QString path,std::function<void(QJsonObject)> next,QByteArray payload={}){
        if(!enabled||inFlight)return;
        QNetworkRequest req(QUrl("http://127.0.0.1:11987"+path));
        req.setAttribute(QNetworkRequest::RedirectPolicyAttribute,QNetworkRequest::ManualRedirectPolicy);
        req.setAttribute(QNetworkRequest::CookieLoadControlAttribute,QNetworkRequest::Manual);
        req.setAttribute(QNetworkRequest::CookieSaveControlAttribute,QNetworkRequest::Manual);
        req.setTransferTimeout(4500);
        if(!bearer.isEmpty())req.setRawHeader("Authorization","Bearer "+bearer);
        if(!payload.isEmpty())req.setHeader(QNetworkRequest::ContentTypeHeader,"application/json");
        auto r=payload.isEmpty()?net.get(req):net.put(req,payload);
        inFlight=r;
        connect(r,&QNetworkReply::finished,this,[this,r,next,path]{
            r->deleteLater();
            if(!enabled||inFlight!=r)return;
            inFlight=nullptr;
            int code=r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            if(r->error()!=QNetworkReply::NoError||code<200||code>=300){
                emit error(code==401||code==403?"CoolerControl denied access. Check the token and permissions.":
                           code?"CoolerControl HTTP "+QString::number(code):"CoolerControl unavailable at 127.0.0.1:11987");
                return;
            }
            next(QJsonDocument::fromJson(r->readAll()).object());
        });
    }
    void devices(QJsonObject data){
        for(auto entry:data["devices"].toArray()){
            auto d=entry.toObject();
            auto id=d["uid"].toString(), name=d["name"].toString();
            if(!valid(id))continue;
            auto info=d["info"].toObject();
            auto sensors=info["temps"].toObject();
            for(auto t:sensors.keys()){
                auto label=sensors[t].toObject()["label"].toString();
                temps[key(id,t)]=name+" / "+(label.isEmpty()?t:label);
            }
            auto cs=info["channels"].toObject();
            for(auto c:cs.keys()){
                auto ch=cs[c].toObject();
                auto speed=ch["speed_options"].toObject();
                if(!valid(c)||!speed["fixed_enabled"].toBool())continue;
                auto label=ch["label"].toString();
                channels.append(QJsonObject{{"key",key(id,c)},{"uid",id},{"device",name},{"channel",c},
                  {"name",label.isEmpty()?c:label},{"board",name.contains("nct6798",Qt::CaseInsensitive)}});
            }
        }
        request("/profiles",[this](QJsonObject data){
            for(auto row:data["profiles"].toArray()){
                auto p=row.toObject(), t=p["temp_source"].toObject();
                auto src=key(t["device_uid"].toString(),t["temp_name"].toString());
                if(p["p_type"].toString()!="Graph"||!temps.contains(src)||!valid(p["uid"].toString())||p["speed_profile"].toArray().size()<2)continue;
                profiles.append(QJsonObject{{"uid",p["uid"]},{"name",p["name"]},{"source",src},{"sensor",temps[src]},{"points",p["speed_profile"]}});
            }
            emit ready(channels.toVariantList(),profiles.toVariantList());
        });
    }
public:
    Cooler(){net.setProxy(QNetworkProxy::NoProxy);}
    Q_INVOKABLE void release(){
        enabled=false;
        bearer.fill(0);bearer.clear();
        channels={};profiles={};temps.clear();
        if(inFlight){inFlight->abort();inFlight=nullptr;}
    }
    Q_INVOKABLE void discover(QString token){
        if(preview)return;
        release();
        token=token.trimmed();
        if(token.contains('\r')||token.contains('\n')){emit error("Invalid token");return;}
        enabled=true;bearer=token.toUtf8();
        request("/devices",[this](QJsonObject obj){devices(obj);});
    }
    Q_INVOKABLE void assign(int i,int p){
        if(!enabled||inFlight||i<0||i>=channels.size()||p<0||p>=profiles.size()){emit error("Reconnect CoolerControl first");return;}
        auto c=channels.at(i).toObject();
        auto body=QJsonDocument(QJsonObject{{"profile_uid",profiles.at(p).toObject()["uid"]}}).toJson(QJsonDocument::Compact);
        request("/devices/"+c["uid"].toString()+"/settings/"+c["channel"].toString()+"/profile",
          [this](QJsonObject){emit applied();},body);
    }
signals:
    void ready(QVariantList channels,QVariantList profiles);
    void error(QString s);
    void applied();
};

class Desktop : public QObject{
    Q_OBJECT
    QSettings prefs;
    Q_PROPERTY(bool trayReady READ trayReady NOTIFY trayChanged)
    QMenu menu;
    QAction *lightingAction=nullptr;
    QSystemTrayIcon tray;
    QTimer tick;
    bool available=false,wanted=false;
    QString marker;
    QString autopath() const {
        return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)+"/autostart/phanteks-ex6.desktop";
    }
    void check(){
        bool was=available;
        available=wanted&&QSystemTrayIcon::isSystemTrayAvailable();
        if(available!=tray.isVisible())tray.setVisible(available);
        if(available!=was)emit trayChanged();
        if(QFile::remove(marker))emit action("show");
    }
public:
    Desktop(QString flag):marker(flag){
        tray.setIcon(QGuiApplication::windowIcon());
        tray.setToolTip("EX6 Max");
        tray.setContextMenu(&menu);
        auto add=[this](QString label,QString op){
            auto act=menu.addAction(label,this,[this,op]{emit action(op);});if(op=="lighting")lightingAction=act;
        };
        add("Open EX6 Max","show");menu.addSeparator();
        add("Third monitor","monitor");
        add("Widgets","widgets");
        add("Apply lighting","lighting");
        add("Settings","settings");
        menu.addSeparator();add("Quit EX6","quit");
        connect(&tray,&QSystemTrayIcon::activated,this,[this](auto reason){
            if(reason==QSystemTrayIcon::Trigger||reason==QSystemTrayIcon::DoubleClick)emit action("show");
        });
        connect(&tick,&QTimer::timeout,this,[this]{check();});
        if(!preview)tick.start(1200);
    }
    Q_INVOKABLE void externalLighting(bool external){lightingAction->setVisible(!external);}
    Q_INVOKABLE void coolerUI(){if(!preview)QDesktopServices::openUrl(QUrl("http://127.0.0.1:11987/"));}
    Q_INVOKABLE QString fanNames(){return prefs.value("fanNames").toString();}
    Q_INVOKABLE void renameFans(QString v){if(!preview){prefs.setValue("fanNames",v);prefs.sync();}}
    bool trayReady() const{return available;}
    Q_INVOKABLE void setTray(bool b){if(!preview){wanted=b;check();}}
    Q_INVOKABLE void hint(QString s){tray.setToolTip(s);}
    Q_INVOKABLE bool automatic(){return QFile::exists(autopath());}
    Q_INVOKABLE QString options(){return prefs.value("behaviour").toString();}
    Q_INVOKABLE bool configure(QString json,bool automatic){
        if(preview)return false;
        QString path=autopath();
        if(automatic){
            QString exe=qEnvironmentVariable("EX6_LAUNCHER",qEnvironmentVariable("EX6_APPIMAGE",QCoreApplication::applicationFilePath()));
            if(!QFileInfo(exe).isExecutable()||exe.contains('\n')||exe.contains('"')||exe.contains('\r'))return false;
            exe.replace("%","%%").replace("\\","\\\\\\\\").replace("$","\\\\$").replace("`","\\\\`");
            QDir().mkpath(QFileInfo(path).absolutePath());
            QSaveFile out(path);
            QString data="[Desktop Entry]\nType=Application\nName=EX6 Max\nExec=\""+exe+"\" --autostart\nTerminal=false\nX-KDE-autostart-after=panel\n";
            if(!out.open(QIODevice::WriteOnly)||out.write(data.toUtf8())!=data.toUtf8().size()||!out.commit())return false;
        }else if(QFile::exists(path)&&!QFile::remove(path))return false;
        prefs.setValue("behaviour",json);
        prefs.sync();return prefs.status()==QSettings::NoError;
    }
signals:
    void trayChanged();
    void action(QString op);
public:

    Q_INVOKABLE QString load(){return prefs.value("profiles6").toString();}
    Q_INVOKABLE bool save(QString json){
        if(preview)return false;
        prefs.setValue("profiles6",json);
        prefs.sync();return prefs.status()==QSettings::NoError;
    }
    Q_INVOKABLE void log(){QDesktopServices::openUrl(QUrl::fromLocalFile(logPath));}
    Q_INVOKABLE bool displays(){return !preview&&QProcess::startDetached("systemsettings",{"kcm_kscreen"});}
    Q_INVOKABLE QString path(QUrl url){return url.toLocalFile();}
    Q_INVOKABLE QUrl url(QString path){return path.isEmpty()?QUrl():QUrl::fromLocalFile(path);}
};
static QString hwName(QString file,QString key){
    QFile f(file);
    if(f.open(QIODevice::ReadOnly)){
        for(auto line:f.readAll().split('\n'))if(line.startsWith(key.toUtf8()))return QString::fromUtf8(line).section(':',1).simplified().remove("NVIDIA GeForce ").remove("Intel(R) Core(TM) ").remove("14th Gen ");
    }
    return {};
}
int main(int argc,char **argv){
    if(geteuid()==0){qWarning("Run without sudo");return 1;}
    QApplication app(argc,argv);
    if(qEnvironmentVariableIsSet("EX6_APPIMAGE")){
        for(auto key:{"LD_LIBRARY_PATH","QT_PLUGIN_PATH","QML_IMPORT_PATH","QML2_IMPORT_PATH","QT_QPA_PLATFORMTHEME","QT_QUICK_CONTROLS_STYLE"})qunsetenv(key);
    }
    app.setOrganizationName("phanteks-ex6");
    app.setApplicationName("ex6-ui");
    app.setDesktopFileName("phanteks-ex6");
    auto args=app.arguments();
    preview=args.value(1)=="--shot"&&args.size()>=4;
    base=app.applicationDirPath();
    QLockFile lock(QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation)+"/phanteks-ex6.lock");
    QString marker=QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation)+"/phanteks-ex6.show";
    if(!preview&&!lock.tryLock(0)){
        if(!args.contains("--autostart"))QFile(marker).open(QIODevice::WriteOnly);
        return 0;
    }
    if(!preview)QFile::remove(marker);
    app.setWindowIcon(QIcon(base+"/ui/ex6.png"));
    app.setQuitOnLastWindowClosed(false);
    logPath=QStandardPaths::writableLocation(QStandardPaths::StateLocation)+"/ex6.log";
    auto state=qEnvironmentVariable("XDG_STATE_HOME",QDir::homePath()+"/.local/state")+"/phanteks-ex6";
    logPath=state+"/ex6.log";
    if(!preview)QDir().mkpath(state);
    Desktop desk(marker);
    Cooler cooler;
    Worker watch("watch"),hub("hub"),lcd("lcd"),monitor("monitor");
    QQmlApplicationEngine engine;
    auto c=engine.rootContext();
    c->setContextProperty("cooler",&cooler);
    c->setContextProperty("desktop",&desk);
    c->setContextProperty("telemetry",&watch);
    c->setContextProperty("hub",&hub);
    c->setContextProperty("lcd",&lcd);
    c->setContextProperty("monitor",&monitor);
    c->setContextProperty("shot",preview);
    c->setContextProperty("cpuName",hwName("/proc/cpuinfo","model name"));
    auto nv=QDir("/proc/driver/nvidia/gpus").entryList(QDir::Dirs|QDir::NoDotAndDotDot);
    c->setContextProperty("gpuName",nv.isEmpty()?QString():hwName("/proc/driver/nvidia/gpus/"+nv.first()+"/information","Model"));
    engine.load(QUrl::fromLocalFile(base+"/ui/Main.qml"));
    if(engine.rootObjects().isEmpty())return 2;
    auto window=qobject_cast<QQuickWindow*>(engine.rootObjects().first());
    if(preview){
        window->setProperty("tab",args[3].toInt());
        if(args.size()>5)window->resize(args[4].toInt(),args[5].toInt());
        QTimer::singleShot(650,&app,[&]{app.exit(window->grabWindow().save(args[2])?0:3);});
    }
    QTimer terminate;
    std::signal(SIGINT,handleExit);
    std::signal(SIGTERM,handleExit);
    QObject::connect(&terminate,&QTimer::timeout,&app,[&]{if(quitting){quitting=0;emit desk.action("quit");}});
    terminate.start(500);
    return app.exec();
}
#include "main.moc"
