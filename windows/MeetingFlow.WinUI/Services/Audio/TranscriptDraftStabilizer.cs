using System;
using uniffi.meeting_flow_core;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Converts revisable speech hypotheses into an append-only display draft.
/// Words are promoted only after three consecutive hypotheses agree, while the
/// newest trailing word remains guarded.
///
/// The rules are the shared core's (<c>transcript_draft.rs</c>), the same ledger
/// macOS uses: words compare without edge punctuation, case or Latin accents, and
/// the draft shows the newest hypothesis's spelling.
/// </summary>
public sealed class TranscriptDraftStabilizer
{
    private readonly TranscriptDraftLedger _ledger;

    public TranscriptDraftStabilizer(int agreementCount = 3, int guardedTrailingWords = 1)
    {
        _ledger = new TranscriptDraftLedger((uint)Math.Max(2, agreementCount), (uint)Math.Max(0, guardedTrailingWords));
    }

    public string Ingest(string hypothesis) => _ledger.Ingest(hypothesis);

    public string Text => _ledger.Text();

    public void Reset() => _ledger.Reset();
}
