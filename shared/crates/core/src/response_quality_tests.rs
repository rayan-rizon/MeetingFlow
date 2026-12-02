use super::*;

// ── Penalty vectors ──────────────────────────────────────

#[test]
fn length_adherence_below_min() {
    // min 20, wc 5 → ratio 0.25 < 0.35 → 0.45
    assert_eq!(check_length_adherence(5, 20, 60), 0.45);
    // wc 10 → ratio 0.5 → 0.30
    assert_eq!(check_length_adherence(10, 20, 60), 0.30);
    // wc 14 → ratio 0.7 → 0.15
    assert_eq!(check_length_adherence(14, 20, 60), 0.15);
}

#[test]
fn length_adherence_above_max() {
    // max 60, wc 100 → ratio 1.66 > 1.6 → 0.20
    assert_eq!(check_length_adherence(100, 20, 60), 0.20);
    // wc 70 → ratio 1.16 → 0.08
    assert_eq!(check_length_adherence(70, 20, 60), 0.08);
}

#[test]
fn length_adherence_in_range() {
    assert_eq!(check_length_adherence(40, 20, 60), 0.0);
}

#[test]
fn verbatim_blocklist_detected() {
    let text = "In practice, I make the trade-offs explicit early, validate with measurable outcomes, and align the team on execution details now.";
    assert_eq!(check_verbatim_blocklist(text), 0.25);
    assert_eq!(check_verbatim_blocklist("a clean answer"), 0.0);
}

#[test]
fn duplicate_sentences_detected() {
    let dup = "I led a major database migration project successfully. \
                   I led a major database migration project successfully.";
    assert_eq!(check_duplicate_sentences(dup), 0.30);
}

#[test]
fn duplicate_sentences_short_ignored() {
    // Sentences under 25 normalized chars are skipped.
    let text = "Yes it works. Yes it works.";
    assert_eq!(check_duplicate_sentences(text), 0.0);
}

#[test]
fn duplicate_sentences_distinct_ok() {
    let text = "I led a database migration last year quite successfully. \
                    My team improved overall system reliability by a wide margin.";
    assert_eq!(check_duplicate_sentences(text), 0.0);
}

#[test]
fn filler_opening_detected() {
    assert_eq!(check_filler_opening("Certainly! Here is my answer."), 0.15);
    assert_eq!(check_filler_opening("absolutely, this is true"), 0.15);
    assert_eq!(check_filler_opening("My direct answer is this."), 0.0);
}

#[test]
fn placeholders_detected() {
    let cases = [
        ("I worked at [Company Name] before.", 0.25),
        ("Discuss [mention a project] here.", 0.25),
        ("No brackets here at all.", 0.0),
        ("See item [42] above.", 0.0),
    ];
    for (text, expected) in cases {
        assert_eq!(check_placeholders(text), expected);
    }
}

#[test]
fn question_echo_detected() {
    let q = "what are your greatest strengths";
    let resp = "What are your greatest strengths? Well, I focus on systems.";
    assert!(check_question_echo(resp, q) > 0.0);
    assert_eq!(check_question_echo(resp, q), 0.10);
}

#[test]
fn question_echo_low_overlap_ok() {
    let q = "what are your greatest strengths";
    let resp = "I excel at distributed systems and reliability work.";
    assert_eq!(check_question_echo(resp, q), 0.0);
}

#[test]
fn minimum_substance_standard_too_short() {
    assert_eq!(
        check_minimum_substance(3, ResponseBand::Standard, "Too short here", false),
        0.40
    );
}

#[test]
fn minimum_substance_standard_short_incomplete() {
    // 7 words, no terminal punctuation → 0.30
    assert_eq!(
        check_minimum_substance(
            7,
            ResponseBand::Standard,
            "this is a fairly short answer here",
            false
        ),
        0.30
    );
}

#[test]
fn minimum_substance_short_band() {
    assert_eq!(
        check_minimum_substance(2, ResponseBand::Short, "two words", false),
        0.20
    );
    assert_eq!(
        check_minimum_substance(4, ResponseBand::Short, "four words right here", false),
        0.0
    );
}

