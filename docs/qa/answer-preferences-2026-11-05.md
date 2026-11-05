# Answer preferences — November 5, 2026

## Behavior

Both desktop adapters persist and send the same shared Rust preference contract. Normal answers offer Full answer / Key points. Delivery can follow the existing tone, use conversational phrasing or use polished phrasing. Explicit delivery replaces contraction guidance while preserving the tone's subject focus.

Conversation context includes recent history, summary, archived evidence and pinned turns. Current question excludes those sources in normal prompts, focused-task evidence, factual-validation sources and document-retrieval queries. Profile, documents and current screen remain available. A selected draft remains explicit input to an editing task; it is never independent factual evidence.

Missing personal details use editable cues or Ask me first. The latter produces a labeled **Your input needed** question to the user, rather than asking the interviewer about the user's own biography. Supported personal facts and hypothetical/technical answers remain usable. A profile without a resume cannot establish that conversation-supplied personal facts are unknown. The finalizer therefore preserves labeled requests and does not infer missing human facts from profile emptiness for Ask me first.

Accuracy and confidentiality take precedence. A selected extraction/editing task retains its requested format and length. Personal-detail policy takes precedence over ordinary styling. Talking points overrides ordinary prose/bullet rules. Legacy profiles without preferences retain Full answer, Follow tone, Conversation and Editable cues. Cache identities include the effective preferences. Windows and macOS use the same nested `answerPreferences` wire keys: `format`, `delivery`, `contextScope`, `missingDetails`; absent legacy preferences remain absent.

## Interface and preview

The primary Answer style section shows Format, Tone, Length and one sample preview. Less frequent controls live under a collapsed More options disclosure: Delivery, Remember this conversation, Missing personal details, bullet lists and simple language. Key points disables the full-answer bullet toggle. Platform controls remain native; behavior and preference values match.

The preview uses a single deterministic Rust implementation, with one sample set of facts across tones and lengths. It makes no model request. The old duplicate Swift/C# story samples were removed. Preview updates are immediate, including keyboard changes; there is no forced sample transition. Detailed sample-source context is available on hover rather than occupying the main form.

## Verification

Regression tests cover legacy decoding, persistence, nested wire shape, native-to-Rust mapping, cache identity changes, scope filtering, focused-task sources, reference queries, personal-input preservation, tone/delivery/format/missing-detail combinations and invariant sample facts. The tests exercise production prompt builders and finalization. The scope, conflicting policy, finalizer and wire-shape regressions were observed failing before their fixes.

Eight fresh answer-only native-proxy requests used production Rust prompts with selected new preferences (two models × four cases), temperature 0.4, requested-model provenance, stop termination and no fallback. Manual factual acceptance: Luna 4/4; Haiku 2/4. Both models respected Ask me first on the missing incident and answered the hypothetical normally. Haiku ignored a supplied positive participation fact and added unsupported negatives/emotion to a supplied customer story. No AI judge was used. These eight answers are a small diagnostic sample, not a global accuracy measurement. Raw requests, responses and provider metadata are outside the repository in `/Users/rayanrizon/Documents/Codex/2026-11-05/answer-preferences/`.

The previous model factual-accuracy release hold remains. Preference implementation and portable/native regression proof do not establish universal factual compliance. Windows native UI/device verification and Windows ARM64 build remain separate from portable C# FFI tests. No app publication was performed. The additive sync-validator migration was applied and verified as described below.


## Final checks and live sync

