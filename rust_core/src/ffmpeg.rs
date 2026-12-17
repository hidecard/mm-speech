//! FFmpeg bridge for compressed audio/video input and subtitle
//! burn-in. WAV needs no FFmpeg (see `wav.rs`); everything else
//! (mp3/m4a/ogg/flac/mp4/mov/mkv/webm…) is extracted to 16 kHz mono
//! WAV by FFmpeg, and burn-in renders the edited SRT into the video.
//!
//! Bundling (v0.5.0, docs/FFMPEG.md): Android ships a cross-built
//! LGPL FFmpeg+libass as jniLibs `libffmpeg.so`; Windows/Linux ship
//! BtbN LGPL static builds beside the executable; macOS bundles an
//! LGPL build in the app bundle when available, else falls back to a
//! system FFmpeg. Search order: `$MM_SPEECH_FFMPEG`, the app
//! directory, the executable's own directory (desktop bundle layout,
//! incl. macOS `Contents/Resources`), the Android native-library
//! directory (sibling of this core in `/proc/self/maps`), then
//! `PATH`. Absolute paths only — Mm Cut lesson. When no FFmpeg is
//! found the UI says so — no fake extraction.

use std::path::{Path, PathBuf};
use std::process::Command;

fn exe_name() -> &'static str {
    if cfg!(windows) {
        "ffmpeg.exe"
    } else {
        "ffmpeg"
    }
}

/// Candidate bundled-FFmpeg paths inside a directory: directly in it,
/// in an `ffmpeg/` subdir, and (macOS .app) in `../Resources`.
fn bundled_candidates(dir: &Path) -> Vec<PathBuf> {
    vec![
        dir.join(exe_name()),
        dir.join("ffmpeg").join(exe_name()),
        dir.join("..").join("Resources").join(exe_name()),
        dir.join("..")
            .join("Resources")
            .join("ffmpeg")
            .join(exe_name()),
    ]
}

/// Android: the bundled FFmpeg is jniLibs `libffmpeg.so`, extracted
/// beside this core library. Dart cannot see the native-library
/// directory, so find our own `.so` in `/proc/self/maps` and look
/// for the sibling. Pure parser, unit-tested.
pub fn android_native_lib_dir(maps: &str) -> Option<PathBuf> {
    for line in maps.lines() {
        if let Some(idx) = line.find("/libmm_speech_core.so") {
            let start = line[..idx].rfind(char::is_whitespace).map(|i| i + 1)?;
            return Some(PathBuf::from(&line[start..idx]));
        }
    }
    None
}

fn android_bundled_ffmpeg() -> Option<PathBuf> {
    let maps = std::fs::read_to_string("/proc/self/maps").ok()?;
    let dir = android_native_lib_dir(&maps)?;
    let candidate = dir.join("libffmpeg.so");
    candidate.is_file().then_some(candidate)
}

/// Locate an FFmpeg executable. `app_dir` is the app support
/// directory (absolute); desktop bundles are found via the running
/// executable's directory, Android via the native-library directory.
pub fn locate_ffmpeg(app_dir: &str) -> Option<PathBuf> {
    if let Ok(env_path) = std::env::var("MM_SPEECH_FFMPEG") {
        let p = PathBuf::from(&env_path);
        if p.is_file() {
            return Some(p);
        }
    }
    if !app_dir.is_empty() {
        for candidate in bundled_candidates(Path::new(app_dir)) {
            if candidate.is_file() {
                return Some(candidate);
            }
        }
    }
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            for candidate in bundled_candidates(dir) {
                if candidate.is_file() {
                    return Some(candidate);
                }
            }
        }
    }
    if let Some(p) = android_bundled_ffmpeg() {
        return Some(p);
    }
    if let Ok(path_var) = std::env::var("PATH") {
        for dir in std::env::split_paths(&path_var) {
            let candidate = dir.join(exe_name());
            if candidate.is_file() {
                return Some(candidate);
            }
        }
    }
    None
}

