// PortMaster.SetPortData, Hub V3 port 0. No automatic application.
use std::io;
pub fn report(line: &str) -> io::Result<[u8; 64]> {
    let invalid = || io::Error::other("Check the input and the five curve points");
    let fields = line
        .split_whitespace()
        .map(|v| v.parse::<u8>().map_err(|_| invalid()))
        .collect::<io::Result<Vec<_>>>()?;
    let [source, mode, xy @ ..] = fields.as_slice() else {
        return Err(invalid());
    };
    if *source > 3
        || *mode > 3
        || xy.len() != 10
        || xy[0] != 0
        || xy[1] < 20
        || xy[6..] != [90, 100, 100, 100]
        || xy.iter().any(|&v| v > 100)
        || (0..4).any(|i| xy[2 * i] >= xy[2 * i + 2] || xy[2 * i + 1] > xy[2 * i + 3])
    {
        return Err(invalid());
    }
    let mut packet = [0; 64];
    packet[..8].copy_from_slice(&[1, 0x81, 0, 0, 0, 12, (*source << 6) | 20, *mode]);
    packet[8..18].copy_from_slice(xy);
    Ok(packet)
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn balanced() {
        let p = report("2 1 0 30 50 40 70 60 90 100 100 100").unwrap();
        assert_eq!(
            p[..18],
            [1, 129, 0, 0, 0, 12, 148, 1, 0, 30, 50, 40, 70, 60, 90, 100, 100, 100]
        );
        assert_eq!(p[18..], [0; 46]);
    }
    #[test]
    fn reject() {
        for line in [
            "",
            "2 1 0 10 50 40 70 60 90 100 100 100",
            "4 1 0 30 50 40 70 60 90 100 100 100",
            "2 1 0 30 70 40 70 60 90 100 100 100",
            "1 2 0 30 60 40 70 60 90 99 100 100",
        ] {
            assert!(report(line).is_err());
        }
    }
}
