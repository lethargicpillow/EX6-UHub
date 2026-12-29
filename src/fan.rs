// PortMaster.SetPortData, Hub V3 port 0. Keep USB I/O out of this state machine.
use std::io;
pub const TRIP: u8 = 80;
pub const CLEAR: u8 = 70;
pub const COOL_MS: u64 = 10_000;
pub const FULL: Curve = Curve {
    source: 0,
    xy: [0, 100, 45, 100, 65, 100, 80, 100, 100, 100],
};
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Curve {
    pub source: u8,
    xy: [u8; 10],
}
impl Curve {
    pub fn parse(line: &str) -> io::Result<Self> {
        let invalid = || io::Error::other("Invalid fan curve: minimum 40%, 100% by 80 C");
        let fields = line
            .split_whitespace()
            .map(|s| s.parse::<u8>().map_err(|_| invalid()))
            .collect::<io::Result<Vec<_>>>()?;
        let [source, mode, xy @ ..] = fields.as_slice() else {
            return Err(invalid());
        };
        if *source > 3
            || *mode > 3
            || xy.len() != 10
            || xy[0] != 0
            || xy[1] < 40
            || xy[6..] != [TRIP, 100, 100, 100]
            || xy.iter().any(|&v| v > 100)
            || (0..4).any(|i| xy[2 * i] >= xy[2 * i + 2] || xy[2 * i + 1] > xy[2 * i + 3])
        {
            return Err(invalid());
        }
        Ok(Self {
            source: *source,
            xy: xy.try_into().unwrap(),
        })
    }
    pub fn packet(self) -> [u8; 64] {
        let mut packet = [0; 64];
        // Always use Custom, including for presets, so firmware gets the exact points.
        packet[..8].copy_from_slice(&[1, 0x81, 0, 0, 0, 12, (self.source << 6) | 20, 3]);
        packet[8..18].copy_from_slice(&self.xy);
        packet
    }
    pub fn target(self, cpu: u8, gpu: u8) -> u8 {
        let t = match self.source {
            0 => cpu,
            1 => gpu,
            2 => cpu.max(gpu),
            _ => return 40,
        };
        for i in (0..8).step_by(2) {
            let [a, b, x, y] = self.xy[i..i + 4] else {
                unreachable!()
            };
            if t <= x {
                return b + (((t - a) as u16 * (y - b) as u16) / (x - a) as u16) as u8;
            }
        }
        100
    }
}
#[derive(Clone, Copy, Debug)]
pub struct Feedback {
    pub board: bool,
    pub rpm: u16,
    pub pwm: u8,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum State {
    Spinup,
    Tracking,
    Hot,
    Fault,
    Manual,
}
pub struct Guard {
    pub state: State,
    pub profile: Curve,
    pub peak: u16,
    since: u64,
    cool: Option<u64>,
    bad: Option<u64>,
    confirmed: u8,
}
impl Guard {
    pub fn new(profile: Curve) -> Self {
        Self {
            state: State::Spinup,
            profile,
            peak: 0,
            since: 0,
            cool: None,
            bad: None,
            confirmed: 0,
        }
    }
    pub fn active(&self) -> Curve {
        if self.state == State::Tracking {
            self.profile
        } else {
            FULL
        }
    }
    pub fn change(&mut self, now: u64, state: State) {
        if self.state != state {
            // Never restart the full-speed response deadline while already at full speed.
            if self.state == State::Tracking || state == State::Tracking {
                self.since = now;
                self.confirmed = 0
            }
            self.state = state;
            self.cool = None;
            self.bad = None;
        }
    }
    pub fn thermal(&mut self, now: u64, cpu: Option<u8>, gpu: Option<u8>) {
        if self.state == State::Fault {
            return;
        }
        if cpu.is_none() || (matches!(self.profile.source, 1 | 2) && gpu.is_none() && now >= 2500) {
            self.change(now, State::Fault);
            return;
        }
        if self.state == State::Manual {
            return;
        }
        let hottest = cpu.unwrap().max(gpu.unwrap_or(0));
        if hottest >= TRIP {
            self.change(now, State::Hot);
            self.cool = None;
        } else if self.state == State::Hot {
            if hottest > CLEAR {
                self.cool = None
            } else if now - *self.cool.get_or_insert(now) >= COOL_MS && self.confirmed >= 2 {
                self.change(now, State::Tracking);
            }
        }
    }
    // Only fresh responses to new polls count. No retries can extend a fault deadline.
    pub fn feedback(&mut self, now: u64, f: Feedback, target: u8) -> io::Result<()> {
        if self.state != State::Tracking {
            let min_rpm = 1000.max(self.peak * 3 / 4);
            let speed_ok = !f.board && f.pwm >= 98 && f.rpm >= min_rpm;
            if speed_ok {
                self.peak = self.peak.max(f.rpm);
                self.confirmed = self.confirmed.saturating_add(1);
                self.bad = None;
                if self.state == State::Spinup && self.confirmed >= 2 && now >= 2500 {
                    self.change(now, State::Tracking)
                }
            } else {
                self.confirmed = 0;
                let start = if self.peak == 0 {
                    self.since
                } else {
                    *self.bad.get_or_insert(now)
                };
                if now - start >= if f.board || f.pwm < 98 { 1500 } else { 4000 } {
                    return Err(io::Error::other("Full speed not confirmed. Check fan RPM and motherboard control immediately."));
                }
            }
            return Ok(());
        }
        let low_rpm = f.rpm < 350.max((self.peak as u32 * target as u32 * 55 / 10000) as u16);
        let mismatch =
            f.board != (self.profile.source == 3) || f.pwm.saturating_add(8) < target || low_rpm;
        if mismatch {
            if f.pwm < 30 || f.rpm < 300 || now - *self.bad.get_or_insert(now) >= 1500 {
                self.change(now, State::Fault)
            }
        } else {
            self.bad = None
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn curve(src: u8, mode: u8) -> Curve {
        Curve::parse(&format!("{src} {mode} 0 40 45 50 65 75 80 100 100 100")).unwrap()
    }
    const FAST: Feedback = Feedback {
        board: false,
        rpm: 2000,
        pwm: 100,
    };
    const STUCK: Feedback = Feedback {
        board: false,
        rpm: 200,
        pwm: 10,
    };
    fn running(src: u8, mode: u8) -> Guard {
        let mut g = Guard::new(curve(src, mode));
        assert_eq!(g.active(), FULL);
        for t in [500, 1000, 1500, 2000, 2500] {
            g.feedback(t, FAST, 100).unwrap()
        }
        assert_eq!(g.state, State::Tracking);
        g
    }
    #[test]
    fn trip_beats_every_source_and_mode() {
        for src in 0..4 {
            for mode in 0..4 {
                for cpu in [80, 90, 100, 105] {
                    let mut g = running(src, mode);
                    g.thermal(3000, Some(cpu), Some(36));
                    assert_eq!(g.state, State::Hot);
                    assert_eq!(
                        g.active().packet()[..18],
                        [1, 129, 0, 0, 0, 12, 20, 3, 0, 100, 45, 100, 65, 100, 80, 100, 100, 100]
                    );
                    g.feedback(3250, STUCK, 100).unwrap();
                    assert!(g.feedback(4750, STUCK, 100).is_err());
                }
            }
        }
    }
    #[test]
    fn hot_hysteresis() {
        let mut g = running(0, 0);
        g.thermal(3000, Some(43), Some(81));
        g.feedback(3600, FAST, 100).unwrap();
        g.feedback(4500, FAST, 100).unwrap();
        for (t, c) in [(5000, 68), (12500, 71), (13000, 70), (22999, 70)] {
            g.thermal(t, Some(c), Some(40));
            assert_eq!(g.active(), FULL)
        }
        g.thermal(23000, Some(70), Some(40));
        assert_eq!(g.state, State::Tracking);
    }
    #[test]
    fn bad_sensor_latches_full() {
        for (c, gpu) in [(None, Some(50)), (Some(51), None)] {
            let mut g = running(2, 1);
            g.thermal(3200, c, gpu);
            g.thermal(20000, Some(20), Some(20));
            assert_eq!(g.state, State::Fault);
            assert_eq!(g.active(), FULL)
        }
    }
    #[test]
    fn reject_stuck_rpm_even_if_pwm_reads_full() {
        let mut g = Guard::new(curve(0, 0));
        for i in 0..8 {
            g.feedback(i * 500, Feedback { pwm: 100, ..STUCK }, 100)
                .unwrap()
        }
        assert!(g
            .feedback(4000, Feedback { pwm: 100, ..STUCK }, 100)
            .is_err());
    }
    #[test]
    fn never_track_when_already_hot() {
        let mut g = Guard::new(curve(3, 0));
        g.thermal(0, Some(100), Some(40));
        for i in 0..8 {
            g.feedback(i * 500, FAST, 100).unwrap();
            assert_eq!(g.active(), FULL)
        }
    }
    #[test]
    fn stalled_and_wrong_source() {
        for f in [STUCK, Feedback { rpm: 0, ..FAST }] {
            let mut g = running(0, 1);
            g.feedback(2800, f, 55).unwrap();
            assert_eq!(g.state, State::Fault)
        }
        let mut g = running(3, 1);
        g.feedback(2800, FAST, 40).unwrap();
        g.feedback(4400, FAST, 40).unwrap();
        assert_eq!(g.state, State::Fault);
    }
    #[test]
    fn interpolation_and_limits() {
        assert_eq!(curve(0, 1).target(55, 70), 62);
        assert_eq!(curve(1, 1).target(55, 65), 75);
        assert_eq!(curve(2, 1).target(80, 40), 100);
        for l in [
            "",
            "2 1 0 10 50 40 70 60 80 100 100 100",
            "4 1 0 40 50 40 70 60 80 100 100 100",
            "1 2 0 40 65 40 65 60 80 100 100 100",
            "1 2 0 40 60 60 75 80 90 100 100 100",
        ] {
            assert!(Curve::parse(l).is_err())
        }
    }
}