#[test]
fn minimum_substance_micro_band_ok() {
    assert_eq!(
        check_minimum_substance(1, ResponseBand::Micro, "Hi", false),
        0.0
    );
}

#[test]
fn minimum_substance_roleplay_complete_short_ok() {
    assert_eq!(
        check_minimum_substance(3, ResponseBand::Standard, "Yes I agree.", true),
        0.0
    );
}

#[test]
fn language_mismatch_penalty() {
    let cases = [
        (Some("fr"), Some("es"), 0.20),
        (Some("es"), Some("es"), 0.0),
        (Some("fr"), Some("en"), 0.20),
        (Some("bn"), Some("en"), 0.20),
        (Some("en"), Some("en"), 0.0),
        (Some("nb"), Some("no"), 0.0),
        (Some("nn-NO"), Some("no"), 0.0),
        (Some("zh-Hans"), Some("zh"), 0.0),
        (Some("fr"), Some("auto"), 0.0),
        (Some("fr"), None, 0.0),
        (None, Some("es"), 0.0),
    ];
    for (detected, expected_language, expected_penalty) in cases {
        assert_eq!(
            check_language_mismatch(detected, expected_language),
            expected_penalty
        );
    }
}

// ── Unbalanced delimiters ────────────────────────────────

#[test]
fn unbalanced_bold() {
    assert!(has_unbalanced_delimiters("This is **bold but unclosed"));
    assert!(!has_unbalanced_delimiters("This is **bold** and closed"));
}

#[test]
fn unbalanced_backtick() {
    assert!(has_unbalanced_delimiters("Use `code here unclosed"));
    assert!(!has_unbalanced_delimiters("Use `code` here"));
}

#[test]
fn unbalanced_brackets() {
    let cases = [
        ("an open ( paren", true),
        ("an open [ bracket", true),
        ("an open { brace", true),
        ("(closed) [pairs] {ok}", false),
    ];
    for (text, expected) in cases {
        assert_eq!(has_unbalanced_delimiters(text), expected);
    }
}

// ── isLikelyCutOff ───────────────────────────────────────

#[test]
fn cutoff_error_prefix() {
    assert!(quality_is_likely_cut_off(
        "ERROR: failure happened here now".to_string(),
        6,
        false,
        false,
        false
    ));
}

#[test]
fn cutoff_below_min_words_not_flagged() {
    assert!(!quality_is_likely_cut_off(
        "short bit".to_string(),
        6,
        false,
        false,
        false
    ));
}

#[test]
fn cutoff_suspicious_end_char() {
    assert!(quality_is_likely_cut_off(
        "I worked on a project that improved performance and scaled the".to_string(),
        6,
        false,
        false,
        false
    ));
    // ends with comma → suspicious
    assert!(quality_is_likely_cut_off(
        "I worked on a project that improved a lot,".to_string(),
        6,
        false,
        false,
        false
    ));
}

#[test]
fn cutoff_trailing_connector_word() {
    // ends with "and" → connector → cut off
    assert!(quality_is_likely_cut_off(
        "I improved system reliability and reduced latency and".to_string(),
        6,
        false,
        false,
        false
    ));
}

#[test]
fn cutoff_sentence_ending_on_a_connector_word_is_complete() {
    for text in [
        "The monthly payroll is 100,300: 17 engineers multiplied by 5,900 each.",
        "I would take ownership of the migration and see it through to the end of it.",
        "That is exactly what I did on this.",
    ] {
        assert!(
            !quality_is_likely_cut_off(text.to_string(), 6, false, false, false),
            "{text}"
        );
    }
}

#[test]
fn cutoff_hard_stop_complete() {
    assert!(!quality_is_likely_cut_off(
        "I improved system reliability and reduced overall latency by half.".to_string(),
        6,
        false,
        false,
        false
    ));
}

