//! Hub V3, PortMaster.SetLightInfo. Never send fan curves or PWM.
use std::io;
pub type Color = [u8; 3];
pub fn rgb(s: &str) -> io::Result<Color> {
    let s = s.strip_prefix('#').unwrap_or(s);
    if s.len() != 6 || !s.bytes().all(|n| n.is_ascii_hexdigit()) {
        return Err(io::Error::other("Expected RRGGBB"));
    }
    let [_, r, g, b] = u32::from_str_radix(s, 16).unwrap().to_be_bytes();
    Ok([r, g, b])
}
pub fn reports(zone: &str, effect: &str, level: u8) -> io::Result<Vec<[u8; 64]>> {
    let ports: &[u8] = match zone {
        "all" | "sync" => &[0, 1, 2, 3],
        "fans" => &[0],
        "bars" => &[1, 2, 3],
        "top" => &[1],
        "middle" => &[2],
        "bottom" => &[3],
        _ => {
            return Err(io::Error::other(
                "Zone: all / sync / bars / fans / top / middle / bottom",
            ))
        }
    };
    if level > 100 {
        return Err(io::Error::other("LED brightness must be 0..100"));
    }
    let invalid = || io::Error::other("Effect syntax: name:hex,hex@speed,direction");
    let (effect, speed, direction) = if let Some((effect, opt)) = effect.split_once('@') {
        let (a, b) = opt.split_once(',').ok_or_else(invalid)?;
        let speed = a.parse::<u8>().map_err(|_| invalid())?;
        let dir = b.parse::<u8>().map_err(|_| invalid())?;
        if !(1..=3).contains(&speed) || dir > 1 {
            return Err(invalid());
        }
        (effect, speed, dir)
    } else {
        (effect, 2, 1)
    };
    let (mode, on, colors) = match effect {
        "off" => (2, false, vec![[0, 0, 0]]),
        "board" => (1, true, vec![]),
        "rainbow" => (
            3,
            true,
            vec![
                [255, 0, 0],
                [255, 200, 0],
                [255, 255, 0],
                [0, 255, 0],
                [0, 255, 255],
                [0, 0, 255],
                [200, 0, 255],
                [255, 0, 200],
            ],
        ),
        _ => {
            if let Some((kind, values)) = effect.split_once(':') {
                let mode = match kind {
                    "breathe" => 4,
                    "wave" => 5,
                    "duo" => 6,
                    "fade" => 7,
                    "meteor" => 8,
                    _ => return Err(invalid()),
                };
                let palette = values.split(',').map(rgb).collect::<io::Result<Vec<_>>>()?;
                if !(1..=8).contains(&palette.len()) || mode == 6 && palette.len() != 2 {
                    return Err(invalid());
                }
                (mode, true, palette)
            } else {
                (2, true, vec![rgb(effect)?])
            }
        }
    };
    Ok(ports
        .iter()
        .map(|&port| {
            let mut f = [0; 64];
            f[..12].copy_from_slice(&[
                1,
                0x65,
                0,
                0,
                0,
                39,
                port | ((on as u8) << 7) | (u8::from(zone == "sync" && port != 0) << 6),
                mode,
                level,
                speed,
                direction,
                colors.len() as u8,
            ]);
            for (pixel, &[r, g, b]) in f[12..44].chunks_exact_mut(4).zip(&colors) {
                pixel.copy_from_slice(&[b, r, g, 0])
            }
            f[44] = [39, 81, 21, 21][port as usize];
            f
        })
        .collect())
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn vendor_fields() {
        let frames = reports("all", "12ab34", 60).unwrap();
        assert_eq!(frames.len(), 4);
        for (i, p) in frames.iter().enumerate() {
            assert_eq!(
                &p[..16],
                &[
                    1,
                    101,
                    0,
                    0,
                    0,
                    39,
                    128 + i as u8,
                    2,
                    60,
                    2,
                    1,
                    1,
                    0x34,
                    0x12,
                    0xab,
                    0
                ]
            );
            assert_eq!(p[44], [39, 81, 21, 21][i]);
            assert_eq!(p[45..], [0; 19])
        }
    }
    #[test]
    fn sync_mode() {
        let frames = reports("sync", "FF0000", 50).unwrap();
        assert_eq!(
            frames.iter().map(|f| f[6]).collect::<Vec<_>>(),
            [128, 193, 194, 195]
        );
    }
    #[test]
    fn moving() {
        for (effect, id) in [("wave", 5), ("duo", 6), ("fade", 7), ("meteor", 8)] {
            let f = reports("bars", &format!("{effect}:FF7700,0123AB@3,0"), 65).unwrap();
            assert_eq!(f.len(), 3);
            assert_eq!(
                f[0][7..20],
                [id, 65, 3, 0, 2, 0, 255, 119, 0, 171, 1, 35, 0]
            );
        }
        for bad in [
            "wave:111111@4,1",
            "duo:FFFFFF",
            "fade:",
            "meteor:000000@1,2",
            "wave:aa1111,aa1111,aa1111,aa1111,aa1111,aa1111,aa1111,aa1111,aa1111",
        ] {
            assert!(reports("top", bad, 70).is_err())
        }
    }
    #[test]
    fn effects() {
        assert_eq!(reports("bars", "off", 80).unwrap()[2][6], 3);
        assert_eq!(reports("fans", "board", 100).unwrap()[0][7], 1);
        assert_eq!(reports("middle", "rainbow", 80).unwrap()[0][11], 8);
        assert!(reports("left", "off", 100).is_err());
        assert!(reports("all", "ffffff", 101).is_err());
        assert!(rgb("12345☃").is_err())
    }
}