- Final Rust workspace run: 813 core unit tests, 2 QA-binary tests, 10 context probes and one accuracy benchmark passed. The additional format/simple-language regression was red before the explicit effective-language directive was added.
- `bash scripts/verify-stt.sh`: passed. macOS XCTest ran 1,784 tests, skipped 62 opt-in/provider/keychain tests, with zero failures; Swift Testing ran six tests. C# portable/native-FFI policy tests passed 593/593; managed recovery passed 14/14. Native Windows UI and Windows ARM64 device proof remain unperformed on this Mac.
- `make bundle`: compiled and strictly signed the local development app. The compact native Mac settings were opened: Format switches changed the sample immediately, Key points disabled the full-answer bullet control, and closing More options hid the advanced controls. Original effective preferences were restored. More options has an explicit collapsed initial state.
- The first standalone C# run failed to load a stale release dylib (mis-aligned LINKEDIT string pool). The fresh dependency artifact loaded, and regenerating the root artifact repaired loading; subsequent complete native-FFI gates passed. The initial failure is retained in external logs.
- Database regression: the existing live validator rejected the new object with `Unsupported profile field`, reproducing the native app's sync pause. PGlite exercised a real profile write, legacy profile write, invalid/unknown/null preference rejection, stale-revision conflict, denied access, tombstone and setting write. It failed against the baseline and passed after the migration.
- Applied `20261104233643_answer_preferences_sync.sql`, matching the Supabase migration-history version. A checksum guard refuses unexpected concurrent function changes. The function retains SECURITY DEFINER, `search_path=public, pg_temp`, and the same postgres/authenticated/service_role execution grants. The rest of its settings, revision, quota and profile-slot handling is unchanged. A real native Retry changed Sync paused to Synced; a read-only database check confirmed the profile's four persisted preference values at revision 13. No synthetic production profile was created.

The paid model samples above preceded the final UI simplification and the explicit simple-language directive correction. They remain diagnostic evidence, not acceptance of every final setting combination. No additional AI calls were used for layout, preview or database tests.


## Additional runtime check — rapid edits and paired AI outputs

A native Mac UI check exposed a real lost-update bug: a second setting read the old active profile while the first edit was waiting for the 400 ms debounce. The regression failed with three assertions before the fix. Active profile state now publishes immediately, while disk persistence stays debounced; four focused Swift preference tests passed. Native UI retest confirmed Format remains selected across subsequent edits, context toggles update immediately, and original effective preferences were restored (Full answer, Follow tone, Conversation, Editable cues, Balanced, Detailed, bullets off, simple language off). The two new Mac selectors now use the same PillPicker as Tone/Length; Windows uses its existing RoundedComboBox for all selectors.

Eighteen additional answer-only model outputs compared seven fixed-question/fixed-fact preference pairs on Luna, with four Haiku crosschecks for context and missing details. All requested-model identities, stop reasons and no-fallback provenance were verified; no AI judge was used. The first harness attempt skipped before sending any request because no session was restored; a subsequent attempt restored the session and completed all eighteen requests.

Manual findings: context inclusion/exclusion changed access to prior facts as intended on both models; Ask me first produced the labeled input request on both; Luna's editable scaffold stayed within cues. Polished versus Conversational and Formal versus Casual changed contraction use while retaining facts. Comprehensive added an example and another trade-off relative to Concise, but the difference was modest (adaptive length is a ceiling). Both simple-language answers were already plain for the explicitly nontechnical audience, so that pair does not demonstrate a separate toggle effect. Key points produced one bullet containing full sentences rather than concise fragments (partial format failure). Haiku appended an inappropriate personal-example offer after its editable cues (semantic failure). No claim of universal setting compliance is made. The paid comparisons used assembled production Rust prompts through the native authenticated proxy harness, not live microphone capture/streaming UI; full Windows native UI remains unverified on this Mac.

Raw answers and prompts: `/Users/rayanrizon/Documents/Codex/2026-11-05/preferences-paired-runtime/`.

The additional full Swift run exposed a test isolation issue: the legacy tone/length matrix inherited the locally saved explicit Delivery override, then asserted Follow tone wording. It now explicitly clears new preferences while testing legacy tone/length behavior; the separate new-preference matrix continues to check override combinations. This is a fixture-isolation correction, not a relaxation of the production contraction rules.

After isolating saved Delivery in both legacy matrix and golden fixtures, the final full Swift run passed 1,785 XCTest tests with 62 skipped and zero failures, plus six Swift Testing tests. The additional native C# preference checks passed 3/3 after regenerating the loadable native artifact. The rapid-edit regression and native UI retest both passed; the matched selectors were verified in the rebuilt Mac app. The simple-language pair remains inconclusive because the question itself requested a nontechnical explanation. Windows source controls use the existing RoundedComboBox, but native Windows interaction/device tests are still required.