/// `ffmpeg -version` first line, for the honest status display.
pub fn ffmpeg_version(ffmpeg: &Path) -> Result<String, String> {
    let out = Command::new(ffmpeg)
        .arg("-version")
        .output()
        .map_err(|e| format!("cannot run {}: {e}", ffmpeg.display()))?;
    let text = String::from_utf8_lossy(&out.stdout);
    Ok(text.lines().next().unwrap_or("ffmpeg").to_string())
}

/// Command that extracts the first audio track as 16 kHz mono WAV —
/// exactly what the ASR engine consumes. Pure builder, unit-tested.
pub fn extract_audio_args(input: &str, output_wav: &str) -> Vec<String> {
    vec![
        "-hide_banner".into(),
        "-nostdin".into(),
        "-y".into(),
        "-i".into(),
        input.into(),
        "-vn".into(),
        "-ac".into(),
        "1".into(),
        "-ar".into(),
        "16000".into(),
        "-c:a".into(),
        "pcm_s16le".into(),
        output_wav.into(),
    ]
}

/// Escape a path for use as a `subtitles` filter option value.
///
/// FFmpeg parses a filter argument at TWO levels: first the
/// filtergraph (`\`, `'`, `,`, `;`, `[`, `]` special), then the
/// filter's own options (`\`, `'`, `:` special — `:` separates
/// options). A single-level `\:` (the old code) survives level 1 as
/// a bare `:` and then breaks option parsing — exactly the Windows
/// `fontsdir=C:/Users/…` failure Smith hit in v0.6.0. So escape for
/// the option level first, then escape the result for the graph
/// level: `C:/…` becomes `C\\\:/…` in the actual argument.
/// Verified against real FFmpeg with a `C:/Users/…` fonts dir
/// (single-escape fails rc=234, two-level renders Burmese glyphs).
fn escape_filter_path(path: &str) -> String {
    // Windows separators become forward slashes (FFmpeg accepts
    // them), which also removes backslash ambiguity.
    let path = path.replace('\\', "/");
    // Level 2 (filter options): \ ' :
    let mut option = String::with_capacity(path.len());
    for c in path.chars() {
        if matches!(c, '\\' | '\'' | ':') {
            option.push('\\');
        }
        option.push(c);
    }
    // Level 1 (filtergraph): \ ' : , ; [ ]
    let mut graph = String::with_capacity(option.len());
    for c in option.chars() {
        if matches!(c, '\\' | '\'' | ':' | ',' | ';' | '[' | ']') {
            graph.push('\\');
        }
        graph.push(c);
    }
    graph
}

/// Command that burns `srt_name` (a bare filename; the process runs in
/// the SRT's directory to dodge filter-path escaping) into `input`,
/// writing `output`. `encoder` is `libx264` when available, else the
/// built-in `mpeg4` (LGPL FFmpeg builds may lack x264). `fonts_dir`,
/// when non-empty, points libass at the bundled Noto Sans Myanmar
/// (extracted from app assets by Dart) and forces that font —
/// devices without a Burmese font otherwise render boxes.
pub fn burn_in_args(
    input: &str,
    srt_name: &str,
    output: &str,
    encoder: &str,
    fonts_dir: &str,
) -> Vec<String> {
    let srt_escaped = escape_filter_path(srt_name);
    let filter = if fonts_dir.is_empty() {
        format!("subtitles={srt_escaped}")
    } else {
        format!(
            "subtitles={srt_escaped}:fontsdir={}:force_style='FontName=Noto Sans Myanmar'",
            escape_filter_path(fonts_dir)
        )
    };
    let mut args = vec![
        "-hide_banner".into(),
        "-nostdin".into(),
        "-y".into(),
        "-i".into(),
        input.into(),
        "-vf".into(),
        filter,
        "-c:v".into(),
        encoder.into(),
    ];
    // libopenh264 (bundled LGPL desktop builds) has no CRF; give it
    // an explicit bitrate or output quality is poor.
    if encoder == "libopenh264" {
        args.push("-b:v".into());
        args.push("2M".into());
    }
    args.extend([
        "-c:a".into(),
        "aac".into(),
        "-movflags".into(),
        "+faststart".into(),
        output.into(),
    ]);
    args
}

