use super::*;

#[test]
fn future_only_render_cannot_replace_missing_capture_reference() {
    let mut engine = EchoEngine::new();
    engine.render(TimedAudio { samples: &[0.04; 4800], end_ms: 900 });
    let result = engine.capture(TimedAudio { samples: &[0.025; 4800], end_ms: 300 });
    assert!(!result.processed);
    assert_eq!(result.samples, vec![0.025; 4800]);
}

#[test]
fn queued_capture_uses_its_reference_even_when_render_delivery_runs_ahead() {
    let mut engine = EchoEngine::new();
    for end_ms in [300, 600, 900] {
        engine.render(TimedAudio { samples: &[0.04; 4800], end_ms });
    }
    assert!(engine.capture(TimedAudio {
        samples: &[0.025; 4800], end_ms: 300,
    }).processed, "newer render callbacks must not invalidate retained matching frames");
}

#[test]
fn fragment_boundaries_do_not_drop_or_shift_render_samples() {
    let mut whole = EchoEngine::new();
    let mut fragmented = EchoEngine::new();
    let audio: Vec<f32> = (0..4800).map(|i| (i as f32 * 0.17).sin() * 0.04).collect();
    whole.render(TimedAudio { samples: &audio, end_ms: 300 });
    let mut count = 0;
    for fragment in audio.chunks(171) {
        count += fragment.len();
        fragmented.render(TimedAudio { samples: fragment, end_ms: (count / 16) as u64 });
    }
    let expected = whole.capture(TimedAudio { samples: &audio, end_ms: 300 });
    let actual = fragmented.capture(TimedAudio { samples: &audio, end_ms: 300 });
    assert!(actual.processed);
    assert_eq!(actual.samples, expected.samples);
}

#[test]
fn native_render_fragments_cover_independently_phased_microphone_chunks() {
    let mut engine = EchoEngine::new();
    // 512 hardware frames at 48k become 170/171 samples at 16k.
    // Mic delivery trails its timestamp by 85ms; its 300ms chunks are
    // 148ms out of phase with the system chunks in the real capture.
    let mut count = 0usize;
    for fragment in 0..50 {
        let size = if fragment % 3 == 0 { 170 } else { 171 };
        count += size;
        engine.render(TimedAudio {
            samples: &vec![0.04; size],
            end_ms: 10_000 + (count / 16) as u64,
        });
    }
    assert!(
        engine.has_reference(10_448, 4800),
        "reference must arrive before 300ms system chunk assembly"
    );
    assert!(
        engine
            .capture(TimedAudio {
                samples: &[0.025; 4800],
                end_ms: 10_448,
            })
            .processed
    );
}

#[test]
fn microphone_only_speech_is_bit_exact_when_playback_is_silent() {
    let mut engine = EchoEngine::new();
    let silence = vec![0.0; 160];
    let voice: Vec<f32> = (0..160).map(|i| (i as f32 * 0.17).sin() * 0.08).collect();
    for frame in 1..30 {
        let end_ms = frame * 10;
        engine.render(TimedAudio {
            samples: &silence,
            end_ms,
        });
        let result = engine.capture(TimedAudio {
            samples: &voice,
            end_ms,
        });
        assert_eq!(result.samples, voice, "silence has no echo to cancel");
    }
}

#[test]
fn silence_after_playback_keeps_processing_the_acoustic_echo_tail() {
    let mut engine = EchoEngine::new();
    let playback = vec![0.04; 160];
    engine.render(TimedAudio {
        samples: &playback,
        end_ms: 10,
    });
    assert!(
        engine
            .capture(TimedAudio {
                samples: &playback,
                end_ms: 10
            })
            .processed
    );
    engine.render(TimedAudio {
        samples: &[0.0; 160],
        end_ms: 20,
    });
    assert!(
        engine
            .capture(TimedAudio {
                samples: &playback,
                end_ms: 20
            })
            .processed
    );
}

#[test]
fn disabled_processing_is_bit_exact_and_does_not_need_reference() {
    let processor = AcousticEchoProcessor::new(false);
    let samples = vec![0.0, 0.125, -0.75, 1.0];
    let result = processor.process_capture(samples.clone(), 1_000);
    assert_eq!(result.samples, samples);
    assert!(!result.processed);
}

#[test]
fn missing_or_expired_reference_keeps_the_microphone() {
    let processor = AcousticEchoProcessor::new(true);
    let speech = vec![0.04; 4800];
    assert_eq!(
        processor.process_capture(speech.clone(), 300).samples,
        speech
    );
    processor.push_render(vec![0.1; 4800], 300);
    let result = processor.process_capture(speech.clone(), 3_000);
    assert_eq!(result.samples, speech);
    assert!(!result.processed);
}

