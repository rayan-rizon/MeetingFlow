//! Turn-handling accuracy benchmark.
//!
//! Scripted live-meeting situations are run through `admit_turn`, the one
//! decision that turns finished transcript turns into bubbles, and scored
//! against what a person would expect. It prints a scoreboard per situation;
//! it fails only in strict mode, so a known weakness cannot redden CI.
//!
//!     MEETINGFLOW_ACCURACY=1 cargo test -p meeting-flow-core --test turn_accuracy_benchmark -- --nocapture
//!     MEETINGFLOW_ACCURACY=1 MEETINGFLOW_ACCURACY_STRICT=1 ...   (fail on any miss)
//!
//! What it covers: a question split across two bubbles by a pause, the user's
//! mic hearing the speaker (echo), a real reply that shares words with the
//! question, and the same line committed twice. What it does not cover: audio,
//! the speech engines, or `ContinuationHold` timing (Swift).

use meeting_flow_core::models::SpeakerLabel;
use meeting_flow_core::turn_admission::{
    admit_turn, AdmissionSource, AdmissionTurn, LastHumanTurn, TurnAdmission,
};

const T0: f64 = 1_000.0;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Want {
    Join,
    Separate,
    DropBleed,
    DropRepeat,
    Replace,
}

impl Want {
    fn matches(self, got: &TurnAdmission) -> bool {
        matches!(
            (self, got),
            (Want::Join, TurnAdmission::Continue { .. })
                | (Want::Separate, TurnAdmission::Append)
                | (Want::DropBleed, TurnAdmission::DropBleed)
                | (Want::DropRepeat, TurnAdmission::DropRepeat)
                | (Want::Replace, TurnAdmission::Replace { .. })
        )
    }
}

fn speaker_turn(text: &str, at: f64, voice: &str) -> AdmissionTurn {
    AdmissionTurn {
        id: format!("{text}@{at}"),
        speaker: SpeakerLabel::Interviewer,
        text: text.to_string(),
        time_s: T0 + at,
        confidence: 0.9,
        source: AdmissionSource::SystemAudio,
        speaker_identity_id: Some(voice.to_string()),
        pause_before_s: None,
        latest_fragment: None,
        latest_fragment_s: None,
    }
}

fn mic_turn(text: &str, at: f64) -> AdmissionTurn {
    AdmissionTurn {
        speaker: SpeakerLabel::Candidate,
        source: AdmissionSource::Microphone,
        speaker_identity_id: None,
        ..speaker_turn(text, at, "")
    }
}

struct Case {
    group: &'static str,
    name: String,
    want: Want,
    got: TurnAdmission,
}

/// The speaker said `first`, then `second` after `pause_s` of silence on the
/// provider's clock, in `voice` (a different voice id models a diarization flip).
fn split(group: &'static str, first: &str, second: &str, pause_s: f64, voice: &str, want: Want) -> Case {
    let earlier = speaker_turn(first, 0.0, "v1");
    let mut later = speaker_turn(second, 1.0 + pause_s, voice);
    later.pause_before_s = Some(pause_s);
    let last = LastHumanTurn { id: earlier.id.clone(), added_at_s: T0 + 1.0 };
    let got = admit_turn(vec![earlier], later.clone(), Some(last), later.time_s);
    Case { group, name: format!("{first:?} + {second:?} (pause {pause_s}s, {voice})"), want, got }
}

/// The speaker said `said`; the user's mic produced `heard` `after_s` later.
fn mic_after_speaker(group: &'static str, said: &str, heard: &str, after_s: f64, want: Want) -> Case {
    let earlier = speaker_turn(said, 0.0, "v1");
    let later = mic_turn(heard, after_s);
    let got = admit_turn(vec![earlier], later.clone(), None, later.time_s);
    Case { group, name: format!("said {said:?} / mic {heard:?} (+{after_s}s)"), want, got }
}

/// The same speaker line committed again `after_s` later.
fn restated(group: &'static str, said: &str, again: &str, after_s: f64, want: Want) -> Case {
    let earlier = speaker_turn(said, 0.0, "v1");
    let later = speaker_turn(again, after_s, "v1");
    let got = admit_turn(vec![earlier], later.clone(), None, later.time_s);
    Case { group, name: format!("{said:?} again as {again:?} (+{after_s}s)"), want, got }
}

