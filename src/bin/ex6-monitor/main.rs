//! EX6 Max LCD10-HD mode and renderer lifecycle.
#[cfg(not(all(target_os = "linux", target_arch = "x86_64")))]
compile_error!("Linux x86_64 only");
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::os::fd::AsRawFd;
use std::os::unix::fs::{FileTypeExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};
use std::{
    sync::atomic::{AtomicBool, Ordering},
    thread,
};

fn report_sizes(desc: &[u8]) -> Option<(usize, usize)> {
    let (mut size, mut count, mut id) = (0u32, 0u32, 0u32);
    let mut stack = Vec::new();
    let mut bits = [0u32; 2];
    let mut pos = 0;
    while pos < desc.len() {
        let p = desc[pos];
        pos += 1;
        if p == 0xfe {
            return None;
        }
        let n = [0, 1, 2, 4][(p & 3) as usize];
        let mut b = [0; 4];
        b[..n].copy_from_slice(desc.get(pos..pos + n)?);
        pos += n;
        let v = u32::from_le_bytes(b);
        match p & 0xfc {
            0x74 => size = v,
            0x94 => count = v,
            0x84 => id = v,
            0xa4 => stack.push((size, count, id)),
            0xb4 => (size, count, id) = stack.pop()?,
            tag @ (0x80 | 0x90) if id == 1 => {
                let slot = &mut bits[usize::from(tag == 0x90)];
                *slot = slot.checked_add(size.checked_mul(count)?)?;
            }
            _ => (),
        }
    }
    let bytes = |n: u32| {
        if n == 0 {
            0
        } else {
            n.div_ceil(8) as usize + 1
        }
    };
    Some((bytes(bits[0]), bytes(bits[1])))
}
fn dirs(p: &Path) -> Vec<PathBuf> {
    let mut v: Vec<_> = fs::read_dir(p)
        .into_iter()
        .flatten()
        .flatten()
        .map(|e| e.path())
        .collect();
    v.sort();
    v
}
fn hex(p: PathBuf) -> Option<u16> {
    u16::from_str_radix(fs::read_to_string(p).ok()?.trim(), 16).ok()
}
// Linux x86_64 ABI from linux/hidraw.h and poll.h.
#[repr(C)]
#[derive(Default)]
struct Identity {
    bus: u32,
    vid: u16,
    pid: u16,
}
#[repr(C)]
struct PollFd {
    fd: i32,
    events: i16,
    revents: i16,
}
unsafe extern "C" {
    fn ioctl(fd: i32, request: u64, ...) -> i32;
    fn flock(fd: i32, operation: i32) -> i32;
    fn poll(fds: *mut PollFd, count: usize, timeout: i32) -> i32;
}
fn write_report(file: &mut File, buf: &[u8]) -> io::Result<()> {
    // One write is one HID report. Retrying just a tail would start a new report.
    if file.write(buf)? != buf.len() {
        return Err(io::Error::other("Short HID write"));
    }
    Ok(())
}
const ROOT: &str = "/sys/bus/usb/devices";
const RAW: &str = "/sys/class/hidraw";
type Id = (u16, u16);
const LCD: Id = (0x1f3a, 0x6504);
const MON: Id = (0x33c3, 0x0e05);
const VERSION: &str = "FDT LCD10-HD V1.0.0.3";
type Result<T> = io::Result<T>;
fn err(s: impl Into<String>) -> io::Error {
    io::Error::other(s.into())
}
fn log(s: std::fmt::Arguments<'_>) {
    let _ = writeln!(io::stdout().lock(), "{s}");
}
macro_rules! info{($($a:tt)*)=>{log(format_args!($($a)*))}}
fn get(p: &Path, key: &str) -> String {
    fs::read_to_string(p.join(key))
        .unwrap_or_default()
        .trim()
        .chars()
        .filter(|c| !c.is_control())
        .take(128)
        .collect()
}
fn name(p: &Path) -> String {
    p.file_name()
        .unwrap_or_default()
        .to_string_lossy()
        .to_string()
}
fn id(p: &Path) -> Option<Id> {
    Some((hex(p.join("idVendor"))?, hex(p.join("idProduct"))?))
}
fn valid_port(s: &str) -> bool {
    let valid = |x: &str| {
        !x.is_empty()
            && x.len() <= 3
            && x.bytes().all(|b| b.is_ascii_digit())
            && x.parse::<u16>().is_ok_and(|v| v > 0)
    };
    s.len() <= 32
        && s.split_once('-')
            .is_some_and(|(b, p)| valid(b) && p.split('.').all(valid))
}
fn find(root: &Path) -> Vec<PathBuf> {
    dirs(root)
        .into_iter()
        .filter(|p| valid_port(&name(p)) && matches!(id(p), Some(LCD | MON)))
        .collect()
}
fn unique(root: &Path) -> Result<PathBuf> {
    let a = find(root);
    match &a[..] {
        [p] => Ok(p.clone()),
        [] => Err(err("Нет 1f3a:6504 или 33c3:0e05")),
        _ => Err(err(
            "Больше одного совместимого устройства. Переключение отменено.",
        )),
    }
}
#[derive(Debug)]
struct Hid {
    sys: PathBuf,
    rx: usize,
    tx: usize,
}
fn interfaces(p: &Path) -> Vec<PathBuf> {
    dirs(p)
        .into_iter()
        .filter(|i| hex(i.join("bInterfaceNumber")).is_some())
        .collect()
}
fn hids(i: &Path) -> Vec<Hid> {
    let mut out = vec![];
    if hex(i.join("bInterfaceClass")) != Some(3) {
        return out;
    }
    for h in dirs(i) {
        let Some((rx, tx)) = fs::read(h.join("report_descriptor"))
            .ok()
            .and_then(|b| report_sizes(&b))
        else {
            continue;
        };
        for sys in dirs(&h.join("hidraw")) {
            if name(&sys)
                .strip_prefix("hidraw")
                .is_some_and(|s| !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit()))
            {
                out.push(Hid { sys, rx, tx })
            }
        }
    }
    out
}
fn block_nodes(p: &Path) -> Vec<String> {
    let Ok(real) = p.canonicalize() else {
        return vec![];
    };
    dirs(Path::new("/sys/class/block"))
        .iter()
        .filter(|s| s.canonicalize().is_ok_and(|v| v.starts_with(&real)))
        .map(|s| {
            format!(
                "/dev/{} ({} секторов, ro={})",
                name(s),
                get(s, "size"),
                get(s, "ro")
            )
        })
        .collect()
}
fn describe(p: &Path) {
    let Some((v, d)) = id(p) else { return };
    info!(
        "USB {} · {v:04x}:{d:04x} · {} Мбит/с · {} · rev {}",
        name(p),
        get(p, "speed"),
        get(p, "product"),
        get(p, "bcdDevice")
    );
    for i in interfaces(p) {
        let driver = fs::read_link(i.join("driver"))
            .map(|d| name(&d))
            .unwrap_or_else(|_| "—".into());
        info!(
            " MI_{} class {}/{}/{} driver {}",
            get(&i, "bInterfaceNumber"),
            get(&i, "bInterfaceClass"),
            get(&i, "bInterfaceSubClass"),
            get(&i, "bInterfaceProtocol"),
            driver
        );
        for e in dirs(&i).into_iter().filter(|e| name(e).starts_with("ep_")) {
            info!(
                "   {} {} {} maxPacket=0x{} interval={}",
                name(&e),
                get(&e, "type"),
                get(&e, "direction"),
                get(&e, "wMaxPacketSize"),
                get(&e, "interval")
            );
        }
        for h in hids(&i) {
            info!(
                "   /dev/{} · report 1 IN/OUT {}/{}",
                name(&h.sys),
                h.rx,
                h.tx
            );
        }
    }
    for b in block_nodes(p) {
        info!(" Носитель на порту LCD · {b}")
    }
    if let Ok(real) = p.canonicalize() {
        for d in dirs(Path::new("/sys/class/drm")) {
            if d.canonicalize().is_ok_and(|v| v.starts_with(&real)) {
                info!(" DRM · {} {}", name(&d), get(&d, "status"))
            }
        }
    }
}
fn suitable(want: Id, rx: usize, tx: usize) -> bool {
    match want {
        LCD => (rx, tx) == (512, 1024),
        MON => (rx, tx) == (512, 1024),
        _ => false,
    }
}
fn select(p: &Path, want: Id) -> Result<Hid> {
    if id(p) != Some(want) {
        return Err(err("Неожиданный USB ID"));
    }
    let mut all: Vec<_> = interfaces(p)
        .into_iter()
        .filter(|i| hex(i.join("bInterfaceNumber")) == Some(1))
        .flat_map(|i| hids(&i))
        .collect();
    if all.len() != 1 || !suitable(want, all[0].rx, all[0].tx) {
        return Err(err(
            "Не найден однозначный HID MI_01 с подходящим Report ID 1",
        ));
    }
    Ok(all.remove(0))
}
struct Control {
    file: File,
    len: usize,
}
fn connect(p: &Path, want: Id) -> Result<Control> {
    let h = select(p, want)?;
    let n = name(&h.sys);
    let file = OpenOptions::new()
        .read(true)
        .write(true)
        .custom_flags(0x20800)
        .open(Path::new("/dev").join(&n))?;
    let fd = file.as_raw_fd();
    let mut ident = Identity::default();
    if !file.metadata()?.file_type().is_char_device() {
        return Err(err("Неверный тип файла"));
    }
    // HIDIOCGRAWINFO is an 8-byte write into ident. The checked fd stays open.
    if unsafe { ioctl(fd, 0x80084803, &mut ident as *mut Identity) } < 0 {
        return Err(io::Error::last_os_error());
    }
    if ident.bus != 3
        || (ident.vid, ident.pid) != want
        || id(p) != Some(want)
        || Path::new(RAW).join(n).canonicalize()? != h.sys.canonicalize()?
    {
        return Err(err("Устройство сменилось"));
    }
    if unsafe { flock(fd, 6) } < 0 {
        return Err(err("LCD занят. Останови EX6 и повтори."));
    }
    Ok(Control { file, len: h.tx })
}
fn product(data: &[u8]) -> Option<String> {
    if !data.starts_with(&[1, 0x22]) || data.get(6..9)? != [0, 0, 0] {
        return None;
    }
    let len = u16::from_be_bytes([*data.get(9)?, *data.get(10)?]) as usize;
    let s = String::from_utf8_lossy(data.get(11..11 + len)?).replace(['\0', '\u{f8f5}'], "");
    let v: Vec<_> = s.split(',').skip(3).take(3).map(str::trim).collect();
    (v.len() == 3 && v[0] == "FDT" && v[1] == "LCD10-HD" && v[2] == "V1.0.0.3").then(|| v.join(" "))
}
fn check(c: &mut Control) -> Result<()> {
    let mut req = [0u8; 1024];
    req[..2].copy_from_slice(&[1, 0x22]);
    write_report(&mut c.file, &req)?;
    let mut pollfd = PollFd {
        fd: c.file.as_raw_fd(),
        events: 1,
        revents: 0,
    };
    let end = Instant::now() + Duration::from_secs(3);
    while let Some(left) = end.checked_duration_since(Instant::now()) {
        let rc = unsafe { poll(&mut pollfd, 1, left.as_millis() as i32) };
        if rc < 0 {
            return Err(io::Error::last_os_error());
        }
        if rc == 0 || pollfd.revents & 1 == 0 {
            break;
        }
        let mut buf = [0; 512];
        let n = c.file.read(&mut buf)?;
        if n == 0 {
            break;
        }
        if product(&buf[..n]).as_deref() == Some(VERSION) {
            info!("ProductInfo OK · {VERSION}");
            return Ok(());
        }
    }
    Err(err("ProductInfo не подтвердил FDT LCD10-HD V1.0.0.3"))
}
fn packet(n: usize, to_monitor: bool) -> Result<Vec<u8>> {
    if !(12..=4096).contains(&n) {
        return Err(err("Длина отчёта вне диапазона"));
    }
    let mut data = vec![0; n];
    data[0] = 1;
    data[1] = 0x33;
    data[10] = 1;
    data[11] = u8::from(to_monitor);
    Ok(data)
}
fn switch(c: &mut Control, to_monitor: bool) -> Result<()> {
    let data = packet(c.len, to_monitor)?;
    info!("SetScreenMode({}) · {} байт", data[11], data.len());
    write_report(&mut c.file, &data)?;
    info!("HID · отчёт записан, проверяю смену USB ID");
    Ok(())
}
// Avoid exit on Ctrl+C while the USB device is being re-enumerated.
// The handler only sets an atomic. The actual work stays on the main thread.
static STOP: AtomicBool = AtomicBool::new(false);
extern "C" fn stop(_: i32) {
    STOP.store(true, Ordering::Relaxed)
}
unsafe extern "C" {
    fn signal(sig: i32, func: extern "C" fn(i32)) -> usize;
    fn geteuid() -> u32;
}
fn signals() -> Result<()> {
    for sig in [1, 2, 15] {
        if unsafe { signal(sig, stop) } == usize::MAX {
            return Err(io::Error::last_os_error());
        }
    }
    Ok(())
}
fn wait_for(p: &Path, want: Id) -> Result<()> {
    let start = Instant::now();
    let mut prev = None;
    let mut stable = None;
    while start.elapsed() < Duration::from_secs(18) {
        let current = id(p);
        if prev != Some(current) {
            info!(
                " +{} мс · USB {} · {}",
                start.elapsed().as_millis(),
                name(p),
                current
                    .map(|(v, d)| format!("{v:04x}:{d:04x}"))
                    .unwrap_or_else(|| "отключено".into())
            );
            prev = Some(current);
        }
        if current == Some(want) && select(p, want).is_ok() {
            if stable.get_or_insert_with(Instant::now).elapsed() >= Duration::from_millis(650) {
                return Ok(());
            }
        } else {
            stable = None
        }
        thread::sleep(Duration::from_millis(100))
    }
    describe(p);
    Err(err(format!(
        "На USB {} не подтверждён {:04x}:{:04x} с MI_01",
        name(p),
        want.0,
        want.1
    )))
}
type Open = fn(&Path, Id) -> Result<Control>;
fn restore(p: &Path, open: Open) -> Result<()> {
    let mut c = open(p, MON)?;
    let rc = switch(&mut c, false);
    drop(c);
    if let Err(e) = rc {
        info!("Запись возврата · {e}. Проверяю USB.")
    }
    wait_for(p, LCD)?;
    describe(p);
    let mut c = open(p, LCD)?;
    check(&mut c)?;
    info!("ВОЗВРАТ OK · LCD10-HD готов.");
    Ok(())
}
fn monitor(p: &Path, open: Open) -> Result<()> {
    let mut c = open(p, LCD)?;
    check(&mut c)?;
    info!("PHASE Переключение LCD в режим монитора…");
    if STOP.load(Ordering::Relaxed) {
        return Ok(());
    }
    if id(p) != Some(LCD) {
        return Err(err("Устройство сменилось перед запуском"));
    }
    let rc = switch(&mut c, true);
    drop(c);
    if let Err(e) = rc {
        info!("Запись переключения · {e}. Проверяю USB.")
    }
    if let Err(e) = wait_for(p, MON) {
        if id(p) == Some(LCD) {
            let mut c = open(p, LCD)?;
            check(&mut c)?;
            info!("Исходный режим на месте.");
        } else if id(p) == Some(MON) && select(p, MON).is_ok() {
            info!("Позднее появление MI_01, возвращаю панель");
            restore(p, open)?;
        }
        return Err(e);
    }
    thread::sleep(Duration::from_millis(1500));
    Ok(())
}
fn check_port(p: &Path, port: &str, want: Id) -> Result<()> {
    if !valid_port(port) || name(p) != port || id(p) != Some(want) {
        return Err(err(format!(
            "Ожидается {:04x}:{:04x} на USB {port}. Команда не отправлена.",
            want.0, want.1
        )));
    }
    Ok(())
}
use std::process::{Child, Command, Stdio};
const PARAMS: &str = "/sys/module/aic_drm_ud/parameters";
fn identity(p: &Path, want: Id) -> Result<()> {
    check_port(p, &name(p), want)?;
    if get(p, "product") != "LCD10-HD"
        || get(p, "bcdDevice") != "0200"
        || !block_nodes(p).is_empty()
    {
        return Err(err(
            "Проверь модель LCD10-HD rev 0200 и отсутствие томов USB",
        ));
    }
    Ok(())
}
fn cancelled() -> bool {
    STOP.load(Ordering::Relaxed)
}
fn pause(ms: u64) {
    thread::sleep(Duration::from_millis(ms))
}
fn ensure_module(port: &str) -> Result<()> {
    let dir = Path::new(PARAMS);
    if !dir.exists() {
        let k = get(Path::new("/proc/sys/kernel"), "osrelease");
        return Err(err(format!(
            "DRM не загружен для ядра {k}. Повтори установку EX6 с --install."
        )));
    }
    if get(dir, "ex6_port") != port || counts().is_err() {
        return Err(err("Модуль занят или загружен для другого порта"));
    }
    Ok(())
}
fn counts() -> Result<[u64; 3]> {
    let read = |key| {
        get(Path::new(PARAMS), key)
            .parse::<u64>()
            .map_err(|_| err("Счётчики DRM недоступны"))
    };
    Ok([read("submitted")?, read("payload_bytes")?, read("failed")?])
}
fn card(p: &Path) -> Option<PathBuf> {
    interfaces(p)
        .into_iter()
        .filter(|i| hex(i.join("bInterfaceNumber")) == Some(0))
        .flat_map(|i| dirs(&i.join("drm")))
        .map(|d| Path::new("/dev/dri").join(name(&d)))
        .find(|dev| {
            name(dev)
                .strip_prefix("card")
                .is_some_and(|s| s.parse::<u32>().is_ok())
                && dev.metadata().is_ok_and(|m| m.file_type().is_char_device())
                && OpenOptions::new().read(true).write(true).open(dev).is_ok()
        })
}
struct Render(Child);
impl Drop for Render {
    fn drop(&mut self) {
        if self.0.try_wait().ok().flatten().is_some() {
            return;
        }
        unsafe extern "C" {
            fn kill(pid: i32, sig: i32) -> i32;
        }
        unsafe {
            kill(self.0.id() as i32, 15);
        }
        for _ in 0..25 {
            if self.0.try_wait().ok().flatten().is_some() {
                return;
            }
            pause(100);
        }
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}
fn stream(p: &Path, base: &Path) -> Result<()> {
    if cancelled() {
        return Ok(());
    }
    identity(p, MON)?;
    info!("PHASE Ожидание карты DRM…");
    let start = Instant::now();
    let dev = loop {
        if cancelled() {
            return Ok(());
        }
        if let Some(d) = card(p) {
            break d;
        }
        if start.elapsed().as_secs() >= 12 {
            return Err(err("Нет доступа к карте DRM. Проверь журнал ядра"));
        }
        pause(200)
    };
    let mut before = counts()?;
    let initial = before;
    let mut last = Instant::now();
    let mut renderer = Render(
        Command::new(base.join("aic-render"))
            .args(["-r", "-f", "60"])
            .env_remove("DISPLAY")
            .env_remove("XAUTHORITY")
            .stdin(Stdio::null())
            .spawn()?,
    );
    info!("CARD {}", dev.display());
    while !cancelled() {
        if let Some(status) = renderer.0.try_wait()? {
            return Err(err(format!("aic-render завершился · {status}")));
        }
        if !dev.exists() || id(p) != Some(MON) {
            return Err(err("LCD отключён"));
        }
        if last.elapsed().as_secs() >= 2 {
            let now = counts()?;
            let elapsed = last.elapsed().as_secs_f64();
            let delta = |i: usize| now[i].saturating_sub(before[i]) as f64 / elapsed;
            info!(
                "RATE {:.1} {:.2} {} {}",
                delta(0),
                delta(1) / 1e6,
                now[2].saturating_sub(initial[2]),
                now[0].saturating_sub(initial[0])
            );
            before = now;
            last = Instant::now();
        }
        pause(100);
    }
    Ok(())
}
fn back(p: &Path) -> Result<()> {
    info!("PHASE Возвращаю LCD в режим виджетов…");
    identity(p, MON)?;
    restore(p, connect)?;
    info!("RESTORED");
    Ok(())
}
fn run() -> Result<()> {
    if unsafe { geteuid() } == 0 {
        return Err(err("Запусти от пользователя KDE"));
    }
    let cmd = std::env::args().nth(1).unwrap_or_default();
    if !matches!(cmd.as_str(), "session" | "restore" | "port") {
        return Err(err("ex6-monitor session | restore | port"));
    }
    let p = unique(Path::new(ROOT))?;
    let port = name(&p);
    if cmd == "port" {
        identity(&p, id(&p).ok_or_else(|| err("Нет LCD"))?)?;
        info!("{port}");
        return Ok(());
    }
    let runtime = std::env::var_os("XDG_RUNTIME_DIR").ok_or_else(|| err("Запусти в KDE"))?;
    let lock = File::create(PathBuf::from(runtime).join("ex6-drm.lock"))?;
    if unsafe { flock(lock.as_raw_fd(), 6) } < 0 {
        return Err(err("Уже есть сеанс EX6"));
    }
    if Command::new("/usr/bin/pgrep")
        .args(["-x", "aic-render"])
        .status()?
        .code()
        != Some(1)
    {
        return Err(err("Сначала останови работающий aic-render"));
    }
    signals()?;
    if cmd == "restore" {
        return back(&p);
    }
    let initial = id(&p).ok_or_else(|| err("Проверь подключение LCD"))?;
    if !matches!(initial, LCD | MON) {
        return Err(err("Сменилось устройство USB"));
    }
    identity(&p, initial)?;
    if std::env::var("XDG_SESSION_TYPE").as_deref() != Ok("wayland") {
        return Err(err("Нужен сеанс Plasma Wayland"));
    }
    thread::spawn(|| {
        let mut line = String::new();
        let _ = io::stdin().read_line(&mut line);
        stop(0)
    });
    let base = PathBuf::from(std::env::var_os("HOME").ok_or_else(|| err("Нет HOME"))?)
        .join(".local/lib/phanteks-ex6");
    info!("PHASE Проверяю aic-render и модуль DRM…");
    let hash = Command::new("/usr/bin/sha256sum")
        .arg(base.join("aic-render"))
        .output()?;
    if !hash.status.success()
        || !hash
            .stdout
            .starts_with(b"9b03bd02680bd5d11eef5b4c2f97291dcf3e12c855d5c4d801fd9b008b616357 ")
    {
        return Err(err("Для установки aic-render повтори установку EX6"));
    }
    if cancelled() {
        return Ok(());
    }
    ensure_module(&port)?;
    if cancelled() {
        return Ok(());
    }
    identity(&p, initial)?;
    if initial == LCD {
        monitor(&p, connect)?
    } else {
        let ctrl = connect(&p, MON)?;
        drop(ctrl);
        info!("PHASE Монитор уже подключён · запуск рендера…");
    }
    let result = stream(&p, &base);
    if id(&p) == Some(MON) {
        back(&p)?
    } else if id(&p) != Some(LCD) {
        return Err(err("LCD пропал. После подключения проверь режим"));
    }
    result
}
#[cfg(test)]
mod tests;
fn main() {
    if let Err(e) = run() {
        info!("ERROR {e}");
        std::process::exit(1)
    }
}