#[test]
fn disabling_and_reset_clear_reference_and_do_not_destroy_candidate_audio() {
    let processor = AcousticEchoProcessor::new(true);
    processor.push_render(vec![0.1; 4800], 300);
    processor.reset();
    let result = processor.process_capture(vec![0.025; 4800], 600);
    assert!(!result.processed);
    assert_eq!(result.samples, vec![0.025; 4800]);
    processor.set_enabled(false);
    processor.push_render(vec![0.1; 4800], 600);
    let result = processor.process_capture(vec![0.03; 4800], 900);
    assert_eq!(result.samples, vec![0.03; 4800]);
    assert!(!result.processed);
}

#[test]
fn render_only_updates_are_bounded_and_never_block_capture_forever() {
    let processor = AcousticEchoProcessor::new(true);
    for frame in 1..200 {
        processor.push_render(vec![0.0; 4800], frame * 300);
    }
    let start = std::time::Instant::now();
    let result = processor.process_capture(vec![0.05; 4800], 60_000);
    assert_eq!(result.samples.len(), 4800);
    assert!(start.elapsed() < std::time::Duration::from_millis(150));
}

#[test]
fn full_scale_normalized_audio_has_echo_removed_after_learning() {
    let mut engine = EchoEngine::new();
    let mut seed: u32 = 31;
    let mut render = vec![0.0f32; 16000 * 8];
    let mut smoothed = 0.0;
    for sample in &mut render {
        seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
        smoothed = smoothed * 0.65 + ((seed >> 16) as f32 / 65536.0 - 0.5) * 0.12;
        *sample = smoothed;
    }
    let mut incoming_energy = 0.0f64;
    let mut outgoing_energy = 0.0f64;
    for (index, frame) in render.chunks_exact(160).enumerate() {
        let capture: Vec<_> = (0..160)
            .map(|j| {
                let offset = index * 160 + j;
                if offset >= 800 {
                    render[offset - 800] * 0.6
                } else {
                    0.0
                }
            })
            .collect();
        engine.render(TimedAudio {
            samples: frame,
            end_ms: (index as u64 + 1) * 10,
        });
        let result = engine.capture(TimedAudio {
            samples: &capture,
            end_ms: (index as u64 + 1) * 10,
        });
        assert!(result.samples.iter().all(|x| x.is_finite()));
        if index > 600 {
            incoming_energy += capture.iter().map(|x| (*x as f64).powi(2)).sum::<f64>();
            outgoing_energy += result
                .samples
                .iter()
                .map(|x| (*x as f64).powi(2))
                .sum::<f64>();
        }
    }
    let reduction = 10.0 * (incoming_energy / outgoing_energy.max(1e-12)).log10();
    assert!(reduction > 10.0, "echo reduction was only {reduction} dB");
}

#[test]
fn chunked_render_matches_interleaved_frame_processing() {
    let mut frame_engine = EchoEngine::new();
    let mut chunk_engine = EchoEngine::new();
    let mut seed = 74u32;
    let mut audio = vec![0.0f32; 16000 * 3];
    for v in &mut audio {
        seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
        *v = ((seed >> 16) as f32 / 65536.0 - 0.5) * 0.1;
    }
    let mut per_frame = Vec::new();
    for (index, frame) in audio.chunks_exact(160).enumerate() {
        let time = (index as u64 + 1) * 10;
        frame_engine.render(TimedAudio {
            samples: frame,
            end_ms: time,
        });
        per_frame.extend(
            frame_engine
                .capture(TimedAudio {
                    samples: frame,
                    end_ms: time,
                })
                .samples,
        );
    }
    let mut per_chunk = Vec::new();
    for (index, chunk) in audio.chunks_exact(4800).enumerate() {
        let time = (index as u64 + 1) * 300;
        chunk_engine.render(TimedAudio {
            samples: chunk,
            end_ms: time,
        });
        per_chunk.extend(
            chunk_engine
                .capture(TimedAudio {
                    samples: chunk,
                    end_ms: time,
                })
                .samples,
        );
    }
    assert_eq!(
        per_frame, per_chunk,
        "capture callback size must not change DSP scheduling"
    );
}

#[test]
fn capture_scheduling_consumes_a_queued_render_callback_before_processing() {
    let mut engine = EchoEngine::new();
    let (sender, receiver) = mpsc::sync_channel(8);
    sender
        .try_send(Command::Render(vec![0.04; 4800], 600, 0))
        .unwrap();
    let (response, _) = mpsc::sync_channel(1);
    let request = CaptureRequest {
        samples: vec![0.03; 4800],
        end_ms: 600,
        epoch: 0,
        response,
    };
    assert!(!engine.has_reference(600, 4800));
    await_reference(&mut engine, &receiver, &mut VecDeque::new(), &request);
    assert!(engine.has_reference(600, 4800));
    assert!(
        engine
            .capture(TimedAudio {
                samples: &request.samples,
                end_ms: 600
            })
            .processed
    );
}