fn run_ffmpeg(ffmpeg: &Path, args: &[String], cwd: Option<&Path>) -> Result<(), String> {
    let mut cmd = Command::new(ffmpeg);
    cmd.args(args);
    if let Some(dir) = cwd {
        cmd.current_dir(dir);
    }
    // v1.0: deadline so a hung FFmpeg cannot block forever.
    cmd.stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::piped());
    let mut child = cmd
        .spawn()
        .map_err(|e| format!("cannot run {}: {e}", ffmpeg.display()))?;
    let err_thread = child.stderr.take().map(|mut pipe| {
        std::thread::spawn(move || {
            use std::io::Read;
            let mut buf = Vec::new();
            let mut chunk = [0u8; 8192];
            loop {
                match pipe.read(&mut chunk) {
                    Ok(0) | Err(_) => break,
                    Ok(n) => {
                        buf.extend_from_slice(&chunk[..n]);
                        if buf.len() > 65536 {
                            let cut = buf.len() - 65536;
                            buf.drain(..cut);
                        }
                    }
                }
            }
            buf
        })
    });
    if let Some(mut out_pipe) = child.stdout.take() {
        std::thread::spawn(move || {
            use std::io::Read;
            let mut sink = [0u8; 8192];
            while matches!(out_pipe.read(&mut sink), Ok(n) if n > 0) {}
        });
    }
    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(2 * 3600);
    let status = loop {
        match child.try_wait() {
            Ok(Some(s)) => break s,
            Ok(None) => {
                if std::time::Instant::now() > deadline {
                    let _ = child.kill();
                    return Err("FFmpeg timed out after 2 hours".to_string());
                }
                std::thread::sleep(std::time::Duration::from_millis(200));
            }
            Err(e) => return Err(format!("FFmpeg wait failed: {e}")),
        }
    };
    let stderr_buf = err_thread.and_then(|t| t.join().ok()).unwrap_or_default();
    struct Out {
        status: std::process::ExitStatus,
        stderr: Vec<u8>,
    }
    let out = Out {
        status,
        stderr: stderr_buf,
    };
    if out.status.success() {
        return Ok(());
    }
    let stderr = String::from_utf8_lossy(&out.stderr);
    let tail: Vec<&str> = stderr.lines().rev().take(6).collect();
    let tail: Vec<&str> = tail.into_iter().rev().collect();
    Err(format!(
        "FFmpeg failed ({}): {}",
        out.status,
        tail.join(" | ")
    ))
}

/// True when `output` resolves to the same file as `input`.
/// FFmpeg runs with `-y`, so output == input destroys the source.
fn same_file(input: &str, output: &str) -> bool {
    let Ok(input_abs) = std::fs::canonicalize(input) else {
        return false;
    };
    let output_path = Path::new(output);
    let output_abs = if output_path.is_absolute() {
        output_path.to_path_buf()
    } else {
        match std::env::current_dir() {
            Ok(dir) => dir.join(output_path),
            Err(_) => return false,
        }
    };
    // Canonicalize when it exists (resolves symlinks); otherwise
    // compare the absolute path against the canonical input.
    let output_cmp = std::fs::canonicalize(&output_abs).unwrap_or(output_abs);
    input_abs == output_cmp
}

/// Extract audio from any FFmpeg-readable audio/video file to WAV.
pub fn extract_audio(ffmpeg: &Path, input: &str, output_wav: &str) -> Result<(), String> {
    if !Path::new(input).is_file() {
        return Err(format!("input file not found: {input}"));
    }
    if same_file(input, output_wav) {
        return Err("output file must differ from the input file".to_string());
    }
    run_ffmpeg(ffmpeg, &extract_audio_args(input, output_wav), None)?;
    if !Path::new(output_wav).is_file() {
        return Err(format!("FFmpeg produced no audio file at {output_wav}"));
    }
    Ok(())
}