#[test]
fn cutoff_no_ending_long_enough() {
    // No sentence ender, wordCount >= minSignal+8 → cut off
    let text = "I worked extensively on distributed systems and reliability engineering across many large scale production environments globally indeed truly";
    assert!(quality_is_likely_cut_off(
        text.to_string(),
        6,
        false,
        false,
        false
    ));
}

#[test]
fn cutoff_brief_short_allowed() {
    // brief policy + short → allowed even without punctuation
    assert!(!quality_is_likely_cut_off(
        "I really enjoy working here".to_string(),
        4,
        true,
        false,
        true
    ));
}

#[test]
fn cutoff_trailing_fragment_after_sentence() {
    // Sentence ends, then 2+ trailing words with no ender → cut off.
    assert!(quality_is_likely_cut_off(
        "I finished the migration successfully. Then we started another".to_string(),
        6,
        false,
        false,
        false
    ));
}

#[test]
fn truncation_artifact_penalty() {
    // min_words 60 → signal = clamp(20,4,24)=20; long incomplete → 0.45
    let text = "I worked extensively on distributed systems and reliability engineering across many large scale production environments globally indeed truly really very";
    assert_eq!(check_truncation_artifact(text, 60, false, false), 0.45);
}

// ── jaccard + stream + coherence ─────────────────────────

#[test]
fn jaccard_identical_sets() {
    assert_eq!(jaccard_char_similarity("abc", "abc"), 1.0);
    assert_eq!(jaccard_char_similarity("abc", "abcabc"), 1.0);
}

#[test]
fn jaccard_disjoint() {
    assert_eq!(jaccard_char_similarity("abc", "xyz"), 0.0);
}

#[test]
fn stream_checkpoint_short_healthy() {
    assert_eq!(
        stream_checkpoint("too short", "question words here", None, None),
        StreamHealth::Healthy
    );
}

#[test]
fn stream_checkpoint_repetition_warning_or_degenerate() {
    // Heavily repeated content → high jaccard across windows.
    let rep = "abcde ".repeat(40); // 240 chars, very repetitive char set
    let h = stream_checkpoint(&rep, "totally unrelated question tokens", None, None);
    assert!(matches!(
        h,
        StreamHealth::Degenerate | StreamHealth::Warning
    ));
}

#[test]
fn stream_checkpoint_language_degenerate() {
    // 100+ chars, expected non-en, detected mismatch → degenerate.
    let text = "x".repeat(120);
    let h = stream_checkpoint(&text, "q", Some("es"), Some("fr"));
    // repetition of a single char also triggers; ensure non-healthy.
    assert_ne!(h, StreamHealth::Healthy);
}

#[test]
fn stream_language_gate_covers_english_and_normalizes_norwegian() {
    let spanish = "Podemos mejorar la fiabilidad del software con pruebas automáticas, supervisión de los servicios y cambios pequeños que podamos revertir rápidamente si encontramos problemas.";
    assert_eq!(stream_checkpoint(spanish, "software reliability", Some("en"), Some("es")), StreamHealth::Degenerate);
    assert_eq!(stream_checkpoint(spanish, "software reliability", Some("fr"), Some("es")), StreamHealth::Degenerate);
    let norwegian = "Jeg tror vi bør begynne med å finne ut hvilke feil kundene faktisk merker, og prioritere tiltak ut fra hvor ofte de skjer og hvor alvorlige konsekvensene er. Bedre overvåking og grundige tester kan hjelpe oss.";
    assert_ne!(stream_checkpoint(norwegian, "feil kundene merker", Some("no"), Some("nb-NO")), StreamHealth::Degenerate);
    assert_ne!(stream_checkpoint(norwegian, "feil kundene merker", Some("auto"), Some("nb")), StreamHealth::Degenerate);
}

#[test]
fn stream_checkpoint_offtopic_warning() {
    // 150+ chars, diverse chars (low repetition), zero keyword matches.
    let text = "The quick brown fox jumps over a lazy dog while pondering many varied unrelated philosophical musings about life today everywhere somehow indeed truly.";
    assert!(text.chars().count() >= 150);
    let h = stream_checkpoint(text, "kubernetes sharding throughput latency", None, None);
    assert_eq!(h, StreamHealth::Warning);
}