/// A free-form meeting: `history` in spoken order, then `incoming`. `last` is the
/// incoming speaker's latest human turn, added `last_added_s` after the start.
fn scene(
    group: &'static str,
    name: &str,
    history: Vec<AdmissionTurn>,
    incoming: AdmissionTurn,
    last: Option<(usize, f64)>,
    want: Want,
) -> Case {
    let last = last.map(|(index, added)| LastHumanTurn { id: history[index].id.clone(), added_at_s: T0 + added });
    let got = admit_turn(history, incoming.clone(), last, incoming.time_s);
    Case { group, name: name.to_string(), want, got }
}

fn paused(mut turn: AdmissionTurn, pause_s: f64) -> AdmissionTurn {
    turn.pause_before_s = Some(pause_s);
    turn
}

/// The harder half: interruptions, double-talk, garbled echo, slow engines.
fn hard_cases() -> Vec<Case> {
    let mut all = Vec::new();
    let q = "Can you explain how a hash map handles collisions in practice?";

    // The user speaks while the interviewer is mid-question or between parts.
    let first = speaker_turn("Tell me about the biggest system you have built", 0.0, "v1");
    let mic = mic_turn("Okay so I wanted to mention my background first", 0.2);
    all.push(scene("overlap: both talk at once", "user starts a different sentence over the question", vec![first.clone()], mic, None, Want::Separate));

    let first = speaker_turn("Walk me through the architecture of the last system you built", 0.0, "v1");
    let backchannel = mic_turn("Mm-hmm.", 1.0);
    let rest = paused(speaker_turn("and what trade-offs you made along the way?", 2.0, "v1"), 0.5);
    all.push(scene("overlap: both talk at once", "user says 'mm-hmm' mid-question, question carries on", vec![first.clone(), backchannel.clone()], rest.clone(), Some((0, 1.0)), Want::Join));

    let reply = mic_turn("Sure, I can talk about that.", 2.0);
    let more = paused(speaker_turn("And also tell me about the team.", 2.8, "v1"), 0.5);
    all.push(scene("overlap: both talk at once", "user answers, then interviewer adds a new ask", vec![first, reply], more, Some((0, 1.0)), Want::Separate));

    // The mic's copy lands before the system audio's.
    let mic_first = mic_turn(q, 1.0);
    let system = speaker_turn(q, 2.5, "v1");
    all.push(scene("echo: ordering", "mic copy committed first, then system audio", vec![mic_first], system, None, Want::Replace));

    // Echo in harder shapes.
    let two = "Thanks for joining us today. Can you explain how a hash map handles collisions in practice?";
    all.push(mic_after_speaker("echo: hard shapes", two, "Can you explain how a hash map handles collisions in practice?", 1.0, Want::DropBleed));
    all.push(mic_after_speaker("echo: hard shapes", q, "Can you explain how a hash browns handle collections in practice", 1.5, Want::DropBleed));
    all.push(mic_after_speaker("echo: hard shapes", q, "explain how a hash map handles", 2.0, Want::DropBleed));
    all.push(mic_after_speaker("echo: hard shapes", "Okay.", "Okay.", 0.5, Want::DropBleed));
    all.push(mic_after_speaker("echo: hard shapes", "Okay.", "Okay.", 5.0, Want::Separate));
    all.push(mic_after_speaker("echo: hard shapes", q, q, 9.0, Want::DropBleed));

    // Real speech that looks like echo.
    all.push(mic_after_speaker("reply: looks like echo", q, "So you're asking how a hash map handles collisions in practice?", 2.0, Want::Separate));
    all.push(mic_after_speaker("reply: looks like echo", q, "Right, collisions in practice, so chaining mostly.", 2.5, Want::Separate));
    all.push(mic_after_speaker("reply: looks like echo", "We have 5 engineers on the team.", "We have 15 engineers on the team.", 2.0, Want::Separate));
    all.push(mic_after_speaker("reply: looks like echo", "Do you want to start with the backend or the frontend?", "The backend, let's start with the backend.", 2.0, Want::Separate));
    all.push(mic_after_speaker("reply: looks like echo", "Is that correct?", "Yes, that is correct.", 1.0, Want::Separate));

    // More split shapes.
    let long_unfinished = speaker_turn("Tell me about your experience with distributed systems and", 0.0, "v1");
    let tail = paused(speaker_turn("Kafka and Flink.", 3.0, "v1"), 2.0);
    all.push(scene("split: more shapes", "unfinished on 'and', second fragment is the object", vec![long_unfinished.clone()], tail, Some((0, 1.0)), Want::Join));
    for (first, second, pause, want) in [
        ("So, um,", "tell me about your biggest challenge?", 2.5, Want::Join),
        ("If you had to choose between speed and correctness,", "which would you pick?", 2.2, Want::Join),
        ("I have two questions for you.", "First, tell me about your background.", 1.2, Want::Join),
        ("How long have you worked there?", "Okay, moving on to the system design part.", 1.2, Want::Separate),
        ("Great, thank you for that answer.", "Now, what is your biggest weakness?", 2.5, Want::Separate),
    ] {
        all.push(split("split: more shapes", first, second, pause, "v1", want));
    }
    all.push(split("split: more shapes", "How would you scale this service to ten times the traffic?", "Take your time.", 2.5, "v2", Want::Separate));

    // A monologue that has grown past the join limit stays split.
    let long_text = vec!["word"; 118].join(" ");
    let previous = speaker_turn(&long_text, 0.0, "v1");
    let next = paused(speaker_turn("and a few more words after that.", 1.5, "v1"), 0.5);
    all.push(scene("split: more shapes", "monologue past the 120-word join limit", vec![previous], next, Some((0, 1.0)), Want::Separate));

    // Same question after the user already answered it.
    let asked = speaker_turn(q, 0.0, "v1");
    let answered = mic_turn("Sure. It uses chaining, each bucket holds a list.", 5.0);
    let again = speaker_turn(q, 8.0, "v1");
    all.push(scene("repeat: asked again", "same question after the user answered", vec![asked.clone(), answered], again, None, Want::Separate));
    let reworded = speaker_turn("Could you describe how hash maps deal with collisions?", 20.0, "v1");
    all.push(scene("repeat: asked again", "reworded question 20 seconds later", vec![asked], reworded, None, Want::Separate));

    all
}

