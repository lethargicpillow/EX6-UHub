use crate::protocol::{Device, Frame};
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::os::fd::AsRawFd;
use std::os::unix::fs::{FileTypeExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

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
#[derive(Debug)]
pub struct Node {
    pub model: Device,
    path: PathBuf,
    sys: PathBuf,
}
pub fn scan(root: &Path) -> io::Result<Vec<Node>> {
    let mut nodes = Vec::new();
    let mut detected = false;
    for usb in dirs(root) {
        let Some(model) = [Device::Lcd, Device::Hub, Device::Monitor]
            .into_iter()
            .find(|m| {
                let (vid, pid) = m.id();
                hex(usb.join("idVendor")) == Some(vid) && hex(usb.join("idProduct")) == Some(pid)
            })
        else {
            continue;
        };
        detected = true;
        let (vid, pid) = model.id();
        println!(
            "{}  {vid:04x}:{pid:04x}  USB {}",
            model.name(),
            usb.file_name().unwrap().to_string_lossy()
        );
        let Some(expected) = model.sizes() else {
            continue;
        };
        let prev = nodes.len();
        for iface in dirs(&usb) {
            if hex(iface.join("bInterfaceNumber")) != Some(model.interface() as u16)
                || hex(iface.join("bInterfaceClass")) != Some(3)
            {
                continue;
            }
            for hid in dirs(&iface) {
                for sys in dirs(&hid.join("hidraw")) {
                    let name = sys.file_name().unwrap().to_string_lossy();
                    if !name
                        .strip_prefix("hidraw")
                        .is_some_and(|s| s.parse::<u32>().is_ok())
                    {
                        continue;
                    }
                    let path = Path::new("/dev").join(name.as_ref());
                    let lengths = fs::read(hid.join("report_descriptor"))
                        .ok()
                        .and_then(|d| report_sizes(&d));
                    if let Some((rx, tx)) = lengths {
                        println!(
                            "  MI_{:02x}  {}  IN/OUT {rx}/{tx}",
                            model.interface(),
                            path.display()
                        );
                    }
                    if lengths == Some(expected) {
                        nodes.push(Node { model, path, sys });
                    }
                }
            }
        }
        if prev == nodes.len() {
            eprintln!("  No matching HID interface with report sizes {expected:?}")
        }
    }
    if !detected {
        return Err(io::Error::other("EX6 USB devices not found"));
    }
    Ok(nodes)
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
pub(crate) fn product(file: &mut File, model: Device) -> io::Result<String> {
    let Some((ins, _)) = model.sizes() else {
        return Err(io::Error::other("Monitor mode"));
    };
    write_report(file, &model.request().unwrap())?;
    let mut data = vec![0; ins];
    let deadline = Instant::now() + Duration::from_secs(3);
    let mut entry = PollFd {
        fd: file.as_raw_fd(),
        events: 1,
        revents: 0,
    };
    while let Some(left) = deadline.checked_duration_since(Instant::now()) {
        // SAFETY: exactly one live pollfd for the duration of poll.
        let rc = unsafe { poll(&mut entry, 1, left.as_millis() as i32) };
        if rc < 0 {
            return Err(io::Error::last_os_error());
        }
        if rc == 0 {
            break;
        }
        if entry.revents & 1 == 0 {
            return Err(io::Error::other("HID disconnected"));
        }
        let n = file.read(&mut data)?;
        if n == 0 {
            return Err(io::Error::other("HID disconnected"));
        }
        if let Some(name) = model.parse_info(&data[..n]) {
            return Ok(name);
        }
    }
    Err(io::Error::new(
        io::ErrorKind::TimedOut,
        "ProductInfo timeout",
    ))
}
pub(crate) fn checked_file(nodes: &[Node], model: Device) -> io::Result<File> {
    let mut choices = nodes.iter().filter(|n| n.model == model);
    let node = choices
        .next()
        .ok_or_else(|| io::Error::other(format!("{} not available", model.name())))?;
    if choices.next().is_some() {
        return Err(io::Error::other("Multiple matching HID interfaces"));
    }
    let f = OpenOptions::new()
        .read(true)
        .write(true)
        .custom_flags(0x20800) // O_NOFOLLOW | O_NONBLOCK
        .open(&node.path)
        .map_err(|e| io::Error::new(e.kind(), format!("{}: {e}", node.path.display())))?;
    let fd = f.as_raw_fd();
    let mut identity = Identity::default();
    if !f.metadata()?.file_type().is_char_device() {
        return Err(io::Error::other("Not a HID character device"));
    }
    // SAFETY: HIDIOCGRAWINFO writes exactly one 8-byte Identity. The file stays open.
    if unsafe { ioctl(fd, 0x80084803, &mut identity as *mut Identity) } < 0 {
        return Err(io::Error::last_os_error());
    }
    let actual = Path::new("/sys/class/hidraw")
        .join(node.path.file_name().unwrap())
        .canonicalize()?;
    if identity.bus != 3
        || (identity.vid, identity.pid) != model.id()
        || actual != node.sys.canonicalize()?
    {
        return Err(io::Error::other("HID identity changed"));
    }
    // SAFETY: LOCK_EX | LOCK_NB only applies to this open descriptor.
    if unsafe { flock(fd, 6) } < 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(f)
}
fn open(nodes: &[Node], model: Device) -> io::Result<(File, String)> {
    let mut f = checked_file(nodes, model)?;
    let name = product(&mut f, model)?;
    println!("{}  ProductInfo OK  {name}", model.name());
    Ok((f, name))
}

pub fn info(nodes: &[Node]) -> io::Result<()> {
    let mut ok = false;
    let mut error = None;
    for model in [Device::Lcd, Device::Hub] {
        if nodes.iter().any(|n| n.model == model) {
            match open(nodes, model) {
                Ok(_) => ok = true,
                Err(e) => {
                    eprintln!("{}: {e}", model.name());
                    error = Some(e)
                }
            }
        }
    }
    if let Some(e) = error {
        return Err(e);
    }
    if !ok {
        return Err(io::Error::other("No compatible interface"));
    }
    Ok(())
}
pub struct Display(File);
impl Display {
    pub fn connect(nodes: &[Node]) -> io::Result<Self> {
        let (file, name) = open(nodes, Device::Lcd)?;
        if !name.split_whitespace().any(|s| s == "LCD10-HD") {
            return Err(io::Error::other("Unexpected LCD model"));
        }
        Ok(Self(file))
    }
    pub fn send(&mut self, frame: &Frame) -> io::Result<()> {
        if frame[0] != 1 || !matches!(frame[1], 0x21 | 0x2a | 0x30) {
            return Err(io::Error::other("Unsupported LCD command"));
        }
        write_report(&mut self.0, frame)
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn report_ids() {
        assert_eq!(
            report_sizes(&[
                0x85, 1, 0x75, 8, 0x96, 255, 1, 0x81, 2, 0x96, 255, 3, 0x91, 2, 0x85, 2, 0x91, 2
            ]),
            Some((512, 1024))
        );
        assert_eq!(
            report_sizes(&[0x85, 1, 0x75, 8, 0x95, 63, 0x81, 2, 0x91, 2]),
            Some((64, 64))
        );
        for b in [&[0x96, 1][..], &[0xb4], &[0xfe]] {
            assert!(report_sizes(b).is_none())
        }
    }
    #[test]
    fn exchange() {
        use std::os::{fd::OwnedFd, unix::net::UnixDatagram};
        let (client, server) = UnixDatagram::pair().unwrap();
        let mut file = File::from(OwnedFd::from(client));
        let worker = std::thread::spawn(move || {
            let mut b = [0; 1024];
            assert_eq!(server.recv(&mut b).unwrap(), 1024);
            assert_eq!(&b, include_bytes!("../tests/fixtures/lcd.bin"));
            server.send(&[1, 2]).unwrap();
            let mut response = [0; 512];
            response[0] = 1;
            response[1] = 34;
            let text = b"1,2,3,FDT,LCD10-HD,V1.0.0.3";
            response[10] = text.len() as u8;
            response[11..11 + text.len()].copy_from_slice(text);
            server.send(&response).unwrap();
        });
        assert_eq!(
            product(&mut file, Device::Lcd).unwrap(),
            "FDT LCD10-HD V1.0.0.3"
        );
        worker.join().unwrap();
    }
}

#[cfg(test)]
mod discovery_tests {
    use super::*;
    #[test]
    fn usb_tree() {
        let root = std::env::temp_dir().join(format!("ex6-usb-{}", std::process::id()));
        fs::create_dir(&root).unwrap();
        for (port, model, iface, minor, inputs, outputs) in [
            ("1-13.2.1", Device::Hub, 2, 14, 64u16, 64u16),
            ("1-13.2.2", Device::Lcd, 1, 15, 512, 1024),
            ("1-13.2.3", Device::Lcd, 0, 16, 512, 1024),
            ("1-13.2.4", Device::Lcd, 1, 17, 64, 64),
            ("1-13.2.5", Device::Monitor, 1, 18, 512, 1024),
        ] {
            let usb = root.join(port);
            let path = usb.join(format!("{port}:1.{iface}"));
            let hid = path.join("0003:TEST");
            fs::create_dir_all(hid.join(format!("hidraw/hidraw{minor}"))).unwrap();
            let (v, p) = model.id();
            fs::write(usb.join("idVendor"), format!("{v:04x}\n")).unwrap();
            fs::write(usb.join("idProduct"), format!("{p:04x}\n")).unwrap();
            fs::write(path.join("bInterfaceNumber"), format!("{iface:02x}")).unwrap();
            fs::write(path.join("bInterfaceClass"), "03").unwrap();
            let [a, b] = (inputs - 1).to_le_bytes();
            let [c, d] = (outputs - 1).to_le_bytes();
            fs::write(
                hid.join("report_descriptor"),
                [0x85, 1, 0x75, 8, 0x96, a, b, 0x81, 2, 0x96, c, d, 0x91, 2],
            )
            .unwrap();
        }
        let devices = scan(&root).unwrap();
        fs::remove_dir_all(&root).unwrap();
        assert_eq!(devices.len(), 2);
        assert_eq!(devices[0].path, Path::new("/dev/hidraw14"));
        assert_eq!(devices[1].path, Path::new("/dev/hidraw15"));
    }
}

impl Display {
    pub fn image_page(&mut self, frame: &Frame, number: usize) -> io::Result<()> {
        if frame[..2] != [1, 0x28] || !matches!(frame[11], 255 | 0) {
            return Err(io::Error::other("Unexpected image report"));
        }
        write_report(&mut self.0, frame)?;
        let end = Instant::now() + Duration::from_secs(3);
        let mut entry = PollFd {
            fd: self.0.as_raw_fd(),
            events: 1,
            revents: 0,
        };
        while let Some(left) = end.checked_duration_since(Instant::now()) {
            // SAFETY: single, live pollfd for the LCD.
            let rc = unsafe { poll(&mut entry, 1, left.as_millis() as i32) };
            if rc < 0 {
                return Err(io::Error::last_os_error());
            }
            if rc == 0 {
                break;
            }
            if entry.revents & 1 == 0 {
                return Err(io::Error::other("LCD disconnected"));
            }
            let mut reply = [0; 512];
            let n = self.0.read(&mut reply)?;
            if reply.starts_with(&[1, 0x28]) && crate::media::ack(&reply[..n], number) {
                return Ok(());
            }
        }
        Err(io::Error::other(format!(
            "Image page {number}: no matching ACK"
        )))
    }
}

#[cfg(test)]
mod ack_tests {
    use super::*;
    use std::os::{fd::OwnedFd, unix::net::UnixDatagram};
    #[test]
    fn hid_image_exchange_ignores_stale_ack() {
        let (a, b) = UnixDatagram::pair().unwrap();
        let mut display = Display(File::from(OwnedFd::from(a)));
        let worker = std::thread::spawn(move || {
            b.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
            for num in 0..2 {
                let mut f = [0; 1024];
                assert_eq!(b.recv(&mut f).unwrap(), 1024);
                assert_eq!(f[11], 255);
                assert_eq!(f[8], num);
                if num == 1 {
                    b.send(&[1, 40, 0, 0, 0, 0, 0, 0, 0]).unwrap();
                }
                b.send(&[1, 40, 0, 0, 0, 0, 0, 0, num]).unwrap();
            }
        });
        crate::media::image(&mut display, &[44; 1017]).unwrap();
        worker.join().unwrap();
    }
    #[test]
    fn hub_and_firmware_commands_rejected_on_display() {
        let (a, b) = UnixDatagram::pair().unwrap();
        let mut display = Display(File::from(OwnedFd::from(a)));
        for cmd in [0x23, 0x24, 0x65, 0x81] {
            let mut f = [0; 1024];
            f[0] = 1;
            f[1] = cmd;
            assert!(display.send(&f).is_err());
        }
        b.set_nonblocking(true).unwrap();
        assert_eq!(
            b.recv(&mut [0; 16]).unwrap_err().kind(),
            io::ErrorKind::WouldBlock
        )
    }
}