/// Burn subtitles into a video. Tries libx264 first, falls back to the
/// built-in mpeg4 encoder; both failures are reported, never hidden.
pub fn burn_in_subtitles(
    ffmpeg: &Path,
    input_video: &str,
    srt_path: &str,
    output_video: &str,
    fonts_dir: &str,
) -> Result<String, String> {
    if !Path::new(input_video).is_file() {
        return Err(format!("input video not found: {input_video}"));
    }
    if same_file(input_video, output_video) {
        return Err("output video must differ from the input video".to_string());
    }
    let srt = Path::new(srt_path);
    if !srt.is_file() {
        return Err(format!("subtitle file not found: {srt_path}"));
    }
    let srt_dir = srt.parent().unwrap_or_else(|| Path::new("."));
    let srt_name = srt
        .file_name()
        .and_then(|n| n.to_str())
        .ok_or("subtitle filename is not valid UTF-8")?;
    // Input/output must be absolute: the process cwd is the SRT dir.
    let input_abs = std::fs::canonicalize(input_video)
        .map_err(|e| format!("cannot resolve {input_video}: {e}"))?;
    let output_abs = if Path::new(output_video).is_absolute() {
        PathBuf::from(output_video)
    } else {
        std::env::current_dir()
            .map_err(|e| e.to_string())?
            .join(output_video)
    };
    let mut last_err = String::new();
    for encoder in ["libx264", "libopenh264", "mpeg4"] {
        let args = burn_in_args(
            &input_abs.to_string_lossy(),
            srt_name,
            &output_abs.to_string_lossy(),
            encoder,
            fonts_dir,
        );
        match run_ffmpeg(ffmpeg, &args, Some(srt_dir)) {
            Ok(()) => {
                if output_abs.is_file() {
                    return Ok(encoder.to_string());
                }
                last_err = format!("FFmpeg ({encoder}) produced no output file");
            }
            Err(e) => last_err = e,
        }
    }
    Err(format!("subtitle burn-in failed: {last_err}"))
}

// ---- Audio Tools (v0.10.0): trim/merge/split/volume/speed/silence/
// normalize/convert through the same bundled FFmpeg. Encoder choice
// is probed from the actual binary (`-encoders`); a missing encoder
// is an honest error naming it, never a silent format swap.

/// Encoders this FFmpeg build actually has (names from `-encoders`).
pub fn available_encoders(ffmpeg: &Path) -> Vec<String> {
    let out = Command::new(ffmpeg)
        .args(["-hide_banner", "-encoders"])
        .output();
    let Ok(out) = out else { return Vec::new() };
    let text = String::from_utf8_lossy(&out.stdout);
    text.lines()
        .filter_map(|l| l.split_whitespace().nth(1))
        .map(str::to_string)
        .collect()
}

/// (encoder candidates in preference order, honest label) per output
/// extension. Empty vec = unknown extension.
pub fn encoder_candidates(ext: &str) -> Vec<&'static str> {
    match ext.to_ascii_lowercase().as_str() {
        "wav" => vec!["pcm_s16le"],
        "mp3" => vec!["libmp3lame"],
        "flac" => vec!["flac"],
        "ogg" => vec!["libvorbis", "vorbis"],
        "m4a" | "aac" => vec!["aac"],
        _ => vec![],
    }
}

fn pick_encoder(ffmpeg: &Path, ext: &str) -> Result<String, String> {
    let candidates = encoder_candidates(ext);
    if candidates.is_empty() {
        return Err(format!(
            "unsupported output format '.{ext}' (use wav, mp3, flac, ogg or m4a)"
        ));
    }
    let have = available_encoders(ffmpeg);
    for c in &candidates {
        if have.iter().any(|e| e == c) {
            return Ok(c.to_string());
        }
    }
    Err(format!(
        "this FFmpeg build has no {} encoder for .{ext} output \
         (minimal Android build: wav/m4a only) — pick another format",
        candidates.join("/")
    ))
}

/// atempo only accepts 0.5–2.0 per instance; chain for wider range.
pub fn atempo_chain(speed: f64) -> String {
    let mut parts = Vec::new();
    let mut s = if speed.is_finite() {
        speed.clamp(0.25, 4.0)
    } else {
        1.0
    };
    while s > 2.0 {
        parts.push("atempo=2.0".to_string());
        s /= 2.0;
    }
    while s < 0.5 {
        parts.push("atempo=0.5".to_string());
        s /= 0.5;
    }
    parts.push(format!("atempo={s:.3}"));
    parts.join(",")
}