fn cases() -> Vec<Case> {
    let mut all = Vec::new();
    all.extend(hard_cases());

    // A complete question followed closely by another sentence is one ask.
    for pause in [0.3, 0.6, 1.0, 1.4] {
        all.push(split("split: complete + quick follow-up", "What's your name?", "And where are you from?", pause, "v1", Want::Join));
    }
    all.push(split("split: complete + quick follow-up", "What's your name?", "And where are you from?", 0.7, "v2", Want::Join));

    // A question that cannot be finished yet stays one ask however long the thinking pause.
    let unfinished = [
        ("Tell me about your experience with", "distributed systems and Kafka."),
        ("Can you walk me through", "how you designed the cache?"),
        ("So the next thing I wanted to ask is", "how do you handle failures?"),
        ("What would you do if the primary database and", "the replica both went down?"),
    ];
    for (first, second) in unfinished {
        for pause in [0.8, 1.4, 2.0, 3.0] {
            all.push(split("split: unfinished + thinking pause", first, second, pause, "v1", Want::Join));
        }
        all.push(split("split: unfinished + voice flip", first, second, 0.7, "v2", Want::Join));
    }

    // Finished thoughts after a real pause are separate asks.
    let separate = [
        ("What's your name?", "Where did you work last?"),
        ("Thanks for joining today.", "Let's start with the first question."),
        ("Walk me through your resume.", "Then tell me why you left."),
    ];
    for (first, second) in separate {
        for pause in [2.0, 3.5] {
            all.push(split("split: finished + real pause", first, second, pause, "v1", Want::Separate));
        }
    }

    // Echo: the mic hears the speaker's own line.
    let q = "Can you explain how a hash map handles collisions in practice?";
    all.push(mic_after_speaker("echo: mic copy of speaker", q, q, 1.0, Want::DropBleed));
    all.push(mic_after_speaker("echo: mic copy of speaker", q, "Can you explain how a hash map handles collision in practice", 1.5, Want::DropBleed));
    all.push(mic_after_speaker("echo: mic copy of speaker", q, "explain how a hash map handles collisions in practice?", 1.0, Want::DropBleed));
    all.push(mic_after_speaker("echo: mic copy of speaker", q, "Can you explain how a hash map handles collisions", 2.0, Want::DropBleed));
    all.push(mic_after_speaker("echo: mic copy of speaker", q, "can you explain how a hashmap handles collisions in practice", 3.0, Want::DropBleed));

    // The user really speaks, sharing words with the question.
    all.push(mic_after_speaker("reply: user shares words with question", q, "Sure. A hash map handles collisions with chaining or open addressing.", 3.0, Want::Separate));
    all.push(mic_after_speaker("reply: user shares words with question", q, "Do you mean how a hash map handles collisions when it resizes?", 2.5, Want::Separate));
    all.push(mic_after_speaker("reply: user shares words with question", q, "Yes, I can explain how a hash map handles collisions in practice. First, chaining.", 4.0, Want::Separate));
    all.push(mic_after_speaker("reply: user shares words with question", "We use Kafka for all our events.", "We don't use Kafka for all our events.", 2.0, Want::Separate));
    all.push(mic_after_speaker("reply: user shares words with question", "Is the deadline on Friday?", "No, the deadline is on Monday.", 1.5, Want::Separate));
    all.push(mic_after_speaker("reply: user shares words with question", "Do you have experience with React?", "Yes, I have three years of experience with React.", 2.0, Want::Separate));

    // Same line committed twice.
    all.push(restated("repeat: provider replays a line", q, q, 6.0, Want::DropRepeat));
    all.push(restated("repeat: provider replays a line", q, "Can you explain how a hash map handles collisions in practice, please?", 8.0, Want::DropRepeat));
    all.push(restated("repeat: provider replays a line", "What is your experience with React in production?", "What is your experience with Vue in production?", 6.0, Want::Separate));
    all.push(restated("repeat: provider replays a line", "Is the service stateless or stateful today?", "Is the service stateful or stateless today?", 6.0, Want::Separate));

    all
}

