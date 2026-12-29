use crate::{hid::Display, protocol::Frame};
use std::{
    fs, io,
    os::unix::fs::DirBuilderExt,
    path::{Path, PathBuf},
    process::Command,
};
struct Temp(PathBuf);
impl Drop for Temp {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}
pub fn encode(file: &str) -> io::Result<Vec<u8>> {
    unsafe extern "C" {
        fn geteuid() -> u32;
    }
    // SAFETY: geteuid has no arguments or preconditions.
    if unsafe { geteuid() } == 0 {
        return Err(io::Error::other(
            "Run media commands as a desktop user after installing the udev rule",
        ));
    }
    let input = Path::new(file).canonicalize()?;
    if !input.is_file() {
        return Err(io::Error::other("Expected a regular media file"));
    }
    let uuid = fs::read_to_string("/proc/sys/kernel/random/uuid")?;
    let path = std::env::temp_dir().join(format!("ex6-{}", uuid.trim()));
    fs::DirBuilder::new().mode(0o700).create(&path)?;
    let temp = Temp(path);
    let out = temp.0.join("image.jpg");
    let mut cmd = Command::new("/usr/bin/ffmpeg");
    cmd.args([
        "-nostdin",
        "-loglevel",
        "error",
        "-protocol_whitelist",
        "file",
        "-i",
    ])
    .arg(input)
    .args([
        "-an",
        "-sn",
        "-dn",
        "-map_metadata",
        "-1",
        "-vf",
        "scale=1600:720:force_original_aspect_ratio=increase,crop=1600:720,setsar=1",
    ]);
    cmd.args([
        "-frames:v",
        "1",
        "-pix_fmt",
        "yuvj420p",
        "-q:v",
        "3",
        "-update",
        "1",
    ]);
    let status = cmd
        .arg(&out)
        .status()
        .map_err(|e| io::Error::other(format!("ffmpeg: {e}")))?;
    if !status.success() {
        return Err(io::Error::other("ffmpeg conversion failed"));
    }
    let n = out.metadata()?.len() as usize;
    if n == 0 || n > 8388608 {
        return Err(io::Error::other("Empty or over 8 MiB after conversion"));
    }
    fs::read(out)
}
pub fn ack(reply: &[u8], page: usize) -> bool {
    reply.len() >= 9 && reply[6..9] == (page as u32).to_be_bytes()[1..]
}
fn header(f: &mut [u8], size: usize, page: usize) {
    f[2..6].copy_from_slice(&(size as u32).to_be_bytes());
    f[6..9].copy_from_slice(&(page as u32).to_be_bytes()[1..]);
}
fn jpeg_page(size: usize, i: usize, chunk: &[u8]) -> Frame {
    let mut f = [0; 1024];
    f[..2].copy_from_slice(&[1, 40]);
    header(&mut f, size, i);
    f[9..11].copy_from_slice(&((chunk.len() + 1) as u16).to_be_bytes());
    f[11] = 255;
    f[12..12 + chunk.len()].copy_from_slice(chunk);
    f
}
pub fn image(display: &mut Display, data: &[u8]) -> io::Result<()> {
    for (i, c) in data.chunks(1012).enumerate() {
        display.image_page(&jpeg_page(data.len(), i, c), i)?;
    }
    Ok(())
}