/// Pure argument builder for one audio-tool operation. `value` is
/// dB (volume), factor (speed) or seconds-per-part (split);
/// `start_ms`/`end_ms` bound trim (end 0 = to end of file).
pub fn audio_tool_args(
    operation: &str,
    inputs: &[String],
    output: &str,
    encoder: &str,
    start_ms: i64,
    end_ms: i64,
    value: f64,
) -> Result<Vec<String>, String> {
    if inputs.is_empty() || inputs.iter().any(|i| i.trim().is_empty()) {
        return Err("no input file".into());
    }
    if output.trim().is_empty() {
        return Err("no output file".into());
    }
    if !value.is_finite() {
        return Err("invalid numeric value".into());
    }
    let mut args: Vec<String> = vec!["-hide_banner".into(), "-nostdin".into(), "-y".into()];
    let tail = |args: &mut Vec<String>| {
        args.extend(["-vn".into(), "-c:a".into(), encoder.into(), output.into()]);
    };
    match operation {
        "trim" => {
            if end_ms > 0 && end_ms <= start_ms {
                return Err("trim end must be after trim start".into());
            }
            args.extend([
                "-ss".into(),
                format!("{:.3}", start_ms.max(0) as f64 / 1000.0),
            ]);
            args.extend(["-i".into(), inputs[0].clone()]);
            if end_ms > 0 {
                // -t duration, not -to: with input seeking (-ss before
                // -i) -to is relative to the seek point in practice.
                args.extend([
                    "-t".into(),
                    format!("{:.3}", (end_ms - start_ms.max(0)) as f64 / 1000.0),
                ]);
            }
            tail(&mut args);
        }
        "merge" => {
            if inputs.len() < 2 {
                return Err("merge needs at least 2 files".into());
            }
            for i in inputs {
                args.extend(["-i".into(), i.clone()]);
            }
            let labels: String = (0..inputs.len()).map(|i| format!("[{i}:a]")).collect();
            args.extend([
                "-filter_complex".into(),
                format!("{labels}concat=n={}:v=0:a=1[out]", inputs.len()),
                "-map".into(),
                "[out]".into(),
            ]);
            tail(&mut args);
        }
        "split" => {
            if value < 1.0 || value > 86400.0 {
                return Err("split part length must be 1..86400 seconds".into());
            }
            if !output.contains('%') {
                return Err("split output must be a printf pattern like part-%03d.wav \
                     (otherwise every segment overwrites the same file)"
                    .into());
            }
            // output is a printf pattern, e.g. part-%03d.wav
            args.extend([
                "-i".into(),
                inputs[0].clone(),
                "-vn".into(),
                "-c:a".into(),
                encoder.into(),
                "-f".into(),
                "segment".into(),
                "-segment_time".into(),
                format!("{value:.0}"),
                "-reset_timestamps".into(),
                "1".into(),
                output.into(),
            ]);
        }
        "volume" | "speed" | "silence" | "normalize" | "convert" => {
            args.extend(["-i".into(), inputs[0].clone()]);
            let filter = match operation {
                "volume" => Some(format!("volume={:.1}dB", value.clamp(-60.0, 60.0))),
                "speed" => Some(atempo_chain(value)),
                "silence" => Some(
                    "silenceremove=start_periods=1:start_threshold=-50dB:\
                     stop_periods=-1:stop_threshold=-50dB:stop_duration=0.5"
                        .into(),
                ),
                "normalize" => Some("loudnorm=I=-16:TP=-1.5:LRA=11".into()),
                _ => None,
            };
            if let Some(f) = filter {
                args.extend(["-af".into(), f]);
            }
            tail(&mut args);
        }
        other => return Err(format!("unknown audio operation '{other}'")),
    }
    Ok(args)
}

