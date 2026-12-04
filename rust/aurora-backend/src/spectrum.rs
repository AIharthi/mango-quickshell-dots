use std::f64::consts::PI;
use std::fs::{self, OpenOptions};
use std::io::{self, BufRead, BufReader, BufWriter, ErrorKind, Read, Write};
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

use crate::util::{runtime_dir, which};

const FFT_SIZE: usize = 512;
const SAMPLE_RATE_HZ: f64 = 22_050.0;
const MIN_FREQ_HZ: f64 = 45.0;
const MAX_FREQ_HZ: f64 = 9_000.0;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum BackendMode {
    Auto,
    Cava,
    Pcm,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct SpectrumArgs {
    bars: usize,
    fps: u64,
    backend: BackendMode,
    help: bool,
}

struct ChildGuard(Child);

impl Drop for ChildGuard {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

struct TempFileGuard(PathBuf);

impl Drop for TempFileGuard {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

pub fn cmd_spectrum(args: &[String]) -> Result<(), String> {
    let parsed = parse_args(args)?;
    if parsed.help {
        println!(
            "Usage: aurora-backend spectrum [--bars <4..32>] [--fps <10..60>] [--backend <auto|cava|pcm>]"
        );
        return Ok(());
    }

    match parsed.backend {
        BackendMode::Auto => {
            if which("cava").is_some() {
                match run_cava(parsed.bars, parsed.fps)? {
                    CavaOutcome::StreamEndedAfterFrames => return Ok(()),
                    CavaOutcome::FallbackNeeded => {}
                }
            }
            run_pcm_fft(parsed.bars, parsed.fps)
        }
        BackendMode::Cava => {
            if which("cava").is_none() {
                return Err("cava binary not found in PATH".to_string());
            }
            match run_cava(parsed.bars, parsed.fps)? {
                CavaOutcome::StreamEndedAfterFrames => Ok(()),
                CavaOutcome::FallbackNeeded => {
                    Err("cava failed to emit raw spectrum frames".to_string())
                }
            }
        }
        BackendMode::Pcm => run_pcm_fft(parsed.bars, parsed.fps),
    }
}

fn parse_args(args: &[String]) -> Result<SpectrumArgs, String> {
    let mut bars: usize = 16;
    let mut fps: u64 = 30;
    let mut backend = BackendMode::Auto;
    let mut help = false;

    let mut i = 0;
    while i < args.len() {
        let arg = args[i].as_str();
        match arg {
            "-h" | "--help" => {
                help = true;
                i += 1;
            }
            "--bars" => {
                i += 1;
                let val = args
                    .get(i)
                    .ok_or_else(|| "Missing value for --bars".to_string())?;
                let n: usize = val
                    .parse()
                    .map_err(|_| format!("Invalid --bars value '{val}'"))?;
                bars = n.clamp(4, 32);
                i += 1;
            }
            "--fps" => {
                i += 1;
                let val = args
                    .get(i)
                    .ok_or_else(|| "Missing value for --fps".to_string())?;
                let n: u64 = val
                    .parse()
                    .map_err(|_| format!("Invalid --fps value '{val}'"))?;
                fps = n.clamp(10, 60);
                i += 1;
            }
            "--backend" => {
                i += 1;
                let val = args
                    .get(i)
                    .ok_or_else(|| "Missing value for --backend".to_string())?;
                backend = match val.as_str() {
                    "auto" => BackendMode::Auto,
                    "cava" => BackendMode::Cava,
                    "pcm" => BackendMode::Pcm,
                    other => {
                        return Err(format!(
                            "Invalid --backend '{other}' (expected auto, cava, or pcm)"
                        ))
                    }
                };
                i += 1;
            }
            other => {
                return Err(format!("Unknown spectrum argument '{other}'"));
            }
        }
    }

    Ok(SpectrumArgs {
        bars,
        fps,
        backend,
        help,
    })
}

enum CavaOutcome {
    StreamEndedAfterFrames,
    FallbackNeeded,
}

fn cleanup_stale_cava_configs(rt: &Path) {
    let Ok(rd) = fs::read_dir(rt) else {
        return;
    };
    for ent in rd.flatten() {
        let name = ent.file_name().to_string_lossy().into_owned();
        if let Some(rest) = name
            .strip_prefix("aurora-cava-")
            .and_then(|s| s.strip_suffix(".conf"))
        {
            if let Ok(pid) = rest.parse::<u32>() {
                if pid != std::process::id() && !PathBuf::from(format!("/proc/{pid}")).exists() {
                    let _ = fs::remove_file(ent.path());
                }
            }
        }
    }
}

fn write_cava_config(bars: usize, fps: u64) -> Result<TempFileGuard, String> {
    let rt = runtime_dir();
    fs::create_dir_all(&rt).map_err(|e| format!("Failed creating runtime dir: {e}"))?;
    cleanup_stale_cava_configs(&rt);
    let cfg_path = rt.join(format!("aurora-cava-{}.conf", std::process::id()));
    let content = format!(
        "[general]\n\
         framerate = {fps}\n\
         bars = {bars}\n\
         autosens = 1\n\
         \n\
         [output]\n\
         method = raw\n\
         raw_target = /dev/stdout\n\
         data_format = ascii\n\
         ascii_max_range = 100\n\
         bar_delimiter = 44\n\
         frame_delimiter = 10\n\
         \n\
         [smoothing]\n\
         monstercat = 1\n\
         noise_reduction = 72\n"
    );
    let mut f = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(&cfg_path)
        .map_err(|e| format!("Failed writing temp cava config: {e}"))?;
    f.write_all(content.as_bytes())
        .map_err(|e| format!("Failed populating temp cava config: {e}"))?;
    Ok(TempFileGuard(cfg_path))
}

fn run_cava(bars: usize, fps: u64) -> Result<CavaOutcome, String> {
    let cfg_guard = write_cava_config(bars, fps)?;
    let Ok(child) = Command::new("cava")
        .arg("-p")
        .arg(&cfg_guard.0)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
    else {
        return Ok(CavaOutcome::FallbackNeeded);
    };

    let mut guard = ChildGuard(child);
    let Some(stdout_pipe) = guard.0.stdout.take() else {
        return Ok(CavaOutcome::FallbackNeeded);
    };

    let mut reader = BufReader::new(stdout_pipe);
    let out = io::stdout();
    let mut writer = BufWriter::new(out.lock());
    let mut line = String::new();
    let mut emitted_frames = 0u64;

    loop {
        line.clear();
        match reader.read_line(&mut line) {
            Ok(0) => break,
            Ok(_) => {
                if let Some(vals) = parse_cava_line(&line, bars) {
                    if !write_csv_frame(&mut writer, &vals)? {
                        return Ok(CavaOutcome::StreamEndedAfterFrames);
                    }
                    emitted_frames += 1;
                }
            }
            Err(e) if e.kind() == ErrorKind::Interrupted => continue,
            Err(_) => break,
        }
    }

    if emitted_frames > 0 {
        Ok(CavaOutcome::StreamEndedAfterFrames)
    } else {
        Ok(CavaOutcome::FallbackNeeded)
    }
}

fn spawn_pcm_capture() -> Result<ChildGuard, String> {
    if which("parec").is_some() {
        let child = Command::new("parec")
            .args([
                "--format=s16le",
                "--rate=22050",
                "--channels=1",
                "--latency-msec=30",
                "-d",
                "@DEFAULT_MONITOR@",
            ])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| format!("Failed starting parec: {e}"))?;
        return Ok(ChildGuard(child));
    }

    if which("pw-cat").is_some() {
        let child = Command::new("pw-cat")
            .args([
                "--record",
                "-P",
                "stream.capture.sink=true",
                "--format",
                "s16",
                "--rate",
                "22050",
                "--channels",
                "1",
                "--target",
                "@DEFAULT_AUDIO_SINK@",
                "-",
            ])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| format!("Failed starting pw-cat: {e}"))?;
        return Ok(ChildGuard(child));
    }

    Err(
        "No audio monitor capture backend found (install cava, pipewire-pulse, or pipewire)"
            .to_string(),
    )
}

fn run_pcm_fft(bars: usize, fps: u64) -> Result<(), String> {
    let mut guard = spawn_pcm_capture()?;
    let mut pcm_pipe = guard
        .0
        .stdout
        .take()
        .ok_or_else(|| "PCM capture stdout unavailable".to_string())?;

    let hann: Vec<f64> = (0..FFT_SIZE)
        .map(|i| 0.5 * (1.0 - (2.0 * PI * i as f64 / (FFT_SIZE - 1) as f64).cos()))
        .collect();

    let mut raw_buf = [0u8; FFT_SIZE * 2];
    let mut re = vec![0.0f64; FFT_SIZE];
    let mut im = vec![0.0f64; FFT_SIZE];
    let mut mags = vec![0.0f64; FFT_SIZE / 2];
    let mut smoothed = vec![0.0f64; bars];
    let mut peak_env = 0.18f64;

    let frame_interval = Duration::from_millis((1000 / fps).max(16));
    let mut last_emit = Instant::now()
        .checked_sub(frame_interval)
        .unwrap_or_else(Instant::now);
    let mut last_was_silent = false;

    let out = io::stdout();
    let mut writer = BufWriter::new(out.lock());
    let mut csv_vals = vec![0u8; bars];

    loop {
        if !read_exact_retry(&mut pcm_pipe, &mut raw_buf) {
            break;
        }

        for i in 0..FFT_SIZE {
            let lo = raw_buf[i * 2];
            let hi = raw_buf[i * 2 + 1];
            let sample = i16::from_le_bytes([lo, hi]) as f64 / 32768.0;
            re[i] = sample * hann[i];
            im[i] = 0.0;
        }

        fft_radix2(&mut re, &mut im);

        let mut max_raw = 0.0f64;
        for k in 0..mags.len() {
            let mag = (re[k] * re[k] + im[k] * im[k]).sqrt();
            mags[k] = mag;
            if k > 0 && mag > max_raw {
                max_raw = mag;
            }
        }

        let bands = bin_spectrum(
            &mags,
            SAMPLE_RATE_HZ,
            FFT_SIZE,
            bars,
            MIN_FREQ_HZ,
            MAX_FREQ_HZ,
        );
        let frame_peak = bands.iter().copied().fold(0.0f64, f64::max);

        if frame_peak > 1e-4 {
            if frame_peak > peak_env {
                peak_env = peak_env * 0.45 + frame_peak * 0.55;
            } else {
                peak_env = (peak_env * 0.992).max(0.14);
            }
        } else {
            peak_env = (peak_env * 0.985).max(0.14);
        }

        for i in 0..bars {
            let target = if frame_peak < 1e-4 {
                0.0
            } else {
                (bands[i] / peak_env).clamp(0.0, 1.0)
            };
            let prev = smoothed[i];
            smoothed[i] = if target > prev {
                prev * 0.35 + target * 0.65
            } else {
                prev * 0.72 + target * 0.28
            };
            if smoothed[i] < 0.006 {
                smoothed[i] = 0.0;
            }
            csv_vals[i] = (smoothed[i] * 100.0).round().clamp(0.0, 100.0) as u8;
        }

        let now = Instant::now();
        let all_zero = csv_vals.iter().all(|&v| v == 0);
        let due = now.duration_since(last_emit) >= frame_interval;
        if due && (!all_zero || !last_was_silent) {
            if !write_csv_frame(&mut writer, &csv_vals)? {
                return Ok(());
            }
            last_was_silent = all_zero;
            last_emit = now;
        }
    }

    Ok(())
}

fn read_exact_retry<R: Read>(reader: &mut R, buf: &mut [u8]) -> bool {
    let mut offset = 0;
    while offset < buf.len() {
        match reader.read(&mut buf[offset..]) {
            Ok(0) => return false,
            Ok(n) => offset += n,
            Err(e) if e.kind() == ErrorKind::Interrupted => continue,
            Err(_) => return false,
        }
    }
    true
}

fn write_csv_frame<W: Write>(writer: &mut W, vals: &[u8]) -> Result<bool, String> {
    for (idx, v) in vals.iter().enumerate() {
        let res = if idx == 0 {
            write!(writer, "{v}")
        } else {
            write!(writer, ",{v}")
        };
        if let Err(e) = res {
            if e.kind() == ErrorKind::BrokenPipe {
                return Ok(false);
            }
            return Err(format!("Failed writing spectrum frame: {e}"));
        }
    }
    if let Err(e) = writeln!(writer).and_then(|_| writer.flush()) {
        if e.kind() == ErrorKind::BrokenPipe {
            return Ok(false);
        }
        return Err(format!("Failed flushing spectrum frame: {e}"));
    }
    Ok(true)
}

pub fn parse_cava_line(line: &str, bars: usize) -> Option<Vec<u8>> {
    let trimmed = line.trim().trim_end_matches([',', ';']);
    if trimmed.is_empty() || bars == 0 {
        return None;
    }
    let delim = if trimmed.contains(',') { ',' } else { ';' };
    let mut out = Vec::with_capacity(bars);
    let mut numeric_hits = 0usize;

    for tok in trimmed.split(delim) {
        let clean = tok.trim();
        if clean.is_empty() {
            continue;
        }
        if let Ok(v) = clean.parse::<u16>() {
            numeric_hits += 1;
            out.push(v.min(100) as u8);
            if out.len() == bars {
                break;
            }
        }
    }

    if numeric_hits == 0 {
        return None;
    }
    while out.len() < bars {
        out.push(0);
    }
    Some(out)
}

pub fn fft_radix2(re: &mut [f64], im: &mut [f64]) {
    let n = re.len();
    assert_eq!(n, im.len(), "FFT real and imag buffers must match");
    assert!(n.is_power_of_two(), "FFT size must be a power of two");

    let mut j = 0usize;
    for i in 1..n {
        let mut bit = n >> 1;
        while j & bit != 0 {
            j ^= bit;
            bit >>= 1;
        }
        j ^= bit;
        if i < j {
            re.swap(i, j);
            im.swap(i, j);
        }
    }

    let mut len = 2usize;
    while len <= n {
        let half = len / 2;
        let angle = -2.0 * PI / (len as f64);
        let wlen_re = angle.cos();
        let wlen_im = angle.sin();

        let mut start = 0usize;
        while start < n {
            let mut w_re = 1.0;
            let mut w_im = 0.0;
            for k in 0..half {
                let u_idx = start + k;
                let v_idx = u_idx + half;
                let t_re = re[v_idx] * w_re - im[v_idx] * w_im;
                let t_im = re[v_idx] * w_im + im[v_idx] * w_re;

                re[v_idx] = re[u_idx] - t_re;
                im[v_idx] = im[u_idx] - t_im;
                re[u_idx] += t_re;
                im[u_idx] += t_im;

                let next_w_re = w_re * wlen_re - w_im * wlen_im;
                let next_w_im = w_re * wlen_im + w_im * wlen_re;
                w_re = next_w_re;
                w_im = next_w_im;
            }
            start += len;
        }
        len <<= 1;
    }
}

pub fn bin_spectrum(
    magnitudes: &[f64],
    sample_rate: f64,
    fft_size: usize,
    bars: usize,
    min_hz: f64,
    max_hz: f64,
) -> Vec<f64> {
    if bars == 0 || magnitudes.len() < 2 || fft_size == 0 || sample_rate <= 0.0 {
        return vec![0.0; bars];
    }

    let nyquist = sample_rate * 0.5;
    let lo_hz = min_hz.max(20.0).min(nyquist * 0.8);
    let hi_hz = max_hz.max(lo_hz * 1.5).min(nyquist);
    let max_bin = magnitudes.len() - 1;
    let bin_hz = sample_rate / fft_size as f64;
    let scale = 2.0 / fft_size as f64;

    let mut out = Vec::with_capacity(bars);
    for b in 0..bars {
        let t0 = b as f64 / bars as f64;
        let t1 = (b + 1) as f64 / bars as f64;
        let f_lo = lo_hz * (hi_hz / lo_hz).powf(t0);
        let f_hi = lo_hz * (hi_hz / lo_hz).powf(t1);

        let k_lo = ((f_lo / bin_hz).floor() as usize).clamp(1, max_bin);
        let k_hi = ((f_hi / bin_hz).ceil() as usize).clamp(k_lo, max_bin);

        let mut peak = 0.0f64;
        let mut sum_sq = 0.0f64;
        let count = (k_hi - k_lo + 1) as f64;
        for &m in &magnitudes[k_lo..=k_hi] {
            let norm = m * scale;
            if norm > peak {
                peak = norm;
            }
            sum_sq += norm * norm;
        }
        let rms = (sum_sq / count).sqrt();
        let blended = peak * 0.55 + rms * 0.45;
        let compressed = (1.0 + blended * 28.0).ln();
        out.push(compressed);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fft_detects_pure_sine_bin() {
        let n = 64usize;
        let target_bin = 7usize;
        let mut re: Vec<f64> = (0..n)
            .map(|i| (2.0 * PI * target_bin as f64 * i as f64 / n as f64).sin())
            .collect();
        let mut im = vec![0.0f64; n];

        fft_radix2(&mut re, &mut im);

        let mut best_bin = 0usize;
        let mut best_mag = -1.0f64;
        for k in 1..(n / 2) {
            let mag = (re[k] * re[k] + im[k] * im[k]).sqrt();
            if mag > best_mag {
                best_mag = mag;
                best_bin = k;
            }
        }
        assert_eq!(best_bin, target_bin);
        assert!(best_mag > 25.0);
    }

    #[test]
    fn bin_spectrum_bounds_and_silence() {
        let silent = vec![0.0f64; 256];
        let bars = bin_spectrum(&silent, 22_050.0, 512, 16, 45.0, 9_000.0);
        assert_eq!(bars.len(), 16);
        assert!(bars.iter().all(|&v| v == 0.0));

        let mut tone = vec![0.0f64; 256];
        tone[10] = 200.0;
        let tone_bars = bin_spectrum(&tone, 22_050.0, 512, 16, 45.0, 9_000.0);
        assert_eq!(tone_bars.len(), 16);
        assert!(tone_bars.iter().all(|v| v.is_finite() && *v >= 0.0));
        assert!(tone_bars.iter().any(|&v| v > 0.5));
    }

    #[test]
    fn parse_cava_line_clamps_and_handles_trailing_delimiter() {
        assert_eq!(parse_cava_line("", 4), None);
        assert_eq!(parse_cava_line("abc,def", 4), None);
        assert_eq!(
            parse_cava_line("10, 45, 130, 88,", 4),
            Some(vec![10, 45, 100, 88])
        );
        assert_eq!(parse_cava_line("5;99;", 4), Some(vec![5, 99, 0, 0]));
        assert_eq!(parse_cava_line("1,2,3,4,5,6", 4), Some(vec![1, 2, 3, 4]));
    }
}
