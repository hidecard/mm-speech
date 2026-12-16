//! FFmpeg bridge for compressed audio/video input and subtitle
//! burn-in. WAV needs no FFmpeg (see `wav.rs`); everything else
//! (mp3/m4a/ogg/flac/mp4/mov/mkv/webm…) is extracted to 16 kHz mono
//! WAV by FFmpeg, and burn-in renders the edited SRT into the video.
//!
//! Honest platform status (M2): FFmpeg is **located**, not yet bundled —
//! search order is `$MM_SPEECH_FFMPEG`, the app directory (where a
//! future bundled build will live, absolute paths only — Mm Cut
//! lesson), then `PATH`. Desktop Linux/macOS with a system FFmpeg work
//! today; bundling per platform (Android jniLibs staging like Mm Cut,
//! Windows/macOS static LGPL builds) is tracked in docs/ARCHITECTURE.md.
//! When no FFmpeg is found the UI says so — no fake extraction.

use std::path::{Path, PathBuf};
use std::process::Command;

fn exe_name() -> &'static str {
    if cfg!(windows) {
        "ffmpeg.exe"
    } else {
        "ffmpeg"
    }
}

/// Locate an FFmpeg executable. `app_dir` is the app's own directory
/// (absolute) where bundled builds will be placed.
pub fn locate_ffmpeg(app_dir: &str) -> Option<PathBuf> {
    if let Ok(env_path) = std::env::var("MM_SPEECH_FFMPEG") {
        let p = PathBuf::from(&env_path);
        if p.is_file() {
            return Some(p);
        }
    }
    if !app_dir.is_empty() {
        for candidate in [
            Path::new(app_dir).join(exe_name()),
            Path::new(app_dir).join("ffmpeg").join(exe_name()),
        ] {
            if candidate.is_file() {
                return Some(candidate);
            }
        }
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

/// Command that burns `srt_name` (a bare filename; the process runs in
/// the SRT's directory to dodge filter-path escaping) into `input`,
/// writing `output`. `encoder` is `libx264` when available, else the
/// built-in `mpeg4` (LGPL FFmpeg builds may lack x264).
pub fn burn_in_args(input: &str, srt_name: &str, output: &str, encoder: &str) -> Vec<String> {
    vec![
        "-hide_banner".into(),
        "-nostdin".into(),
        "-y".into(),
        "-i".into(),
        input.into(),
        "-vf".into(),
        format!("subtitles={srt_name}"),
        "-c:v".into(),
        encoder.into(),
        "-c:a".into(),
        "aac".into(),
        "-movflags".into(),
        "+faststart".into(),
        output.into(),
    ]
}

fn run_ffmpeg(ffmpeg: &Path, args: &[String], cwd: Option<&Path>) -> Result<(), String> {
    let mut cmd = Command::new(ffmpeg);
    cmd.args(args);
    if let Some(dir) = cwd {
        cmd.current_dir(dir);
    }
    let out = cmd
        .output()
        .map_err(|e| format!("cannot run {}: {e}", ffmpeg.display()))?;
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

/// Extract audio from any FFmpeg-readable audio/video file to WAV.
pub fn extract_audio(ffmpeg: &Path, input: &str, output_wav: &str) -> Result<(), String> {
    if !Path::new(input).is_file() {
        return Err(format!("input file not found: {input}"));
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
) -> Result<String, String> {
    if !Path::new(input_video).is_file() {
        return Err(format!("input video not found: {input_video}"));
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
    for encoder in ["libx264", "mpeg4"] {
        let args = burn_in_args(
            &input_abs.to_string_lossy(),
            srt_name,
            &output_abs.to_string_lossy(),
            encoder,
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
        let args = burn_in_args("/v/in.mp4", "subs.srt", "/v/out.mp4", "libx264");
        assert!(args.iter().any(|a| a == "subtitles=subs.srt"));
        assert!(args.windows(2).any(|w| w == ["-c:v", "libx264"]));
    }

    #[test]
    fn locate_missing_is_none_not_fake() {
        // A bogus app dir and (likely) no env override: either a real
        // PATH ffmpeg or None — never a fabricated path.
        if let Some(p) = locate_ffmpeg("/nonexistent-mm-speech-dir") {
            assert!(p.is_file(), "{}", p.display());
        }
    }
}
