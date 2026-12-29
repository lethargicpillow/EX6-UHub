#[cfg(not(all(target_os = "linux", target_arch = "x86_64")))]
compile_error!("EX6 targets Linux x86_64");
mod fan;
mod hid;
mod hub;
mod lighting;
mod media;
mod openrgb;
mod protocol;
mod sensors;

use std::{
    io::{self, Write},
    path::Path,
    thread,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};
const HELP: &str = "ex6 0.6.0 • Phanteks EX6 Max
  ex6 scan | info | sensors | live
  ex6 dashboard [--brightness 10..100] [--widgets cpu,load,gpu]
      [--colors 38CDFA,5FE6AC,FFA45E] [--background 0A111B | --image FILE]
  ex6-monitor session | restore
  ex6 openrgb [brightness]
  ex6 light ZONE RRGGBB|off|board|rainbow|breathe:RRGGBB [0..100]
  ex6 preview-light ZONE EFFECT [0..100]    No USB
Widgets: 3 or 8 entries from cpu, cpu-load, gpu, load, ram, fan1..fan7.
Zones: all, sync, fans, bars, top, middle, bottom. Ctrl+C stops streaming.";
fn pause(ms: u64) {
    thread::sleep(Duration::from_millis(ms))
}
fn level(s: &str, min: u8) -> io::Result<u8> {
    s.parse::<u8>()
        .ok()
        .filter(|v| (min..=100).contains(v))
        .ok_or_else(|| io::Error::other(format!("Brightness must be {min}..100")))
}
fn run() -> io::Result<()> {
    let mut args = std::env::args().skip(1);
    let cmd = args.next().unwrap_or_else(|| "scan".into());
    let usb = || hid::scan(Path::new("/sys/bus/usb/devices"));
    let error = || io::Error::other(HELP);
    let mut brightness = 70;
    let mut widgets = "cpu,load,gpu".to_string();
    let mut colors = None;
    let mut image = None;
    let mut background = None;

    match cmd.as_str() {
        "help" | "--help" | "-h" => {
            println!("{HELP}");
            return Ok(());
        }
        "--version" | "-V" => {
            println!("ex6 {}", env!("CARGO_PKG_VERSION"));
            return Ok(());
        }
        "control" => return hub::run(&usb()?, &[], true, None),
        "watch" => {
            let mut reader = sensors::SystemReader::new();
            let mut hw = sensors::Sensors::new().ok();
            loop {
                let t = reader.sample();
                let temp = hw
                    .as_mut()
                    .and_then(|h| h.sample().ok())
                    .map(|v| format!("{} {} {}", v.cpu, v.gpu, v.load))
                    .unwrap_or_else(|| "- - -".into());
                let fans = t
                    .fans
                    .map(|n| n.map(|v| v.to_string()).unwrap_or_else(|| "-".into()))
                    .join(" ");
                let mut hub = 0;
                let mut lcd = 0;
                for d in std::fs::read_dir("/sys/bus/usb/devices")?.flatten() {
                    let val = |k: &str| {
                        std::fs::read_to_string(d.path().join(k))
                            .unwrap_or_default()
                            .trim()
                            .to_owned()
                    };
                    match (val("idVendor").as_str(), val("idProduct").as_str()) {
                        ("0416", "737f") => hub = 1,
                        ("1f3a", "6504") => lcd = 1,
                        ("33c3", "0e05") if val("product") == "LCD10-HD" => lcd = 2,
                        _ => {}
                    }
                }
                println!(
                    "STAT {temp} {} {}.{:01} {} {fans} {hub} {lcd}",
                    t.busy,
                    t.used[0],
                    t.used[1] / 10,
                    t.total[0]
                );
                pause(1000);
            }
        }
        "openrgb" => {
            let level = level(&args.next().unwrap_or_else(|| "70".into()), 0)?;
            if args.next().is_some() {
                return Err(error());
            }
            return hub::run(&usb()?, &[], true, Some(level));
        }
        "light" | "light-session" | "preview-light" => {
            let zone = args.next().ok_or_else(error)?;
            let value = args.next().ok_or_else(error)?;
            let brightness = level(&args.next().unwrap_or_else(|| "70".into()), 0)?;
            if args.next().is_some() {
                return Err(error());
            }
            let frames = lighting::reports(&zone, &value, brightness)?;
            if cmd == "preview-light" {
                for f in frames {
                    println!("{f:02x?}")
                }
                return Ok(());
            }
            return hub::run(&usb()?, &frames, cmd == "light-session", None);
        }
        "dashboard" => {
            while let Some(k) = args.next() {
                let value = args.next().ok_or_else(error)?;
                match k.as_str() {
                    "--brightness" => brightness = level(&value, 10)?,
                    "--colors" => colors = Some(value),
                    "--widgets" => widgets = value,
                    "--background" if image.is_none() => background = Some(lighting::rgb(&value)?),
                    "--image" if background.is_none() => image = Some(value),
                    _ => return Err(error()),
                }
            }
        }
        "live" | "scan" | "info" | "sensors" if args.next().is_none() => (),
        _ => return Err(error()),
    }
    if cmd == "scan" {
        usb()?;
        return Ok(());
    }
    if cmd == "info" {
        return hid::info(&usb()?);
    }
    let mut frames = protocol::layout(&widgets, colors.as_deref())?;
    let mut cfg = protocol::config(brightness);
    if let Some(rgb) = background {
        cfg[17..20].copy_from_slice(&rgb)
    }
    let mut extra = sensors::SystemReader::new();
    if cmd == "sensors" {
        let mut sensors = sensors::Sensors::new()?;
        pause(250);
        let s = sensors.sample()?;
        let stats = extra.sample();
        println!(
            "CPU {} °C   CPU {} %   GPU {} %   GPU {} °C   RAM {}.{:02} GiB",
            s.cpu, stats.busy, s.load, s.gpu, stats.used[0], stats.used[1]
        );
        for (i, f) in stats.fans.iter().enumerate() {
            if let Some(v) = f {
                println!("fan{}   {v} RPM", i + 1)
            }
        }
        return Ok(());
    }
    let nodes = usb()?;
    let mut lcd = hid::Display::connect(&nodes)?;
    let picture = image.map(|p| media::encode(&p)).transpose()?;
    let mut sensors = sensors::Sensors::new()?;
    let mut sample = sensors.sample()?;
    let mut stats = extra.sample();
    if cmd == "dashboard" {
        for w in &mut frames {
            let id = w[14];
            if id == 42 {
                w[17..19].copy_from_slice(&[stats.total[0], 86]);
            }
            if (7..=13).contains(&id) && stats.fans[(id - 7) as usize].is_none() {
                return Err(io::Error::other(format!(
                    "fan{} unavailable, check ex6 sensors",
                    id - 6
                )));
            }
        }
        if picture.is_some() {
            cfg[14] = 0
        }
        lcd.send(&cfg)?;
        pause(100);
        if let Some(pic) = picture {
            media::image(&mut lcd, &pic)?;
            pause(200);
            println!("JPEG acknowledged.")
        }
        for f in frames {
            lcd.send(&f)?;
            pause(70)
        }
        println!("Layout sent, brightness {brightness}%");
    }
    println!("Streaming. Ctrl+C stops updates.");
    let mut next = Instant::now();
    loop {
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_err(io::Error::other)?
            .as_secs();
        let mut packet = protocol::telemetry(sample, now as u32);
        protocol::extend(&mut packet, &stats);
        lcd.send(&packet)?;
        print!(
            "\rCPU {} °C   CPU {} %   GPU {} %   GPU {} °C   RAM {}.{:02} GiB     ",
            sample.cpu, stats.busy, sample.load, sample.gpu, stats.used[0], stats.used[1]
        );
        io::stdout().flush()?;
        next += Duration::from_secs(1);
        if next <= Instant::now() {
            next = Instant::now() + Duration::from_secs(1)
        }
        thread::sleep(next.saturating_duration_since(Instant::now()));
        sample = sensors.sample()?;
        stats = extra.sample();
    }
}
fn main() -> std::process::ExitCode {
    match run() {
        Ok(()) => std::process::ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("ex6: {e}");
            std::process::ExitCode::FAILURE
        }
    }
}
