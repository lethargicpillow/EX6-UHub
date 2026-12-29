use crate::protocol::Sample;
use std::{
    fs, io,
    path::{Path, PathBuf},
    process::{Command, Stdio},
    thread,
    time::{Duration, Instant},
};

fn cpu_path(root: &Path) -> io::Result<PathBuf> {
    for entry in fs::read_dir(root)?.flatten() {
        let hw = entry.path();
        if !fs::read_to_string(hw.join("name")).is_ok_and(|s| s.trim() == "coretemp") {
            continue;
        }
        for item in fs::read_dir(&hw)?.flatten() {
            let name = item.file_name();
            if let Some(prefix) = name.to_str().and_then(|s| s.strip_suffix("_label")) {
                if prefix.starts_with("temp")
                    && fs::read_to_string(item.path()).is_ok_and(|s| s.starts_with("Package id"))
                {
                    return Ok(hw.join(format!("{prefix}_input")));
                }
            }
        }
    }
    Err(io::Error::other(
        "Intel coretemp / Package id is unavailable",
    ))
}
fn reading(v: f64, limit: u8) -> io::Result<u8> {
    if !(0.0..=limit as f64).contains(&v) {
        return Err(io::Error::other(format!("Invalid reading {v}")));
    }
    Ok(v.round_ties_even() as u8)
}
fn number(s: &str) -> io::Result<f64> {
    s.trim()
        .parse()
        .map_err(|_| io::Error::other(format!("Invalid sensor value {s:?}")))
}
fn parse_smi(s: &str) -> io::Result<(u8, u8)> {
    let (temp, usage) = s
        .trim()
        .split_once(',')
        .ok_or_else(|| io::Error::other("Missing NVIDIA readings"))?;
    Ok((reading(number(temp)?, 150)?, reading(number(usage)?, 100)?))
}
fn smi() -> io::Result<(u8, u8)> {
    let mut child = Command::new("/usr/bin/nvidia-smi")
        .args([
            "-i",
            "0",
            "--query-gpu=temperature.gpu,utilization.gpu",
            "--format=csv,noheader,nounits",
        ])
        .env("LC_ALL", "C")
        .stdout(Stdio::piped())
        .spawn()
        .map_err(|e| io::Error::other(format!("nvidia-smi: {e}")))?;
    let start = Instant::now();
    while child.try_wait()?.is_none() {
        if start.elapsed() > Duration::from_secs(4) {
            let _ = child.kill();
            let _ = child.wait();
            return Err(io::Error::other("nvidia-smi timed out"));
        }
        thread::sleep(Duration::from_millis(10));
    }
    let out = child.wait_with_output()?;
    if !out.status.success() {
        return Err(io::Error::other(format!("nvidia-smi: {}", out.status)));
    }
    parse_smi(&String::from_utf8_lossy(&out.stdout))
}
pub struct Sensors {
    cpu: PathBuf,
    gpu: Option<nvml::Session>,
}
impl Sensors {
    pub fn new() -> io::Result<Self> {
        let cpu = cpu_path(Path::new("/sys/class/hwmon"))?;
        let gpu = nvml::Session::open();
        eprintln!(
            "GPU 0: {}",
            if gpu.is_some() { "NVML" } else { "nvidia-smi" }
        );
        Ok(Self { cpu, gpu })
    }
    pub fn sample(&mut self) -> io::Result<Sample> {
        let cpu = reading(number(&fs::read_to_string(&self.cpu)?)? / 1000.0, 150)?;
        let (gpu, load) = match self.gpu.as_ref().and_then(nvml::Session::read) {
            Some(v) => v,
            None => {
                if self.gpu.take().is_some() {
                    eprintln!("NVML unavailable, switching to nvidia-smi")
                }
                smi()?
            }
        };
        Ok(Sample { cpu, gpu, load })
    }
}

