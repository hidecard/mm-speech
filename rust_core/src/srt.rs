//! SubRip (.srt) subtitle writing for Transcribe (M2). Pure std.

/// One subtitle cue, times in milliseconds from media start.
#[derive(Clone, Debug, PartialEq)]
pub struct SrtCue {
    pub start_ms: i64,
    pub end_ms: i64,
    pub text: String,
}

fn timestamp(ms: i64) -> String {
    let ms = ms.max(0);
    let (h, rem) = (ms / 3_600_000, ms % 3_600_000);
    let (m, rem) = (rem / 60_000, rem % 60_000);
    let (s, millis) = (rem / 1_000, rem % 1_000);
    format!("{h:02}:{m:02}:{s:02},{millis:03}")
}

/// Render cues as an SRT document. Cues are sorted by start time, empty
/// texts are dropped, and an end at/before its start is nudged to
/// start + 1 ms so players accept the file. Returns an empty string for
/// no usable cues — callers must not write a fake subtitle file.
pub fn make_srt(cues: &[SrtCue]) -> String {
    let mut usable: Vec<&SrtCue> = cues.iter().filter(|c| !c.text.trim().is_empty()).collect();
    usable.sort_by_key(|c| c.start_ms);
    let mut out = String::new();
    for (i, cue) in usable.iter().enumerate() {
        // Normalize first: negative start/end both clamp to 0 in
        // timestamp(), which produced an invalid 0 --> 0 cue.
        let start = cue.start_ms.max(0);
        let end = if cue.end_ms > start {
            cue.end_ms
        } else {
            start.saturating_add(1)
        };
        out.push_str(&format!(
            "{}\n{} --> {}\n{}\n\n",
            i + 1,
            timestamp(start),
            timestamp(end),
            cue.text.trim()
        ));
    }
    out
}

fn vtt_timestamp(ms: i64) -> String {
    timestamp(ms).replace(',', ".")
}

/// Render cues as a WebVTT document (same sorting/empty rules as SRT).
/// Returns an empty string for no usable cues.
pub fn make_vtt(cues: &[SrtCue]) -> String {
    let mut usable: Vec<&SrtCue> = cues.iter().filter(|c| !c.text.trim().is_empty()).collect();
    if usable.is_empty() {
        return String::new();
    }
    usable.sort_by_key(|c| c.start_ms);
    let mut out = String::from("WEBVTT\n\n");
    for cue in usable {
        let start = cue.start_ms.max(0);
        let end = if cue.end_ms > start {
            cue.end_ms
        } else {
            start.saturating_add(1)
        };
        out.push_str(&format!(
            "{} --> {}\n{}\n\n",
            vtt_timestamp(start),
            vtt_timestamp(end),
            cue.text.trim()
        ));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cue(start_ms: i64, end_ms: i64, text: &str) -> SrtCue {
        SrtCue {
            start_ms,
            end_ms,
            text: text.to_string(),
        }
    }

    #[test]
    fn renders_numbered_cues() {
        let srt = make_srt(&[cue(0, 2150, "မင်္ဂလာပါ"), cue(2200, 4000, "နေကောင်းလား")]);
        assert_eq!(
            srt,
            "1\n00:00:00,000 --> 00:00:02,150\nမင်္ဂလာပါ\n\n\
             2\n00:00:02,200 --> 00:00:04,000\nနေကောင်းလား\n\n"
        );
    }

    #[test]
    fn sorts_and_drops_empty() {
        let srt = make_srt(&[
            cue(5000, 6000, "b"),
            cue(0, 1000, "  "),
            cue(1000, 2000, "a"),
        ]);
        assert!(srt.starts_with("1\n00:00:01,000"));
        assert!(srt.contains("\na\n"));
        assert!(!srt.contains("00:00:00,000"));
    }

    #[test]
    fn renders_vtt() {
        let vtt = make_vtt(&[cue(0, 2150, "မင်္ဂလာပါ")]);
        assert_eq!(vtt, "WEBVTT\n\n00:00:00.000 --> 00:00:02.150\nမင်္ဂလာပါ\n\n");
        assert_eq!(make_vtt(&[]), "");
    }

    #[test]
    fn empty_input_is_empty_output() {
        assert_eq!(make_srt(&[]), "");
    }

    #[test]
    fn hour_timestamps() {
        assert_eq!(timestamp(3_723_004), "01:02:03,004");
        assert_eq!(timestamp(-5), "00:00:00,000");
    }
}
