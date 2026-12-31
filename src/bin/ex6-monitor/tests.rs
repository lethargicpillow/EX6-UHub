use super::*;
use std::os::{fd::OwnedFd, unix::net::UnixDatagram};
fn descriptor(rx: u16, tx: u16) -> Vec<u8> {
    let [a, b] = (rx - 1).to_le_bytes();
    let [c, d] = (tx - 1).to_le_bytes();
    vec![0x85, 1, 0x75, 8, 0x96, a, b, 0x81, 2, 0x96, c, d, 0x91, 2]
}
fn props(model: &str) -> Vec<u8> {
    let text = format!("one,two,three,FDT,{model},V1.0.0.3,");
    let mut data = vec![1, 0x22, 0, 0, 0, 0, 0, 0, 0, 0, text.len() as u8];
    data.extend(text.as_bytes());
    data
}
#[test]
fn product_guard() {
    assert_eq!(product(&props("LCD10-HD")).as_deref(), Some(VERSION));
    assert!(product(&props("LCD6-HD")).is_none());
    for n in 0..15 {
        assert!(product(&props("LCD10-HD")[..n]).is_none())
    }
    let mut v = props("LCD10-HD");
    v[9] = 255;
    assert!(product(&v).is_none());
}
#[test]
fn lengths() {
    assert_eq!(report_sizes(&descriptor(512, 1024)), Some((512, 1024)));
    assert!(!suitable(LCD, 64, 64));
    assert!(!suitable(MON, 512, 11));
    assert!(!suitable((0x416, 0x737f), 64, 64));
    assert!(report_sizes(&[0x96, 1]).is_none());
    assert!(packet(10, true).is_err());
    assert!(packet(8192, false).is_err());
}
#[test]
fn packets() {
    for (mode, n) in [(true, 1024), (false, 64)] {
        let p = packet(n, mode).unwrap();
        assert_eq!(p.len(), n);
        assert_eq!(&p[..12], &[1, 51, 0, 0, 0, 0, 0, 0, 0, 0, 1, mode as u8]);
        assert!(p[12..].iter().all(|v| *v == 0));
    }
}
#[test]
fn ports() {
    assert!(valid_port("1-13.2.2"));
    for s in [
        "../1-13.2.2",
        "/dev/hidraw15",
        "1-1:1.0",
        "1-3..4",
        "usb1",
        "1-0",
    ] {
        assert!(!valid_port(s))
    }
}
struct Tree(PathBuf);
impl Tree {
    fn new(s: &str) -> Self {
        let root = std::env::temp_dir().join(format!("ex6-lab-{s}-{}", std::process::id()));
        fs::create_dir(&root).unwrap();
        Self(root)
    }
}
impl Drop for Tree {
    fn drop(&mut self) {
        fs::remove_dir_all(&self.0).unwrap();
    }
}
fn setup(p: &Path, who: Id) {
    let i = p.join("interface");
    let hid = i.join("hid");
    fs::create_dir_all(hid.join("hidraw/hidraw15")).unwrap();
    fs::write(i.join("bInterfaceNumber"), "01").unwrap();
    fs::write(i.join("bInterfaceClass"), "03").unwrap();
    fs::write(
        hid.join("report_descriptor"),
        if who == LCD {
            descriptor(512, 1024)
        } else {
            descriptor(512, 1024)
        },
    )
    .unwrap();
    fs::write(p.join("idVendor"), format!("{:04x}", who.0)).unwrap();
    fs::write(p.join("idProduct"), format!("{:04x}", who.1)).unwrap();
}
#[test]
fn refuse_ambiguous_or_wrong() {
    let tree = Tree::new("guards");
    let p = tree.0.join("1-13.2.2");
    setup(&p, LCD);
    setup(&tree.0.join("1-13.2.1"), (0x416, 0x737f));
    assert_eq!(unique(&tree.0).unwrap(), p);
    assert!(select(&p, MON).is_err());
    fs::write(p.join("interface/bInterfaceNumber"), "00").unwrap();
    assert!(select(&p, LCD).is_err());
    setup(&tree.0.join("2-1"), MON);
    assert!(unique(&tree.0).is_err());
}
fn fake(p: &Path, want: Id) -> Result<Control> {
    let len = select(p, want)?.tx;
    let (host, panel) = UnixDatagram::pair()?;
    host.set_read_timeout(Some(Duration::from_secs(3)))?;
    panel.set_read_timeout(Some(Duration::from_secs(4)))?;
    let usb = p.to_path_buf();
    thread::spawn(move || {
        let mut b = [0; 1024];
        if want == LCD {
            assert_eq!(panel.recv(&mut b).unwrap(), 1024);
            assert_eq!(&b[..2], &[1, 0x22]);
            panel.send(&props("LCD10-HD")).unwrap();
            if usb.join("completed").exists() {
                return;
            }
            assert_eq!(panel.recv(&mut b).unwrap(), 1024);
            assert_eq!(b, black_config(false, 70));
        }
        let n = panel.recv(&mut b).unwrap();
        assert_eq!(b[..n], packet(len, want == LCD).unwrap());
        if want == MON {
            fs::write(usb.join("completed"), "").unwrap()
        }
        setup(&usb, if want == LCD { MON } else { LCD });
    });
    Ok(Control {
        file: File::from(OwnedFd::from(host)),
        len,
    })
}
#[test]
fn separate_commands_without_input() {
    let tree = Tree::new("separate");
    let p = tree.0.join("1-13.2.2");
    setup(&p, LCD);
    check_port(&p, "1-13.2.2", LCD).unwrap();
    assert!(check_port(&p, "1-13.2.1", LCD).is_err());
    assert!(check_port(&p, "1-13.2.2", MON).is_err());
    monitor(&p, fake).unwrap();
    assert_eq!(id(&p), Some(MON));
    assert!(!p.join("completed").exists());
    check_port(&p, "1-13.2.2", MON).unwrap();
    restore(&p, fake).unwrap();
    assert_eq!(id(&p), Some(LCD));
    assert!(p.join("completed").is_file())
}

