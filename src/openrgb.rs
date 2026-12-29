//! Local OpenRGB SDK device (protocol v3). One logical LED per physical zone.
//! The network side may supply RGB samples, never HID reports.
use crate::lighting::{self, Color};
use std::{
    io::{self, Error, Read, Write},
    net::TcpListener,
    sync::{Arc, Mutex},
    thread,
    time::Duration,
};
const ZONES: [&str; 4] = ["Fans", "Top", "Middle", "Bottom"];
#[derive(Default, Clone)]
struct State {
    colors: [Color; 4],
    changed: [bool; 4],
}
#[derive(Clone, Default)]
pub struct Bridge(Arc<Mutex<State>>);
fn put(s: &mut Vec<u8>, n: u32) {
    s.extend(n.to_le_bytes())
}
fn short(s: &mut Vec<u8>, n: u16) {
    s.extend(n.to_le_bytes())
}
fn name(s: &mut Vec<u8>, v: &str) {
    short(s, v.len() as u16 + 1);
    s.extend(v.as_bytes());
    s.push(0)
}
fn word(b: &[u8]) -> u32 {
    u32::from_le_bytes(b[..4].try_into().unwrap())
}
pub(crate) fn describe(ver: u32, colors: [Color; 4]) -> Vec<u8> {
    let mut d = vec![0; 4];
    put(&mut d, 15);
    name(&mut d, "Phanteks EX6 Max");
    if ver >= 1 {
        name(&mut d, "Phanteks")
    }
    for v in [
        "NexLinq Hub V3 - four zones",
        env!("CARGO_PKG_VERSION"),
        "EX6-HUB-V3",
        "USB: 0416:737f",
    ] {
        name(&mut d, v)
    }
    short(&mut d, 1);
    put(&mut d, 0);
    name(&mut d, "Direct");
    for x in [0, 32, 0, 0] {
        put(&mut d, x)
    }
    if ver >= 3 {
        put(&mut d, 0);
        put(&mut d, 0)
    }
    for x in [0, 0, 0] {
        put(&mut d, x)
    }
    if ver >= 3 {
        put(&mut d, 0)
    }
    put(&mut d, 0);
    put(&mut d, 1);
    short(&mut d, 0);
    short(&mut d, 4);
    for v in ZONES {
        name(&mut d, v);
        for x in [0, 1, 1, 1] {
            put(&mut d, x)
        }
        short(&mut d, 0)
    }
    short(&mut d, 4);
    for (i, v) in ZONES.iter().enumerate() {
        name(&mut d, v);
        put(&mut d, i as u32)
    }
    short(&mut d, 4);
    for c in colors {
        d.extend(c);
        d.push(0)
    }
    let len = d.len() as u32;
    d[..4].copy_from_slice(&len.to_le_bytes());
    d
}
impl State {
    fn update(&mut self, code: u32, b: &[u8]) -> bool {
        let (start, values) = match code {
            1050 if b.len() == 22 && word(b) == 22 && b[4..6] == [4, 0] => (0, &b[6..]),
            1051 if b.len() == 14 && word(b) == 14 && b[8..10] == [1, 0] => {
                (word(&b[4..]) as usize, &b[10..])
            }
            1052 if b.len() == 8 => (word(b) as usize, &b[4..]),
            _ => return false,
        };
        if start >= 4 {
            return false;
        }
        for (i, c) in values.chunks_exact(4).enumerate() {
            let j = start + i;
            self.colors[j].copy_from_slice(&c[..3]);
            self.changed[j] = true;
        }
        true
    }
}
fn header(dev: u32, code: u32, size: u32) -> Vec<u8> {
    let mut h = b"ORGB".to_vec();
    for x in [dev, code, size] {
        put(&mut h, x)
    }
    h
}
impl Bridge {
    pub fn start() -> io::Result<Self> {
        let listener = TcpListener::bind(("127.0.0.1", 6743))
            .map_err(|e| Error::other(format!("OpenRGB · 127.0.0.1:6743 · {e}")))?;
        let shared = Self::default();
        let endpoint = shared.clone();
        thread::spawn(move || {
            for mut stream in listener.incoming().flatten() {
                let _ = stream.set_nodelay(true);
                let _ = stream.set_write_timeout(Some(Duration::from_secs(3)));
                println!("OpenRGB · клиент подключён");
                let _ = endpoint.serve(&mut stream);
                println!("OpenRGB · клиент отключён, ожидаю на 127.0.0.1:6743");
            }
        });
        println!("OpenRGB · подключись как клиент к 127.0.0.1:6743");
        Ok(shared)
    }
    fn serve(&self, s: &mut (impl Read + Write)) -> io::Result<()> {
        let mut version = 0;
        loop {
            let mut h = [0; 16];
            s.read_exact(&mut h)?;
            let dev = word(&h[4..]);
            let code = word(&h[8..]);
            let n = word(&h[12..]) as usize;
            if h[..4] != *b"ORGB" || n > 4096 {
                return Err(Error::other("Invalid SDK packet"));
            }
            let mut b = vec![0; n];
            s.read_exact(&mut b)?;
            let data = match code {
                40 if n == 4 => {
                    version = word(&b).min(3);
                    3u32.to_le_bytes().to_vec()
                }
                0 if n == 0 => 1u32.to_le_bytes().to_vec(),
                1 if dev == 0 && (n == 0 || n == 4) => describe(
                    if n == 4 { word(&b).min(3) } else { version },
                    self.0.lock().unwrap().colors,
                ),
                150 => vec![6, 0, 0, 0, 0, 0],
                1050..=1052 if dev == 0 => {
                    if !self.0.lock().unwrap().update(code, &b) {
                        return Err(Error::other("Invalid color packet"));
                    }
                    continue;
                }
                _ => continue,
            };
            s.write_all(&header(dev, code, data.len() as u32))?;
            s.write_all(&data)?;
        }
    }
    pub fn pending(&self, level: u8) -> io::Result<Vec<[u8; 64]>> {
        let mut state = self.0.lock().unwrap();
        let mut frames = vec![];
        for (i, z) in ["fans", "top", "middle", "bottom"].iter().enumerate() {
            if state.changed[i] {
                let [r, g, b] = state.colors[i];
                frames.extend(lighting::reports(
                    z,
                    &format!("{r:02x}{g:02x}{b:02x}"),
                    level,
                )?);
                state.changed[i] = false
            }
        }
        Ok(frames)
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn sdk_client() {
        use std::os::unix::net::UnixStream;
        let (mut client, mut server) = UnixStream::pair().unwrap();
        client
            .set_read_timeout(Some(Duration::from_secs(2)))
            .unwrap();
        let bridge = Bridge::default();
        let worker = bridge.clone();
        let t = thread::spawn(move || {
            let _ = worker.serve(&mut server);
        });
        for (code, data) in [
            (40, 6u32.to_le_bytes().to_vec()),
            (0, vec![]),
            (1, 3u32.to_le_bytes().to_vec()),
        ] {
            client
                .write_all(&header(0, code, data.len() as u32))
                .unwrap();
            client.write_all(&data).unwrap();
            let mut h = [0; 16];
            client.read_exact(&mut h).unwrap();
            assert_eq!(word(&h[8..]), code);
            let mut reply = vec![0; word(&h[12..]) as usize];
            client.read_exact(&mut reply).unwrap();
            match code {
                40 => assert_eq!(word(&reply), 3),
                0 => assert_eq!(word(&reply), 1),
                _ => {
                    assert_eq!(word(&reply) as usize, reply.len());
                    assert_eq!(word(&reply[4..]), 15);
                    assert_eq!(
                        &reply[reply.len() - 18..],
                        [4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
                    )
                }
            }
        }
        client.write_all(&header(0, 1052, 8)).unwrap();
        client.write_all(&[2, 0, 0, 0, 12, 23, 34, 0]).unwrap();
        drop(client);
        t.join().unwrap();
        let p = bridge.pending(60).unwrap();
        assert_eq!(p.len(), 1);
        assert_eq!(p[0][6], 130);
        assert_eq!(p[0][12..16], [34, 12, 23, 0]);
        assert!(bridge.pending(60).unwrap().is_empty())
    }
    #[test]
    fn validation() {
        let mut s = State::default();
        assert!(!s.update(1052, &[4; 8]));
        assert!(!s.update(1050, &[0; 22]));
        assert!(s.update(
            1050,
            &[22, 0, 0, 0, 4, 0, 1, 2, 3, 0, 4, 5, 6, 0, 7, 8, 9, 0, 10, 11, 12, 0]
        ));
        assert!(s.update(1051, &[14, 0, 0, 0, 3, 0, 0, 0, 1, 0, 42, 27, 13, 0]));
        assert_eq!(s.colors, [[1, 2, 3], [4, 5, 6], [7, 8, 9], [42, 27, 13]]);
    }
}