// All function pointers are kept inside the lifetime of the loaded library.
// Only the read-only NVIDIA queries from nvml.h are used.
mod nvml {
    use std::{
        ffi::{c_char, c_void},
        ptr,
    };
    type Handle = *mut c_void;
    type Init = unsafe extern "C" fn() -> i32;
    type GetDevice = unsafe extern "C" fn(u32, *mut Handle) -> i32;
    type Temp = unsafe extern "C" fn(Handle, i32, *mut u32) -> i32;
    type Load = unsafe extern "C" fn(Handle, *mut Util) -> i32;
    #[repr(C)]
    #[derive(Default)]
    struct Util {
        gpu: u32,
        memory: u32,
    }
    #[link(name = "dl")]
    unsafe extern "C" {
        fn dlopen(name: *const c_char, mode: i32) -> Handle;
        fn dlsym(lib: Handle, name: *const c_char) -> Handle;
        fn dlclose(lib: Handle) -> i32;
    }
    struct Library(Handle);
    impl Drop for Library {
        fn drop(&mut self) {
            // SAFETY: this is a unique successful dlopen, closed once.
            unsafe {
                dlclose(self.0);
            }
        }
    }
    pub struct Session {
        _lib: Library,
        device: Handle,
        temp: Temp,
        load: Load,
        shutdown: Init,
    }
    impl Session {
        pub fn open() -> Option<Self> {
            // SAFETY: signatures and symbols match the NVML C ABI. Never call
            // a null symbol and retain the handle until after nvmlShutdown.
            unsafe {
                let h = dlopen(c"libnvidia-ml.so.1".as_ptr(), 2);
                if h.is_null() {
                    return None;
                }
                let lib = Library(h);
                macro_rules! symbol {
                    ($name:expr,$ty:ty) => {{
                        let addr = dlsym(h, $name.as_ptr());
                        if addr.is_null() {
                            return None;
                        }
                        std::mem::transmute::<Handle, $ty>(addr)
                    }};
                }
                let init = symbol!(c"nvmlInit_v2", Init);
                let shutdown = symbol!(c"nvmlShutdown", Init);
                let get = symbol!(c"nvmlDeviceGetHandleByIndex_v2", GetDevice);
                let temp = symbol!(c"nvmlDeviceGetTemperature", Temp);
                let load = symbol!(c"nvmlDeviceGetUtilizationRates", Load);
                if init() != 0 {
                    return None;
                }
                let mut s = Self {
                    _lib: lib,
                    device: ptr::null_mut(),
                    temp,
                    load,
                    shutdown,
                };
                if get(0, &mut s.device) != 0 || s.device.is_null() {
                    return None;
                }
                Some(s)
            }
        }
        pub fn read(&self) -> Option<(u8, u8)> {
            let mut t = 0;
            let mut utilization = Util::default();
            // SAFETY: NVML is initialized, the output structs are live and
            // temperature sensor 0 means NVML_TEMPERATURE_GPU.
            unsafe {
                if (self.temp)(self.device, 0, &mut t) != 0
                    || (self.load)(self.device, &mut utilization) != 0
                {
                    return None;
                }
            }
            if t > 150 || utilization.gpu > 100 {
                return None;
            }
            Some((t as u8, utilization.gpu as u8))
        }
    }
    impl Drop for Session {
        fn drop(&mut self) {
            // SAFETY: only constructed after successful initialization.
            unsafe {
                (self.shutdown)();
            }
        }
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn decimals() {
        for (v, w) in [
            ("53.71, 31", (54, 31)),
            ("43, 53.71", (43, 54)),
            ("42.5, 0", (42, 0)),
            ("42, 100\n", (42, 100)),
        ] {
            assert_eq!(parse_smi(v).unwrap(), w)
        }
    }
    #[test]
    fn invalid() {
        for s in ["-1, 0", "42, 100.1", "N/A, 0", "nan, 2", "44, 2, 1", ""] {
            assert!(parse_smi(s).is_err())
        }
    }
}
#[cfg(test)]
mod cpu_tests {
    use super::*;
    #[test]
    fn package_label() {
        let root = std::env::temp_dir().join(format!("ex6-cpu-{}", std::process::id()));
        fs::create_dir(&root).unwrap();
        let path = root.join("hwmon4");
        fs::create_dir(&path).unwrap();
        fs::write(path.join("name"), "coretemp\n").unwrap();
        fs::write(path.join("temp2_label"), "Core 0").unwrap();
        fs::write(path.join("temp1_label"), "Package id 0\n").unwrap();
        fs::write(path.join("temp1_input"), "54100\n").unwrap();
        let cpu = cpu_path(&root).unwrap();
        let t = number(&fs::read_to_string(&cpu).unwrap()).unwrap();
        fs::remove_dir_all(root).unwrap();
        assert_eq!(cpu, path.join("temp1_input"));
        assert_eq!(reading(t / 1000., 150).unwrap(), 54)
    }
}

// Extra fields use the offsets from LCD10-HD SetHandshakeData.
// Fan numbers are the raw motherboard hwmon numbers, never arbitrary aliases.
#[derive(Default, Debug)]
pub struct System {
    pub busy: u8,
    pub used: [u8; 2],
    pub total: [u8; 2],
    pub fans: [Option<u16>; 7],
}
fn gib(kib: u64) -> [u8; 2] {
    let n = ((kib as f64 / 1048576.) * 100.).round() as u64;
    [(n / 100).min(255) as u8, (n % 100) as u8]
}
fn ticks() -> Option<(u64, u64)> {
    let stat = fs::read_to_string("/proc/stat").ok()?;
    let v = stat
        .lines()
        .next()?
        .split_whitespace()
        .skip(1)
        .take(8)
        .map(str::parse::<u64>)
        .collect::<Result<Vec<_>, _>>()
        .ok()?;
    Some((v.iter().sum(), v.get(3)? + v.get(4)?))
}
pub struct SystemReader {
    previous: Option<(u64, u64)>,
    chip: Option<PathBuf>,
}
impl SystemReader {
    pub fn new() -> Self {
        let chip = fs::read_dir("/sys/class/hwmon")
            .into_iter()
            .flatten()
            .flatten()
            .map(|e| e.path())
            .find(|p| fs::read_to_string(p.join("name")).is_ok_and(|s| s.trim() == "nct6798"));
        Self {
            previous: ticks(),
            chip,
        }
    }
    pub fn sample(&mut self) -> System {
        let mut s = System::default();
        let now = ticks();
        if let (Some((t, idle)), Some((a, b))) = (now, self.previous) {
            let dt = t.saturating_sub(a);
            if dt > 0 {
                s.busy = ((dt.saturating_sub(idle.saturating_sub(b)) * 100 + dt / 2) / dt) as u8
            }
        }
        self.previous = now;
        if let Ok(mem) = fs::read_to_string("/proc/meminfo") {
            let value = |k: &str| {
                mem.lines().find_map(|l| {
                    l.strip_prefix(k)?
                        .split_whitespace()
                        .next()?
                        .parse::<u64>()
                        .ok()
                })
            };
            if let (Some(total), Some(avail)) = (value("MemTotal:"), value("MemAvailable:")) {
                s.total = gib(total);
                s.used = gib(total.saturating_sub(avail))
            }
        }
        if let Some(chip) = &self.chip {
            for (i, v) in s.fans.iter_mut().enumerate() {
                *v = fs::read_to_string(chip.join(format!("fan{}_input", i + 1)))
                    .ok()
                    .and_then(|t| t.trim().parse().ok())
            }
        }
        s
    }
}

// CPU polling must not wait for NVIDIA or depend on the presence of a GPU.
pub fn package() -> Option<u8> {
    let path = cpu_path(Path::new("/sys/class/hwmon")).ok()?;
    package_value(&fs::read_to_string(path).ok()?)
}
fn package_value(s: &str) -> Option<u8> {
    let raw = s.trim().parse::<u32>().ok()?;
    (1000..=150000)
        .contains(&raw)
        .then(|| raw.div_ceil(1000) as u8)
}
type GpuSnapshot = std::sync::Arc<std::sync::Mutex<Option<(Instant, u8, u8)>>>;
pub struct GpuReader(GpuSnapshot);
impl GpuReader {
    pub fn spawn() -> Self {
        let sample: GpuSnapshot = Default::default();
        let writer = sample.clone();
        thread::spawn(move || {
            let mut nv = nvml::Session::open();
            loop {
                let started = Instant::now();
                let result = nv.as_ref().and_then(nvml::Session::read).or_else(|| {
                    nv = None;
                    smi().ok()
                });
                *writer.lock().unwrap() = result.map(|(t, l)| (started, t, l));
                thread::sleep(Duration::from_millis(750));
            }
        });
        Self(sample)
    }
    pub fn read(&self) -> Option<(u8, u8)> {
        let (at, temp, load) = (*self.0.lock().ok()?)?;
        (at.elapsed() <= Duration::from_secs(3)).then_some((temp, load))
    }
}
#[cfg(test)]
mod independent_tests {
    use super::*;
    #[test]
    fn hot_and_invalid() {
        assert_eq!(package_value("100000"), Some(100));
        assert_eq!(package_value("79999"), Some(80));
        for s in ["0", "-1", "bad", "150001"] {
            assert!(package_value(s).is_none())
        }
    }
    #[test]
    fn stalled_gpu() {
        let gpu = GpuReader(Default::default());
        *gpu.0.lock().unwrap() = Some((Instant::now() - Duration::from_secs(4), 45, 80));
        assert!(gpu.read().is_none())
    }
}

// Keep the control loop responsive even if a hwmon read stalls. Retain the
// hottest sample until consumed, and latch missing CPU data until observed.
struct CpuSample {
    last: Instant,
    recent: u8,
    peak: u8,
    failed: bool,
}
pub struct PackageReader(std::sync::Arc<std::sync::Mutex<CpuSample>>);
impl PackageReader {
    pub fn spawn() -> io::Result<Self> {
        let cpu = package()
            .ok_or_else(|| io::Error::other("No CPU package reading. Control blocked."))?;
        let shared = std::sync::Arc::new(std::sync::Mutex::new(CpuSample {
            last: Instant::now(),
            recent: cpu,
            peak: cpu,
            failed: false,
        }));
        let writer = shared.clone();
        thread::spawn(move || loop {
            thread::sleep(Duration::from_millis(150));
            let started = Instant::now();
            let t = package();
            let mut s = writer.lock().unwrap();
            if let Some(t) = t {
                s.peak = s.peak.max(t);
                s.recent = t;
                s.last = started;
            } else {
                s.failed = true;
            }
        });
        Ok(Self(shared))
    }
    pub fn read(&self) -> Option<u8> {
        let mut s = self.0.lock().ok()?;
        let ok = !s.failed && s.last.elapsed() <= Duration::from_secs(1);
        let peak = s.peak;
        s.peak = s.recent;
        s.failed = false;
        ok.then_some(peak)
    }
}
#[cfg(test)]
mod supervision_tests {
    use super::*;
    #[test]
    fn peak_and_stall() {
        let r = PackageReader(std::sync::Arc::new(std::sync::Mutex::new(CpuSample {
            last: Instant::now(),
            recent: 51,
            peak: 100,
            failed: false,
        })));
        assert_eq!(r.read(), Some(100));
        assert_eq!(r.read(), Some(51));
        r.0.lock().unwrap().last = Instant::now() - Duration::from_secs(2);
        assert_eq!(r.read(), None)
    }
}