fn off_mock(p: &Path, want: Id) -> Result<Control> {
    if want == MON {
        return fake(p, want);
    }
    let (a, b) = UnixDatagram::pair()?;
    let root = p.to_path_buf();
    thread::spawn(move || {
        b.set_read_timeout(Some(Duration::from_secs(3))).unwrap();
        let mut f = [0u8; 1024];
        assert_eq!(b.recv(&mut f).unwrap(), 1024);
        assert_eq!(&f[..2], &[1, 0x22]);
        b.send(&props("LCD10-HD")).unwrap();
        for n in 0..3 {
            assert_eq!(b.recv(&mut f).unwrap(), 1024);
            fs::write(root.join(format!("write{n}")), f).unwrap();
        }
    });
    Ok(Control {
        file: File::from(OwnedFd::from(a)),
        len: 1024,
    })
}
#[test]
fn shutdown_from_both_modes() {
    for mode in [LCD, MON] {
        let t = Tree::new("shutdown");
        let p = t.0.join("1-13.2.2");
        setup(&p, mode);
        fs::write(p.join("product"), "LCD10-HD").unwrap();
        fs::write(p.join("bcdDevice"), "0200").unwrap();
        shutdown_panel(&p, off_mock).unwrap();
        assert_eq!(id(&p), Some(LCD));
        assert_eq!(p.join("completed").exists(), mode == MON);
        let read = |n| fs::read(p.join(format!("write{n}"))).unwrap();
        assert_eq!(read(0)[10..20], [9, 0, 0, 0, 2, 0, 255, 0, 0, 0]);
        assert_eq!(read(1)[..9], [1, 48, 0, 1, 0, 1, 0, 0, 0]);
        assert!(read(1)[136..184]
            .chunks_exact(4)
            .all(|c| c == [255, 0, 0, 0]));
        assert_eq!(
            read(2)[..20],
            [1, 42, 0, 0, 0, 0, 0, 0, 0, 0, 9, 0, 0, 0, 2, 4, 255, 0, 0, 0]
        );
    }
}
#[test]
fn shutdown_rejects_other_devices() {
    fn forbidden(_: &Path, _: Id) -> Result<Control> {
        panic!("unexpected HID open")
    }
    let t = Tree::new("wrong");
    let p = t.0.join("1-1");
    setup(&p, (0x416, 0x737f));
    assert!(shutdown_panel(&p, forbidden).is_err());
    setup(&p, LCD);
    fs::write(p.join("product"), "LCD6-HD").unwrap();
    assert!(shutdown_panel(&p, forbidden).is_err());
}
#[test]
fn old_module_blocked() {
    let t = Tree::new("module");
    assert!(check_driver(&t.0).is_err());
    fs::write(t.0.join("version"), "0.7.1").unwrap();
    assert!(check_driver(&t.0).is_err());
    fs::write(t.0.join("version"), "0.7.2\n").unwrap();
    check_driver(&t.0).unwrap();
}