#[test]
fn turn_accuracy_scoreboard() {
    if std::env::var("MEETINGFLOW_ACCURACY").is_err() {
        eprintln!("skipped: set MEETINGFLOW_ACCURACY=1");
        return;
    }
    let cases = cases();
    let mut groups: Vec<&'static str> = Vec::new();
    for case in &cases {
        if !groups.contains(&case.group) {
            groups.push(case.group);
        }
    }

    let mut passed_total = 0;
    println!("\n{:<44} {:>7}", "situation", "correct");
    for group in &groups {
        let members: Vec<&Case> = cases.iter().filter(|c| c.group == *group).collect();
        let passed = members.iter().filter(|c| c.want.matches(&c.got)).count();
        passed_total += passed;
        println!("{:<44} {:>3}/{:<3} {:>4.0}%", group, passed, members.len(), 100.0 * passed as f64 / members.len() as f64);
    }
    println!("{:<44} {:>3}/{:<3} {:>4.0}%", "ALL", passed_total, cases.len(), 100.0 * passed_total as f64 / cases.len() as f64);

    let misses: Vec<&Case> = cases.iter().filter(|c| !c.want.matches(&c.got)).collect();
    if !misses.is_empty() {
        println!("\nmisses:");
        for miss in &misses {
            let got = match &miss.got {
                TurnAdmission::Append => "Separate".to_string(),
                TurnAdmission::Continue { .. } => "Join".to_string(),
                TurnAdmission::DropBleed => "DropBleed".to_string(),
                TurnAdmission::DropRepeat => "DropRepeat".to_string(),
                TurnAdmission::Replace { .. } => "Replace".to_string(),
            };
            println!("  [{}] wanted {:?}, got {}: {}", miss.group, miss.want, got, miss.name);
        }
    }

    if std::env::var("MEETINGFLOW_ACCURACY_STRICT").is_ok() {
        assert!(misses.is_empty(), "{} accuracy misses", misses.len());
    }
}
