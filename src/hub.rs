//! Hub ownership is inseparable from active cooling supervision.
use crate::{
    fan::{Curve, Feedback, Guard, State, FULL},
    hid, lighting, sensors,
};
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
    if b.len() < 10
        || b[..2] != [1, 0xcc]
        || b[6] & 15 != 0
        || b[9] > 100
        || u16::from_be_bytes([b[7], b[8]]) >= 5000
    {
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
        // Leave a full-speed curve if release is ignored. Always attempt release, even on I/O failure.
        let _ = put(&mut self.file, &FULL.packet());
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
        println!("Lighting applied to {} zone(s)", frames.len());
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

pub fn run(nodes: &[hid::Node], profile: Curve) -> io::Result<()> {
    unsafe extern "C" {
        fn signal(signum: i32, handler: extern "C" fn(i32)) -> usize;
    }
    // SAFETY: Linux signal callback only performs a lock-free atomic store.
    unsafe {
        signal(2, interrupted);
        signal(15, interrupted);
    }
    let gpu = sensors::GpuReader::spawn();
    // Identify *before* declaring software ownership.
    let mut file = hid::checked_file(nodes, crate::protocol::Device::Hub)?;
    let name = hid::product(&mut file, crate::protocol::Device::Hub)?;
    if name.split_whitespace().collect::<Vec<_>>() != ["PH", "NexLinqHUBV3", "V1.00.01"] {
        return Err(io::Error::other(
            "Unsupported Hub V3 firmware. No control session opened.",
        ));
    }
    let package = sensors::PackageReader::spawn()?;
    let cpu = package
        .read()
        .ok_or_else(|| io::Error::other("No CPU package reading. Control blocked."))?;
    let (tx, rx) = mpsc::sync_channel::<String>(16);
    thread::spawn(move || {
        for line in io::stdin().lock().lines().map_while(Result::ok) {
            if line == "quit" || tx.try_send(line).is_err() {
                break;
            }
        }
        STOP.store(true, Ordering::Relaxed);
    });
    if STOP.load(Ordering::Relaxed) {
        return Ok(());
    }
    let mut session = Session {
        file,
        cpu,
        gpu: gpu.read().map_or(0, |t| t.0),
    };
    let start = Instant::now();
    supervise(
        &mut session,
        profile,
        &rx,
        || start.elapsed().as_millis() as u64,
        || (package.read(), gpu.read().map(|s| s.0)),
    )
}
fn supervise(
    hub: &mut Session,
    profile: Curve,
    rx: &mpsc::Receiver<String>,
    clock: impl Fn() -> u64,
    sample: impl Fn() -> (Option<u8>, Option<u8>),
) -> io::Result<()> {
    let mut guard = Guard::new(profile);
    put(&mut hub.file, &ping(1, hub.cpu, hub.gpu))?;
    put(&mut hub.file, &FULL.packet())?;
    let mut written = FULL;
    let mut next = 0;
    let mut next_sample = 0;
    let mut last_ack = 0;
    let mut outstanding = false;
    let mut requested = 100;
    let mut logged = None;
    let mut retry_full = true;
    let mut sensors_ok = (true, true);
    let mut previous = 0;
    let mut next_log = 0;
    let mut wants_light: Option<Vec<[u8; 64]>> = None;
    while !STOP.load(Ordering::Relaxed) {
        let now = clock();
        if now >= next_sample {
            let (cpu, gpu) = sample();
            next_sample = now + 200;
            if now.saturating_sub(previous) > 1250 {
                guard.change(now, State::Fault)
            }
            previous = now;
            let ok = (cpu.is_some(), gpu.is_some());
            if sensors_ok != ok {
                println!("Sensors · CPU available {} · GPU available {}", ok.0, ok.1);
                sensors_ok = ok;
            }
            hub.cpu = cpu.unwrap_or(100);
            hub.gpu = gpu.unwrap_or(0);
            guard.thermal(now, cpu, gpu);
        }
        if now - last_ack >= 2000 {
            return Err(io::Error::other(
                "Hub telemetry timeout. Verify motherboard fan control immediately.",
            ));
        }
        // Never credit a queued response from a previous curve to the new one.
        if written != guard.active() {
            written = guard.active();
            retry_full = written == FULL;
            put(&mut hub.file, &written.packet())?;
            outstanding = false;
            next = now;
        }
        if logged != Some(guard.state) {
            logged = Some(guard.state);
            println!("GUARD {:?} {} {}", guard.state, hub.cpu, hub.gpu);
        }
        if let Some((board, rpm, pwm)) = hub.drain()? {
            if outstanding {
                outstanding = false;
                last_ack = now;
                let feedback = Feedback { board, rpm, pwm };
                let old = guard.state;
                let result = guard.feedback(now, feedback, requested);
                if retry_full && written == FULL && (pwm < 98 || board) && result.is_ok() {
                    put(&mut hub.file, &FULL.packet())?;
                    retry_full = false;
                }
                println!("HUB {rpm} {pwm} {} {requested} {}", board as u8, hub.cpu);
                if old != guard.state || result.is_err() || now >= next_log {
                    println!("Cooling · {old:?} · CPU {} C · GPU {} C · target {requested}% · reported {pwm}% · {rpm} RPM · board {board}",hub.cpu,hub.gpu);
                    next_log = now + 5000
                }
                result?;
                if old != guard.state {
                    continue;
                }
            }
        }
        if now >= next {
            requested = written.target(hub.cpu, hub.gpu);
            put(&mut hub.file, &ping(0, hub.cpu, hub.gpu))?;
            outstanding = true;
            next = now + 500;
        }
        if let Some(frames) = wants_light.take() {
            if guard.state == State::Tracking {
                hub.apply(&frames)?
            }
        }
        match rx.recv_timeout(Duration::from_millis(25)) {
            Ok(line) if line == "quit" => break,
            Ok(line) if line == "full" => guard.change(now, State::Manual),
            Ok(line) if line.starts_with("fan ") => {
                if guard.state == State::Tracking {
                    guard.profile = Curve::parse(&line[4..])?;
                    next_sample = 0;
                } else {
                    println!("Curve blocked while full speed is active")
                }
            }
            Ok(line) if guard.state == State::Tracking => {
                let mut parts = line.split_whitespace();
                if let (Some(zone), Some(effect), Some(level)) = (
                    parts.next(),
                    parts.next(),
                    parts.next().and_then(|v| v.parse().ok()),
                ) {
                    match lighting::reports(zone, effect, level) {
                        Ok(v) => wants_light = Some(v),
                        Err(e) => println!("LED · {e}"),
                    }
                }
            }
            Err(mpsc::RecvTimeoutError::Disconnected) => break,
            _ => (),
        }
    }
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
        for expected in frames.into_iter().chain([FULL.packet(), ping(2, 40, 33)]) {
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

#[cfg(test)]
mod fault_injection {
    use super::*;
    use std::os::{fd::OwnedFd, unix::net::UnixDatagram};
    #[test]
    fn hot_cpu_with_stuck_pwm_releases_actual_transport() {
        // Exercise the real read/write loop over a datagram pair, including RAII on error.
        let (a, b) = UnixDatagram::pair().unwrap();
        a.set_nonblocking(true).unwrap();
        b.set_read_timeout(Some(Duration::from_secs(3))).unwrap();
        let mut h = Session {
            file: File::from(OwnedFd::from(a)),
            cpu: 40,
            gpu: 35,
        };
        let (_tx, rx) = mpsc::channel();
        let hw = std::thread::spawn(move || {
            let mut sequence = vec![];
            let mut hot = false;
            loop {
                let mut p = [0u8; 64];
                assert_eq!(b.recv(&mut p).unwrap(), 64);
                if p[1] == 0x81 {
                    sequence.push(p);
                    continue;
                }
                assert_eq!(p[1], 0xcc);
                if p[2] == 2 {
                    break;
                }
                if p[2] == 0 {
                    hot |= p[6] >= 80;
                    let (rpm, pwm): (u16, u8) = if hot { (200, 10) } else { (2000, 100) };
                    let mut ack = [0u8; 64];
                    ack[0] = 1;
                    ack[1] = 0xcc;
                    ack[5] = 4;
                    ack[7..9].copy_from_slice(&rpm.to_be_bytes());
                    ack[9] = pwm;
                    b.send(&ack).unwrap();
                }
            }
            assert!(hot);
            sequence
        });
        let time = std::cell::Cell::new(0);
        let curve = Curve::parse("1 0 0 40 45 50 65 75 80 100 100 100").unwrap();
        let result = supervise(
            &mut h,
            curve,
            &rx,
            || {
                let t = time.get();
                time.set(t + 100);
                t
            },
            || (Some(if time.get() < 3600 { 40 } else { 100 }), Some(35)),
        );
        drop(h);
        assert!(result
            .unwrap_err()
            .to_string()
            .contains("Full speed not confirmed"));
        assert_eq!(
            hw.join().unwrap(),
            vec![
                FULL.packet(),
                curve.packet(),
                FULL.packet(),
                FULL.packet(),
                FULL.packet()
            ]
        );
    }
    #[test]
    fn silent_hub_fails_closed() {
        let (a, b) = UnixDatagram::pair().unwrap();
        a.set_nonblocking(true).unwrap();
        let mut h = Session {
            file: File::from(OwnedFd::from(a)),
            cpu: 40,
            gpu: 35,
        };
        let (_tx, rx) = mpsc::channel();
        let time = std::cell::Cell::new(0);
        let err = supervise(
            &mut h,
            FULL,
            &rx,
            || {
                let t = time.get();
                time.set(t + 250);
                t
            },
            || (Some(40), Some(35)),
        )
        .unwrap_err();
        assert!(err.to_string().contains("timeout"));
        drop(h);
        b.set_nonblocking(true).unwrap();
        let mut p = [0; 64];
        let mut last = None;
        while let Ok(64) = b.recv(&mut p) {
            last = Some(p)
        }
        assert_eq!(last, Some(ping(2, 40, 35)));
    }
    #[test]
    fn bad_feedback_rejected() {
        for p in [
            [1, 204, 0, 0, 0, 4, 0, 0, 1, 101],
            [1, 204, 0, 0, 0, 4, 1, 1, 9, 10],
            [1, 204, 0, 0, 0, 4, 0, 255, 255, 100],
        ] {
            assert!(reply(&p).is_none())
        }
    }
}
