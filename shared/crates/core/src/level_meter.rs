//! The level bars in Settings: how loud the microphone or the speaker audio is
//! *above the room*.
//!
//! The old bars mapped raw loudness straight to the bar (-50 dB empty, -10 dB
//! full), so a laptop fan filled most of it and the test said "Hearing you"
//! with nobody speaking. This meter follows the room's steady background level
//! (fan, air conditioning, hum) and shows only what rises above it.
//!
//! The floor is the quietest moment of the last few seconds ("minimum
//! statistics"). Speech always has gaps between words that dip to the room's
//! level, so talking for a long time never lifts the floor; a fan never dips,
//! so it becomes the floor once it has run for the window.

use std::collections::VecDeque;
use std::sync::Mutex;

/// How far back the quietest moment is looked for.
const FLOOR_WINDOW_SECONDS: f32 = 6.0;
const FLOOR_MIN_DB: f32 = -90.0;
const FLOOR_MAX_DB: f32 = -25.0;
/// Below this many dB above the floor the bar stays empty.
const LEVEL_START_DB: f32 = 6.0;
/// The span from an empty to a full bar.
const LEVEL_SPAN_DB: f32 = 24.0;
/// Sound this far above the floor, held for `SPEECH_HOLD_SECONDS`, counts as
/// someone speaking (or the test sound playing).
const SPEECH_ABOVE_FLOOR_DB: f32 = 14.0;
const SPEECH_MIN_DB: f32 = -55.0;
const SPEECH_HOLD_SECONDS: f32 = 0.25;

#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct LevelReading {
    /// 0…1, for the bar.
    pub level: f32,
    /// Sound clearly above the room right now (held for a quarter second).
    pub is_speech: bool,
    /// The room's background level, in dBFS.
    pub floor_db: f32,
}

struct State {
    /// Recent buffers: (dBFS, seconds), newest last.
    recent: VecDeque<(f32, f32)>,
    loud_seconds: f32,
}

#[derive(uniffi::Object)]
pub struct SpeechLevelMeter {
    state: Mutex<State>,
}

impl Default for SpeechLevelMeter {
    fn default() -> Self {
        Self { state: Mutex::new(State { recent: VecDeque::new(), loud_seconds: 0.0 }) }
    }
}

#[uniffi::export]
impl SpeechLevelMeter {
    #[uniffi::constructor]
    pub fn new() -> Self {
        Self::default()
    }

    /// One buffer's RMS (linear, 0…1) covering `seconds` of audio.
    pub fn push(&self, rms: f32, seconds: f32) -> LevelReading {
        let db = 20.0 * rms.max(0.000_01).log10();
        let seconds = seconds.clamp(0.0, 1.0);
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        state.recent.push_back((db, seconds));
        // Keep just over the window: drop the oldest while the rest still covers it.
        while state.recent.len() > 1 {
            let covered: f32 = state.recent.iter().skip(1).map(|(_, s)| s).sum();
            if covered < FLOOR_WINDOW_SECONDS {
                break;
            }
            state.recent.pop_front();
        }
        let floor = state
            .recent
            .iter()
            .map(|(db, _)| *db)
            .fold(f32::INFINITY, f32::min)
            .clamp(FLOOR_MIN_DB, FLOOR_MAX_DB);

        let above = db - floor;
        let level = ((above - LEVEL_START_DB) / LEVEL_SPAN_DB).clamp(0.0, 1.0);
        if above >= SPEECH_ABOVE_FLOOR_DB && db >= SPEECH_MIN_DB {
            state.loud_seconds += seconds;
        } else {
            state.loud_seconds = 0.0;
        }
        LevelReading { level, is_speech: state.loud_seconds >= SPEECH_HOLD_SECONDS, floor_db: floor }
    }

    /// Forget the room, e.g. after switching to another microphone.
    pub fn reset(&self) {
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        state.recent.clear();
        state.loud_seconds = 0.0;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rms(db: f32) -> f32 {
        10f32.powf(db / 20.0)
    }

    /// Feeds `seconds` of a steady level in 0.1 s buffers.
    fn feed(meter: &SpeechLevelMeter, db: f32, seconds: f32) -> LevelReading {
        let mut last = meter.push(rms(db), 0.1);
        for _ in 1..(seconds / 0.1).round() as usize {
            last = meter.push(rms(db), 0.1);
        }
        last
    }

    #[test]
    fn a_steady_fan_reads_as_silence() {
        // A loud laptop fan: -32 dBFS, which the old mapping drew as half a bar.
        let meter = SpeechLevelMeter::new();
        let reading = feed(&meter, -32.0, 3.0);
        assert_eq!(reading.level, 0.0);
        assert!(!reading.is_speech);
        assert!((reading.floor_db + 32.0).abs() < 0.5);
    }

    #[test]
    fn speech_over_the_fan_fills_the_bar() {
        let meter = SpeechLevelMeter::new();
        feed(&meter, -40.0, 2.0);
        let voice = feed(&meter, -15.0, 0.5);
        assert!(voice.level > 0.7, "{voice:?}");
        assert!(voice.is_speech);
        assert!(voice.floor_db < -39.0, "{voice:?}");
    }

    #[test]
    fn talking_for_a_long_time_keeps_the_bar_up() {
        let meter = SpeechLevelMeter::new();
        feed(&meter, -40.0, 2.0);
        // Twenty seconds of speech: words at -15 dB, a short dip between them.
        let mut last = meter.push(rms(-15.0), 0.1);
        for i in 0..200 {
            let db = if i % 6 == 5 { -38.0 } else { -15.0 };
            let reading = meter.push(rms(db), 0.1);
            if db > -20.0 {
                last = reading;
            }
        }
        assert!(last.level > 0.7, "{last:?}");
        assert!(last.floor_db < -37.0, "{last:?}");
    }

    #[test]
    fn a_click_is_not_speech() {
        let meter = SpeechLevelMeter::new();
        feed(&meter, -50.0, 1.0);
        let click = meter.push(rms(-12.0), 0.1);
        assert!(!click.is_speech);
        assert!(!feed(&meter, -50.0, 0.5).is_speech);
    }

    #[test]
    fn a_noise_that_starts_becomes_the_new_floor() {
        let meter = SpeechLevelMeter::new();
        feed(&meter, -60.0, 1.0);
        // An air conditioner switches on: visible at first, then settled.
        assert!(feed(&meter, -36.0, 0.3).level > 0.0);
        let settled = feed(&meter, -36.0, 8.0);
        assert_eq!(settled.level, 0.0);
        assert!(!settled.is_speech);
    }

    #[test]
    fn a_quieter_room_lowers_the_floor_at_once() {
        let meter = SpeechLevelMeter::new();
        feed(&meter, -35.0, 2.0);
        assert!((meter.push(rms(-60.0), 0.1).floor_db + 60.0).abs() < 0.01);
        meter.reset();
        assert!((meter.push(rms(-20.0), 0.1).floor_db + 25.0).abs() < 0.01, "clamped to the ceiling");
    }

    #[test]
    fn digital_silence_is_safe() {
        let meter = SpeechLevelMeter::new();
        let reading = feed(&meter, -200.0, 1.0);
        assert_eq!(reading.level, 0.0);
        assert!(reading.floor_db >= FLOOR_MIN_DB);
        assert_eq!(meter.push(0.0, 0.1).level, 0.0);
    }
}