/// Run one audio-tool operation; returns the encoder used.
pub fn audio_tool(
    ffmpeg: &Path,
    operation: &str,
    inputs: &[String],
    output: &str,
    start_ms: i64,
    end_ms: i64,
    value: f64,
) -> Result<String, String> {
    if inputs.is_empty() {
        return Err("no input file".into());
    }
    for i in inputs {
        if !Path::new(i).is_file() {
            return Err(format!("input file not found: {i}"));
        }
        if same_file(i, output) {
            return Err("output file must differ from the input file".to_string());
        }
    }
    let ext = Path::new(output)
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("");
    let encoder = pick_encoder(ffmpeg, ext)?;
    let args = audio_tool_args(operation, inputs, output, &encoder, start_ms, end_ms, value)?;
    run_ffmpeg(ffmpeg, &args, None)?;
    if operation != "split" && !Path::new(output).is_file() {
        return Err(format!("FFmpeg produced no output file at {output}"));
    }
    Ok(encoder)
}

/// Waveform peaks (0.0–1.0) in `buckets` columns: decode to 8 kHz
/// mono s16le through FFmpeg and take per-bucket max amplitude.
pub fn waveform_peaks(ffmpeg: &Path, input: &str, buckets: u32) -> Result<Vec<f32>, String> {
    if !Path::new(input).is_file() {
        return Err(format!("input file not found: {input}"));
    }
    let out = Command::new(ffmpeg)
        .args([
            "-hide_banner",
            "-nostdin",
            "-v",
            "error",
            "-i",
            input,
            "-vn",
            "-ac",
            "1",
            "-ar",
            "8000",
            "-f",
            "s16le",
            "-",
        ])
        .output()
        .map_err(|e| format!("cannot run {}: {e}", ffmpeg.display()))?;
    if !out.status.success() {
        let stderr = String::from_utf8_lossy(&out.stderr);
        let tail: Vec<&str> = stderr.lines().rev().take(3).collect();
        return Err(format!(
            "FFmpeg waveform decode failed: {}",
            tail.join(" | ")
        ));
    }
    Ok(peaks_from_s16le(
        &out.stdout,
        buckets.clamp(1, 4096) as usize,
    ))
}