#[test]
fn session_coherence_near_identical() {
    let new = "distributed systems reliability latency throughput scaling performance migration database optimization";
    let prev = vec![
            "distributed systems reliability latency throughput scaling performance migration database optimization".to_string(),
        ];
    assert_eq!(check_session_coherence(new, &prev), 0.05);
}

#[test]
fn session_coherence_distinct_ok() {
    let new = "distributed systems reliability latency throughput scaling performance migration database optimization";
    let prev = vec![
            "marketing strategy customer engagement campaigns branding awareness conversion funnel analytics revenue".to_string(),
        ];
    assert_eq!(check_session_coherence(new, &prev), 0.0);
}

#[test]
fn session_coherence_empty_history() {
    assert_eq!(check_session_coherence("anything here", &[]), 0.0);
}

// ── Aggregate validate + score derived props ─────────────

#[test]
fn validate_clean_response_high_confidence() {
    let score = validate_response_quality(
            "I led a major database migration that reduced query latency by half and improved overall reliability significantly for the whole platform team.".to_string(),
            "tell me about a project".to_string(),
            20,
            60,
            ResponseBand::Standard,
            false,
            false,
            None,
            None,
            0.85,
        );
    assert_eq!(score.total_penalty(), 0.0);
    assert_eq!(score.adjusted_confidence(), 0.85);
    assert!(!score.requires_replacement());
}

#[test]
fn validate_degenerate_requires_replacement() {
    // Very short, incomplete, standard band → big substance + length penalty.
    let score = validate_response_quality(
        "uh".to_string(),
        "describe a complex system you designed recently".to_string(),
        20,
        60,
        ResponseBand::Standard,
        false,
        false,
        None,
        None,
        0.85,
    );
    assert!(score.requires_replacement());
}

#[test]
fn validate_truncation_forces_replacement() {
    // Truncation penalty >= 0.35 alone forces replacement regardless of conf.
    let text = "I worked extensively on distributed systems and reliability engineering across many large scale production environments globally indeed truly really very";
    let score = validate_response_quality(
        text.to_string(),
        "q".to_string(),
        60,
        120,
        ResponseBand::Standard,
        false,
        false,
        None,
        None,
        0.95,
    );
    assert!(score.truncation_penalty >= 0.35);
    assert!(score.requires_replacement());
}

#[test]
fn validate_filler_combines_into_filler_penalty() {
    let score = validate_response_quality(
            "Certainly! I led the migration project successfully and reduced overall latency considerably for the platform.".to_string(),
            "q".to_string(),
            10,
            60,
            ResponseBand::Standard,
            false,
            false,
            None,
            None,
            0.85,
        );
    // filler opening 0.15 rolled into filler_penalty.
    assert!(score.filler_penalty >= 0.15);
}

#[test]
fn is_role_play_helper() {
    let cases = [
        ("Let's pretend you are the CEO", true),
        ("Please act as an interviewer", true),
        ("We will role-play a scenario", true),
        ("Tell me about your background", false),
    ];
    for (text, expected) in cases {
        assert_eq!(is_role_play(text.to_string()), expected);
    }
}

// ── Languages that do not end sentences with ASCII punctuation ────────────

#[test]
fn complete_answers_in_other_scripts_are_not_cut_off() {
    for answer in [
        "私はまず事実と目的を整理して、チームの意見の対立を解決しました。その後、全員が納得できる小さな実験を提案しました。",
        "我先把事实和目标梳理清楚，再和团队一起解决分歧。之后我们提出了一个小实验，让大家都能接受结果。",
        "मैंने पहले तथ्यों और लक्ष्यों को स्पष्ट किया और फिर टीम के साथ मतभेद सुलझाए। इसके बाद हमने एक छोटा प्रयोग किया।",
        "قمت أولاً بتوضيح الحقائق والأهداف ثم حللت الخلاف مع الفريق. بعد ذلك اقترحنا تجربة صغيرة؟",
    ] {
        assert!(
            !quality_is_likely_cut_off(answer.to_string(), 4, false, false, true),
            "flagged as cut off: {answer}"
        );
    }
}

