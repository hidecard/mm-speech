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
    fonts_dir: &str,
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
}