#[test]
fn first_capture_waits_for_a_reference_arriving_within_the_startup_budget() {
    let processor = AcousticEchoProcessor::new(true);
    let render = processor.clone();
    let producer = std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(2));
        render.push_render(vec![0.04; 160], 10);
    });
    let result = processor.process_capture(vec![0.025; 160], 10);
    producer.join().unwrap();
    assert!(
        result.processed,
        "startup must give queued reference audio its bounded processing opportunity"
    );
    assert_eq!(result.samples.len(), 160);
}

// The preview's real-time budget is for the optimized native library.
// Debug inference may correctly fail open; release runs prove first-frame DSP.
#[cfg(not(debug_assertions))]
#[test]
fn selected_neural_preview_warms_without_enabling_capture() {
    let processor = AcousticEchoProcessor::new(false);
    processor.set_neural_enabled(true);
    // Model preparation is asynchronous and belongs before capture starts.
    std::thread::sleep(Duration::from_millis(500));
    let voice = vec![0.025; 160];
    let disabled = processor.process_capture(voice.clone(), 10);
    assert!(!disabled.processed);
    assert_eq!(disabled.samples, voice);
    processor.set_enabled(true);
    processor.push_render(vec![0.04; 160], 10);
    assert!(
        processor.process_capture(voice, 10).processed,
        "a selected preview must prepare its model before capture is enabled"
    );
}

#[test]
fn automatic_cancellation_runs_only_on_cloud_mic_lanes_that_hear_playback() {
    use AudioOutputKind as K;
    use EchoCancellationDecision as D;
    use EchoCancellationOverride as O;
    let decide = echo_cancellation_decision;
    assert_eq!(decide(O::Automatic, true, true, K::Unknown), D::Cancel);
    assert_eq!(decide(O::Automatic, true, true, K::Speakers), D::Cancel);
    assert_eq!(decide(O::Automatic, true, true, K::Headphones), D::Headphones);
    assert_eq!(decide(O::Automatic, false, true, K::Speakers), D::NoSystemAudio);
    assert_eq!(decide(O::Automatic, true, false, K::Speakers), D::OnDeviceMic);
}

#[test]
fn only_an_os_reported_headset_stands_cancellation_aside() {
    use AudioOutputKind as K;
    // Unknown output (aggregate, USB, HDMI, a failed query) is treated as a
    // room speaker: the canceller stays on.
    for kind in [K::Unknown, K::Speakers] {
        assert_eq!(
            echo_cancellation_decision(EchoCancellationOverride::Automatic, true, true, kind),
            EchoCancellationDecision::Cancel
        );
    }
}

#[test]
fn an_explicit_override_beats_every_automatic_input() {
    use AudioOutputKind as K;
    use EchoCancellationDecision as D;
    use EchoCancellationOverride as O;
    for (system, cloud, kind) in [(true, true, K::Speakers), (false, false, K::Headphones), (true, true, K::Headphones)] {
        assert_eq!(echo_cancellation_decision(O::ForcedOff, system, cloud, kind), D::ForcedOff);
        assert_eq!(echo_cancellation_decision(O::ForcedOn, system, cloud, kind), D::Cancel);
    }
}

#[test]
fn every_capture_names_why_it_was_or_was_not_processed() {
    let disabled = AcousticEchoProcessor::new(false).process_capture(vec![0.02; 160], 10);
    assert_eq!(disabled.bypass, EchoBypassReason::Disabled);

    let processor = AcousticEchoProcessor::new(true);
    assert_eq!(processor.process_capture(vec![0.02; 150], 10).bypass, EchoBypassReason::NotAdmitted);
    assert_eq!(processor.process_capture(vec![f32::NAN; 160], 10).bypass, EchoBypassReason::NotAdmitted);

    processor.push_render(vec![0.0; 160], 10);
    assert_eq!(processor.process_capture(vec![0.02; 160], 10).bypass, EchoBypassReason::SilentReference);

    processor.push_render(vec![0.04; 160], 20);
    let processed = processor.process_capture(vec![0.02; 160], 20);
    assert!(processed.processed);
    assert_eq!(processed.bypass, EchoBypassReason::Processed);
    assert!(processed.processing_micros < 20_000);

    // Playback has happened, but nothing was rendered for this capture's time.
    let missing = processor.process_capture(vec![0.02; 160], 30);
    assert_eq!(missing.bypass, EchoBypassReason::MissingReference);
    assert_eq!(missing.samples, vec![0.02; 160]);
}