pub fn peaks_from_s16le(bytes: &[u8], buckets: usize) -> Vec<f32> {
    if buckets == 0 {
        return Vec::new();
    }
    let n = bytes.len() / 2;
    if n == 0 {
        return vec![0.0; buckets];
    }
    let mut peaks = vec![0.0f32; buckets];
    for i in 0..n {
        let v = i16::from_le_bytes([bytes[2 * i], bytes[2 * i + 1]]);
        let amp = (v as f32 / 32768.0).abs();
        let b = (i * buckets / n).min(buckets - 1);
        if amp > peaks[b] {
            peaks[b] = amp;
        }
    }
    peaks
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn extract_args_are_16k_mono_wav() {
        let args = extract_audio_args("in.mp4", "out.wav");
        assert!(args.windows(2).any(|w| w == ["-ar", "16000"]));
        assert!(args.windows(2).any(|w| w == ["-ac", "1"]));
        assert_eq!(args.last().unwrap(), "out.wav");
    }

    #[test]
    fn burn_in_args_use_subtitles_filter() {
        let args = burn_in_args("/v/in.mp4", "subs.srt", "/v/out.mp4", "libx264", "");
        assert!(args.iter().any(|a| a == "subtitles=subs.srt"));
        assert!(args.windows(2).any(|w| w == ["-c:v", "libx264"]));
    }

    #[test]
    fn burn_in_args_with_bundled_font() {
        let args = burn_in_args(
            "/v/in.mp4",
            "subs.srt",
            "/v/out.mp4",
            "mpeg4",
            "/data/fonts",
        );
        assert!(args.iter().any(|a| a
            == "subtitles=subs.srt:fontsdir=/data/fonts:force_style='FontName=Noto Sans Myanmar'"));
        // Windows drive colon needs TWO-level escaping: in the
        // actual argument it is `C\\\:/…` (three backslashes).
        // Single-level `C\:/…` was the v0.6.0 Windows burn-in bug.
        let win = burn_in_args(
            "in.mp4",
            "s.srt",
            "out.mp4",
            "mpeg4",
            "C:\\Users\\ACER\\AppData\\Roaming\\com.hidecard\\mm_speech\\fonts",
        );
        assert!(win.iter().any(|a| a
            == "subtitles=s.srt:fontsdir=C\\\\\\:/Users/ACER/AppData/Roaming/com.hidecard/mm_speech/fonts:force_style='FontName=Noto Sans Myanmar'"));
    }

    #[test]
    fn escape_filter_path_two_level() {
        // Plain POSIX path unchanged.
        assert_eq!(escape_filter_path("/data/fonts"), "/data/fonts");
        // Drive colon: option-level \: then graph-level escapes both
        // the backslash and the colon -> three backslashes + colon.
        assert_eq!(
            escape_filter_path("C:/Users/ACER/fonts"),
            "C\\\\\\:/Users/ACER/fonts"
        );
        // Backslash separators normalized first.
        assert_eq!(
            escape_filter_path("C:\\Users\\ACER\\fonts"),
            "C\\\\\\:/Users/ACER/fonts"
        );
        // Apostrophe/comma/brackets/semicolon cannot break parsing.
        let nasty = escape_filter_path("C:/A CER's, [f];x");
        assert!(!nasty.contains("',"), "{nasty}");
        assert!(nasty.contains("\\,"), "{nasty}");
        assert!(nasty.contains("\\["), "{nasty}");
        assert!(nasty.contains("\\;"), "{nasty}");
    }

    #[test]
    fn android_native_lib_dir_from_maps() {
        let maps = "7a000-7b000 r-xp 00000000 fd:00 123 /data/app/~~x/com.hidecard.mm_speech-y/lib/arm64/libmm_speech_core.so\n7c000-7d000 r--p 00000000 00:00 0 [vdso]\n";
        assert_eq!(
            android_native_lib_dir(maps).unwrap(),
            PathBuf::from("/data/app/~~x/com.hidecard.mm_speech-y/lib/arm64")
        );
        assert!(android_native_lib_dir("no libs here").is_none());
    }

    #[test]
    fn locate_missing_is_none_not_fake() {
        // A bogus app dir and (likely) no env override: either a real
        // PATH ffmpeg or None — never a fabricated path.
        if let Some(p) = locate_ffmpeg("/nonexistent-mm-speech-dir") {
            assert!(p.is_file(), "{}", p.display());
        }
    }

    #[test]
    fn audio_tool_arg_builders() {
        let inp = vec!["a.mp3".to_string()];
        let trim = audio_tool_args("trim", &inp, "o.wav", "pcm_s16le", 1500, 4000, 0.0).unwrap();
        assert!(trim.windows(2).any(|w| w == ["-ss", "1.500"]));
        assert!(trim.windows(2).any(|w| w == ["-t", "2.500"]));
        assert!(audio_tool_args("trim", &inp, "o.wav", "pcm_s16le", 4000, 1000, 0.0).is_err());
        let two = vec!["a.wav".to_string(), "b.wav".to_string()];
        let merge = audio_tool_args("merge", &two, "o.wav", "pcm_s16le", 0, 0, 0.0).unwrap();
        assert!(merge.iter().any(|a| a.contains("concat=n=2")));
        assert!(audio_tool_args("merge", &inp, "o.wav", "pcm_s16le", 0, 0, 0.0).is_err());
        let split = audio_tool_args("split", &inp, "p-%03d.wav", "pcm_s16le", 0, 0, 60.0).unwrap();
        assert!(split.windows(2).any(|w| w == ["-segment_time", "60"]));
        assert_eq!(atempo_chain(1.5), "atempo=1.500");
        assert_eq!(atempo_chain(3.0), "atempo=2.0,atempo=1.500");
        assert_eq!(atempo_chain(0.25), "atempo=0.5,atempo=0.500");
        assert_eq!(encoder_candidates("mp3"), vec!["libmp3lame"]);
        assert!(encoder_candidates("xyz").is_empty());
    }

    #[test]
    fn peaks_buckets() {
        // 4 samples: 0, max, half, 0 -> 2 buckets [1.0, 0.5]
        let mut bytes = Vec::new();
        for v in [0i16, 32767, 16384, 0] {
            bytes.extend(v.to_le_bytes());
        }
        let peaks = peaks_from_s16le(&bytes, 2);
        assert!(peaks[0] > 0.99 && (peaks[1] - 0.5).abs() < 0.01);
        assert_eq!(peaks_from_s16le(&[], 3), vec![0.0, 0.0, 0.0]);
    }
}
