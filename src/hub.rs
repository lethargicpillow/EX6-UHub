//! EX6 Max V3 session. State 1 opens, state 0 polls, state 2 releases.
//! Only the explicit fan command may change PWM. Each 0x65 report configures only one lighting zone.
use crate::{hid, lighting, sensors::Sensors};
use std::{
    fs::File,
    io::{self, BufRead, Read, Write},
    sync::{
        atomic::{AtomicBool, Ordering},
        mpsc,
    },
    thread,
    time::{Duration, Instant},
};
static STOP: AtomicBool = AtomicBool::new(false);
extern "C" fn interrupted(_: i32) {
    STOP.store(true, Ordering::Relaxed)
}
fn ping(state: u8, cpu: u8, gpu: u8) -> [u8; 64] {
    let mut b = [0; 64];
    b[..8].copy_from_slice(&[1, 0xcc, state, 0, 0, 6, cpu.min(100), gpu.min(100)]);
    // The stock profile defaults to CPU temperature for four color sources.
    b[8..12].fill(cpu.min(100));
    b
}
fn reply(b: &[u8]) -> Option<(bool, u16, u8)> {
    if b.len() < 10 || b[..2] != [1, 0xcc] {
        return None;
    }
    Some((b[6] & 64 != 0, u16::from_be_bytes([b[7], b[8]]), b[9]))
}
fn put(f: &mut File, b: &[u8; 64]) -> io::Result<()> {
    if f.write(b)? != 64 {
        return Err(io::Error::other("Short Hub V3 write"));
    }
    Ok(())
}
struct Session {
    file: File,
    cpu: u8,
    gpu: u8,
}
impl Drop for Session {
    fn drop(&mut self) {
        let _ = put(&mut self.file, &ping(2, self.cpu, self.gpu));
    }
}
impl Session {
    fn apply(&mut self, frames: &[[u8; 64]]) -> io::Result<()> {
        for f in frames {
            if f[..6] != [1, 0x65, 0, 0, 0, 39] || f[6] & 0x3f > 3 {
                return Err(io::Error::other("Invalid zone"));
            }
            put(&mut self.file, f)?;
            thread::sleep(Duration::from_millis(20));
        }
        println!("Подсветка отправлена · зон {} · сеанс открыт", frames.len());
        Ok(())
    }
    fn drain(&mut self) -> io::Result<Option<(bool, u16, u8)>> {
        let mut last = None;
        for _ in 0..32 {
            let mut b = [0; 64];
            match self.file.read(&mut b) {
                Ok(0) => return Err(io::Error::other("Hub V3 disconnected")),
                Ok(n) => {
                    if let Some(v) = reply(&b[..n]) {
                        last = Some(v)
                    }
                }
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => break,
                Err(e) => return Err(e),
            }
        }
        Ok(last)
    }
}
pub fn run(
    nodes: &[hid::Node],
    initial: &[[u8; 64]],
    interactive: bool,
    sdk: Option<u8>,
) -> io::Result<()> {
    unsafe extern "C" {
        fn signal(signum: i32, handler: extern "C" fn(i32)) -> usize;
    }
    // SAFETY: Linux signal callback only performs a lock-free atomic store.
    unsafe {
        signal(2, interrupted);
        signal(15, interrupted);
    }
    let mut sensors = Sensors::new()?;
    let s = sensors.sample()?;
    let mut file = hid::checked_file(nodes, crate::protocol::Device::Hub)?;
    put(&mut file, &ping(1, s.cpu, s.gpu))?;
    let mut hub = Session {
        file,
        cpu: s.cpu,
        gpu: s.gpu,
    };
    thread::sleep(Duration::from_millis(50));
    let name = hid::product(&mut hub.file, crate::protocol::Device::Hub)?;
    if !name
        .split_whitespace()
        .any(|v| v.eq_ignore_ascii_case("NexLinqHUBV3"))
    {
        return Err(io::Error::other("Unexpected hub model"));
    }
    println!("Hub V3 · {name}");
    thread::sleep(Duration::from_millis(200));
    let mut bridge = if let Some(bright) = sdk {
        Some((crate::openrgb::Bridge::start()?, bright))
    } else {
        if !initial.is_empty() {
            hub.apply(initial)?;
        }
        None
    };
    let mut enabled = bridge.is_some();
    let mut previous = [None; 4];
    let mut first_color = true;
    let (tx, rx) = mpsc::channel::<String>();
    let sender = tx.clone();
    if interactive && (sdk.is_none() || std::env::var_os("EX6_GUI").is_some()) {
        thread::spawn(move || {
            for l in io::stdin().lock().lines().map_while(Result::ok) {
                if sender.send(l).is_err() {
                    return;
                }
            }
            let _ = sender.send("quit".into());
        });
    }
    let mut next = Instant::now() + Duration::from_millis(700);
    let mut misses = 0;
    let mut first = true;
    while !STOP.load(Ordering::Relaxed) {
        if Instant::now() >= next {
            let data = sensors.sample()?;
            hub.cpu = data.cpu;
            hub.gpu = data.gpu;
            put(&mut hub.file, &ping(0, hub.cpu, hub.gpu))?;
            next = Instant::now() + Duration::from_secs(1);
            misses += 1;
            if misses == 5 {
                println!("HUB - - -");
                println!("Hub V3 · нет ответов 0xCC за 5 опросов")
            }
        }
        if let Some((board, rpm, pwm)) = hub.drain()? {
            println!("HUB {rpm} {pwm} {}", board as u8);
            if (first && sdk.is_none()) || misses >= 5 {
                println!("Hub V3 отвечает · {rpm} RPM · PWM {pwm}% · источник платы {board}");
                first = false;
            }
            misses = 0;
        }
        if let Some((ref device, brightness)) = bridge.as_ref().filter(|_| enabled) {
            let mut changed = false;
            for f in device.pending(*brightness)? {
                let i = (f[6] & 3) as usize;
                if previous[i] != Some(f) {
                    put(&mut hub.file, &f)?;
                    previous[i] = Some(f);
                    changed = true;
                    thread::sleep(Duration::from_millis(20))
                }
            }
            if changed && first_color {
                println!("OpenRGB · первый цвет отправлен на Hub V3");
                first_color = false
            }
        }
        if let Ok(line) =
            rx.recv_timeout(Duration::from_millis(if sdk.is_some() { 100 } else { 70 }))
        {
            if line == "quit" {
                break;
            }
            if let Some(curve) = line.strip_prefix("fan ") {
                match crate::fan::report(curve) {
                    Ok(packet)
                        if name.split_whitespace().last() == Some("V1.00.01")
                            && !first
                            && misses < 5 =>
                    {
                        put(&mut hub.file, &packet)?;
                        println!("Кривая отправлена · проверь обороты Hub");
                    }
                    Ok(_) => println!("Нет связи или другая прошивка · запись PWM отменена"),
                    Err(e) => println!("PWM · {e}"),
                }
                continue;
            }
            if let Some(level) = line.strip_prefix("sdk ") {
                if let Ok(n) = crate::level(level, 0) {
                    if bridge.is_none() {
                        match crate::openrgb::Bridge::start() {
                            Ok(d) => bridge = Some((d, n)),
                            Err(e) => {
                                println!("OpenRGB · {e}");
                                continue;
                            }
                        }
                    }
                    if let Some((_, ref mut b)) = bridge {
                        *b = n;
                    }
                    enabled = true;
                    previous = [None; 4];
                    first_color = true;
                    println!("SDK ON");
                }
                continue;
            }
            if line == "manual" {
                enabled = false;
                println!("SDK OFF");
                continue;
            }
            let mut parts = line.split_whitespace();
            if let (Some(zone), Some(effect), Some(level)) = (
                parts.next(),
                parts.next(),
                parts.next().and_then(|v| v.parse::<u8>().ok()),
            ) {
                match lighting::reports(zone, effect, level) {
                    Ok(v) => {
                        if enabled {
                            enabled = false;
                            println!("SDK OFF");
                        }
                        hub.apply(&v)?;
                    }
                    Err(e) => println!("LED · {e}"),
                }
            }
        }
    }
    drop(tx);
    Ok(())
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn hub_reports_and_release() {
        use std::os::{fd::OwnedFd, unix::net::UnixDatagram};
        let (a, b) = UnixDatagram::pair().unwrap();
        b.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
        let mut sess = Session {
            file: File::from(OwnedFd::from(a)),
            cpu: 40,
            gpu: 33,
        };
        let frames = lighting::reports("sync", "00ff33", 60).unwrap();
        sess.apply(&frames).unwrap();
        drop(sess);
        for expected in frames.into_iter().chain([ping(2, 40, 33)]) {
            let mut msg = [0; 64];
            assert_eq!(b.recv(&mut msg).unwrap(), 64);
            assert_eq!(msg, expected);
        }
    }
    #[test]
    fn hub_lifecycle() {
        for s in 0..=2 {
            let f = ping(s, 54, 49);
            assert_eq!(&f[..12], &[1, 204, s, 0, 0, 6, 54, 49, 54, 54, 54, 54]);
            assert_eq!(f[12..], [0; 52])
        }
        assert_eq!(
            reply(&[1, 204, 0, 0, 0, 4, 64, 3, 232, 41]),
            Some((true, 1000, 41))
        );
        assert_eq!(reply(&[1, 157, 0, 0, 0, 4, 64, 3, 232, 41]), None);
    }
}
