//! EX6 Max reports for the two firmware variants confirmed in the field.
//! All offsets include the HID report ID. The layout header deliberately
//! leaves the standard payload-length field at zero.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Device {
    Lcd,
    Hub,
    Monitor,
}
use Device::*;

impl Device {
    pub fn id(self) -> (u16, u16) {
        match self {
            Lcd => (0x1f3a, 0x6504),
            Hub => (0x0416, 0x737f),
            Monitor => (0x33c3, 0x0e05),
        }
    }
    pub fn interface(self) -> u8 {
        if self == Hub {
            2
        } else {
            1
        }
    }
    pub fn sizes(self) -> Option<(usize, usize)> {
        match self {
            Lcd => Some((512, 1024)),
            Hub => Some((64, 64)),
            Monitor => None,
        }
    }
    pub fn name(self) -> &'static str {
        match self {
            Lcd => "LCD10-HD",
            Hub => "NexLinq Hub V3",
            Monitor => "LCD10-HD / monitor mode (scan only)",
        }
    }
    pub fn request(self) -> Option<Vec<u8>> {
        let mut bytes = vec![0; self.sizes()?.1];
        bytes[0] = 1;
        bytes[1] = if self == Lcd { 0x22 } else { 0x9d };
        Some(bytes)
    }
    pub fn parse_info(self, buf: &[u8]) -> Option<String> {
        let (start, len) = match self {
            Lcd if buf.starts_with(&[1, 0x22]) && buf.get(6..9)? == [0, 0, 0] => (
                11,
                u16::from_be_bytes([*buf.get(9)?, *buf.get(10)?]) as usize,
            ),
            Hub if buf.starts_with(&[1, 0x9d]) && buf.get(3..5)? == [0, 0] => {
                (6, *buf.get(5)? as usize)
            }
            _ => return None,
        };
        let text =
            String::from_utf8_lossy(buf.get(start..start + len)?).replace(['\0', '\u{f8f5}'], "");
        let fields: Vec<_> = text.split(',').skip(3).take(3).map(str::trim).collect();
        if fields.len() != 3 || fields[1].is_empty() || fields[2].is_empty() {
            return None;
        }
        Some(
            fields
                .join(" ")
                .chars()
                .filter(|c| !c.is_control())
                .collect(),
        )
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Sample {
    pub cpu: u8,
    pub gpu: u8,
    pub load: u8,
}

pub type Frame = [u8; 1024];
pub fn telemetry(s: Sample, ts: u32) -> Frame {
    let mut f = [0; 1024];
    f[..2].copy_from_slice(&[1, 0x21]);
    f[10] = 148;
    f[11..15].copy_from_slice(&ts.to_be_bytes());
    f[21] = s.cpu;
    f[22] = s.gpu;
    f[72] = s.load;
    f
}

pub fn config(brightness: u8) -> Frame {
    let mut f = [0; 1024];
    f[..2].copy_from_slice(&[1, 0x2a]);
    f[10..20].copy_from_slice(&[9, 0, brightness, 0, 2, 0, 255, 10, 17, 27]);
    f
}
#[cfg(test)]
fn widgets() -> Vec<Frame> {
    layout("cpu,load,gpu", None).unwrap()
}
#[cfg(test)]
pub fn layout(list: &str, colors: Option<&str>) -> std::io::Result<Vec<Frame>> {
    layout_for(list, colors, None)
}

// Slot order is defined by the LCD10-HD firmware. Types and coordinates
// only affect the preview; packet byte 5 selects the hardware layout.
pub fn layout_for(
    list: &str,
    colors: Option<&str>,
    grid: Option<u8>,
) -> std::io::Result<Vec<Frame>> {
    use std::io::Error;
    let ids = list
        .split(',')
        .map(|s| match s.trim() {
            "cpu" => Ok(1u8),
            "gpu" => Ok(2),
            "cpu-load" => Ok(27),
            "load" | "gpu-load" => Ok(30),
            "ram" => Ok(42),
            name => match name.strip_prefix("fan").and_then(|n| n.parse::<u8>().ok()) {
                Some(v @ 1..=7) => Ok(6 + v),
                _ => Err(Error::other(format!("Unknown widget {name}"))),
            },
        })
        .collect::<std::io::Result<Vec<_>>>()?;
    const SLOTS: [usize; 10] = [1, 8, 5, 6, 4, 7, 6, 3, 6, 3];
    let layout = grid.unwrap_or(match ids.len() {
        3 => 10,
        8 => 2,
        _ => 0,
    });
    if !(1..=10).contains(&layout) || ids.len() != SLOTS[(layout - 1) as usize] {
        return Err(Error::other("Widget count does not match LCD layout"));
    }
    let count = ids.len() as u8;
    let mut accents = [
        0xff38cdfau32,
        0xff5fe6ac,
        0xffffa45e,
        0xffe98bea,
        0xffa995ff,
        0xffff7183,
        0xff67e8f9,
        0xfffcd34d,
    ];
    if let Some(colors) = colors {
        let values = colors
            .split(',')
            .map(crate::lighting::rgb)
            .collect::<std::io::Result<Vec<_>>>()?;
        if values.len() != ids.len() {
            return Err(Error::other("Supply one color per widget"));
        }
        for (&[r, g, b], c) in values.iter().zip(&mut accents) {
            *c = u32::from_be_bytes([255, r, g, b])
        }
    }
    Ok(ids
        .into_iter()
        .enumerate()
        .map(|(i, source)| {
            let accent = accents[i];
            let mut f = [0; 1024];
            f[..9].copy_from_slice(&[1, 0x30, 0, count, i as u8, layout, 0, 0, i as u8]);
            let data = &mut f[11..];
            data[..6].copy_from_slice(&[2, 0, 2, source, 1, 1]);
            data[13] = 80;
            data[15] = 1;
            if (7..=13).contains(&source) {
                data[6..8].copy_from_slice(&3000u16.to_be_bytes());
                data[12..14].copy_from_slice(&1800u16.to_be_bytes());
            }
            let palette = [
                0xfff1f5fa, 0, accent, 0xff29374b, accent, accent, 0, 0, 0, 0, accent, accent,
            ];
            for (dst, c) in data[125..].chunks_exact_mut(4).zip(palette) {
                dst.copy_from_slice(&c.to_be_bytes());
            }
            f
        })
        .collect())
}
pub fn extend(f: &mut Frame, s: &crate::sensors::System) {
    let p = &mut f[11..];
    p[56] = s.busy;
    p[82..84].copy_from_slice(&s.used);
    p[89..91].copy_from_slice(&s.total);
    for (i, rpm) in s.fans.iter().enumerate() {
        p[16 + i * 2..18 + i * 2].copy_from_slice(&rpm.unwrap_or(0).to_be_bytes());
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn python_requests() {
        assert_eq!(
            Lcd.request().unwrap(),
            include_bytes!("../tests/fixtures/lcd.bin").as_slice()
        );
        assert_eq!(
            Hub.request().unwrap(),
            include_bytes!("../tests/fixtures/hub.bin").as_slice()
        );
        assert_eq!(Monitor.request(), None);
    }
    #[test]
    fn python_layout() {
        assert_eq!(&config(70), include_bytes!("../tests/fixtures/config.bin"));
        let frames = widgets();
        assert_eq!(&frames[0], include_bytes!("../tests/fixtures/cpu.bin"));
        assert_eq!(&frames[1], include_bytes!("../tests/fixtures/load.bin"));
        assert_eq!(&frames[2], include_bytes!("../tests/fixtures/gpu.bin"));
    }
    #[test]
    fn python_telemetry() {
        assert_eq!(
            &telemetry(
                Sample {
                    cpu: 54,
                    load: 31,
                    gpu: 43
                },
                0x63811425
            ),
            include_bytes!("../tests/fixtures/sample.bin")
        );
    }
    #[test]
    fn info_checks() {
        for (model, start, body, want) in [
            (
                Lcd,
                11,
                "a,b,c,FDT,LCD10-HD,V1.0.0.3",
                "FDT LCD10-HD V1.0.0.3",
            ),
            (
                Hub,
                6,
                "a,b,c,PH,NexLinqHUBV3,V1.00.01",
                "PH NexLinqHUBV3 V1.00.01",
            ),
        ] {
            let mut b = model.request().unwrap();
            b[start - 1] = body.len() as u8;
            b[start..start + body.len()].copy_from_slice(body.as_bytes());
            assert_eq!(model.parse_info(&b).as_deref(), Some(want));
            for n in 0..start + body.len() {
                assert_eq!(model.parse_info(&b[..n]), None)
            }
            b[3 + (start == 11) as usize * 3] = 1;
            assert_eq!(model.parse_info(&b), None)
        }
    }
}

#[cfg(test)]
mod extended_tests {
    use super::*;
    #[test]
    fn layout_and_telemetry() {
        let frames = layout("cpu,cpu-load,gpu,load,ram,fan1,fan4,fan7", None).unwrap();
        assert_eq!(frames.len(), 8);
        for (i, f) in frames.iter().enumerate() {
            assert_eq!(&f[..9], &[1, 48, 0, 8, i as u8, 2, 0, 0, i as u8]);
            assert_eq!(f[14], [1, 27, 2, 30, 42, 7, 10, 13][i]);
        }
        let mut stats = crate::sensors::System {
            busy: 74,
            used: [22, 16],
            total: [63, 84],
            ..Default::default()
        };
        stats.fans[6] = Some(2896);
        let mut f = [0; 1024];
        extend(&mut f, &stats);
        assert_eq!(&f[39..41], &2896u16.to_be_bytes());
        assert_eq!(f[67], 74);
        assert_eq!(&f[93..95], &[22, 16]);
        assert_eq!(&f[100..102], &[63, 84])
    }
    #[test]
    fn all_hardware_layouts() {
        for (i, n) in [1, 8, 5, 6, 4, 7, 6, 3, 6, 3].into_iter().enumerate() {
            let list = vec!["cpu"; n].join(",");
            let id = i as u8 + 1;
            let frames = layout_for(&list, None, Some(id)).unwrap();
            assert_eq!(frames.len(), n);
            for (j, f) in frames.iter().enumerate() {
                assert_eq!(f[..9], [1, 48, 0, n as u8, j as u8, id, 0, 0, j as u8]);
            }
            assert!(layout_for(&(list + ",ram"), None, Some(id)).is_err());
        }
        for id in [0, 11, 255] {
            assert!(layout_for("cpu", None, Some(id)).is_err())
        }
    }
    #[test]
    fn reject_invalid() {
        assert!(layout("cpu,gpu", None).is_err());
        assert!(layout("fan8,cpu,gpu", None).is_err());
        assert!(layout("cpu,gpu,load", Some("000000")).is_err())
    }
}