#[test]
fn an_unfinished_answer_in_japanese_is_still_cut_off() {
    // Ends mid-sentence after a complete one.
    assert!(quality_is_likely_cut_off(
        "私はまず事実を整理しました。その後、チームと一緒にさらに".to_string(),
        4,
        false,
        false,
        true
    ));
}

#[test]
fn truncation_keeps_whole_sentences_in_other_scripts() {
    use crate::response_text_processor::truncate_to_last_complete_sentence;
    assert_eq!(
        truncate_to_last_complete_sentence("まず整理しました。次に提案しま".to_string()),
        "まず整理しました。"
    );
    assert_eq!(
        truncate_to_last_complete_sentence("यह पूरा है। यह अधूरा".to_string()),
        "यह पूरा है।"
    );
    // ASCII still works exactly as before.
    assert_eq!(
        truncate_to_last_complete_sentence("Done. And then".to_string()),
        "Done."
    );
}

#[test]
fn length_checks_see_a_japanese_answer_as_the_length_it_is() {
    // ~120 characters is ~60 words, inside a 40-90 word band; as one "word"
    // it scored 0.45 and failed every Japanese answer.
    let answer = "私はまず事実と目的を整理して、チームの意見の対立を解決しました。その後、全員が納得できる小さな実験を提案し、結果を数字で確認しました。最後に、学んだことを共有して次の計画に反映しました。";
    let score = validate_response_quality(
        answer.to_string(),
        "チームでの意見の対立をどのように解決しましたか。".to_string(),
        40,
        90,
        ResponseBand::Standard,
        false,
        false,
        Some("ja".to_string()),
        Some("ja".to_string()),
        0.85,
    );
    assert!(!score.requires_replacement(), "{score:?}");
}

#[test]
fn auto_fix_strips_the_filler_opening_and_capitalises_what_follows() {
    assert_eq!(auto_fix("Sure!  we shipped it."), "We shipped it.");
    assert_eq!(auto_fix("OF COURSE, we shipped it."), "We shipped it.");
    assert_eq!(auto_fix("Sure!"), "");
    // Only an opening counts.
    assert_eq!(auto_fix("We shipped it. Sure!"), "We shipped it. Sure!");
}

#[test]
fn auto_fix_removes_the_stock_line_in_any_case() {
    let text = "Good. IN PRACTICE, I MAKE THE TRADE-OFFS EXPLICIT EARLY, VALIDATE WITH MEASURABLE OUTCOMES, AND ALIGN THE TEAM ON EXECUTION DETAILS done.";
    assert_eq!(auto_fix(text), "Good. done.");
}

#[test]
fn auto_fix_removes_known_placeholders_only() {
    assert_eq!(auto_fix("At [Company Name] I led it."), "At  I led it.");
    assert_eq!(auto_fix("See array[team] and [notes]."), "See array[team] and [notes].");
    // A placeholder does not run across a line break.
    assert_eq!(auto_fix("[Your name\n] stays"), "[Your name\n] stays");
}

#[test]
fn auto_fix_collapses_double_spaces_even_with_nothing_to_strip() {
    assert_eq!(auto_fix("  one  two   three  "), "one two  three");
}

#[test]
fn minimum_substance_treats_every_sentence_terminator_as_complete() {
    // A short Bengali, Hindi, Chinese or Arabic answer that ends in its own full
    // stop is as complete as an English one ending in ".".
    let english = check_minimum_substance(7, ResponseBand::Standard, "this is a fairly short answer here.", false);
    for text in ["এটা একটি খুব ছোট কিন্তু সম্পূর্ণ উত্তর।", "यह एक छोटा लेकिन पूरा उत्तर है॥", "这是一个简短但完整的回答。", "هذا جواب قصير لكنه كامل؟"] {
        assert_eq!(check_minimum_substance(7, ResponseBand::Standard, text, false), english, "{text}");
    }
}
