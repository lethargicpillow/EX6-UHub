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
        record("Запуск · "+name);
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
class Desktop : public QObject{
    Q_OBJECT
    QSettings prefs;
    Q_PROPERTY(bool trayReady READ trayReady NOTIFY trayChanged)
    QMenu menu;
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
            menu.addAction(label,this,[this,op]{emit action(op);});
        };
        add("Открыть EX6 Max","show");menu.addSeparator();
        add("Третий монитор","monitor");
        add("Виджеты","widgets");
        add("Применить подсветку","lighting");
        add("Настройки","settings");
        menu.addSeparator();add("Завершить EX6","quit");
        connect(&tray,&QSystemTrayIcon::activated,this,[this](auto reason){
            if(reason==QSystemTrayIcon::Trigger||reason==QSystemTrayIcon::DoubleClick)emit action("show");
        });
        connect(&tick,&QTimer::timeout,this,[this]{check();});
        if(!preview)tick.start(1200);
    }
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
    if(geteuid()==0){qWarning("Запусти без sudo");return 1;}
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
    Worker watch("watch"),hub("hub"),lcd("lcd"),monitor("monitor");
    QQmlApplicationEngine engine;
    auto c=engine.rootContext();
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
