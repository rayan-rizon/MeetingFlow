using System;
using System.Collections.Generic;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Words the live transcriber should expect in this meeting: the user's name,
/// the target company and distinctive terms from the job description and
/// résumé. Soniox lanes send the first ten to the provider (<c>context.terms</c>);
/// every final transcript, on any engine, is corrected against the full list on
/// this PC for free (<see cref="Correct"/>). Built by the shared core
/// (<c>stt_vocabulary.rs</c>); mirrors macOS <c>STTVocabulary</c>.
/// </summary>
internal static class SttVocabulary
{
    /// <summary>Terms sent to the provider: Soniox bills context per stream, and ten
    /// short terms keep that inside the lease's cost buffer. Must match
    /// MAX_KEYTERMS in flux-relay/keyterms.ts. Correction uses the full list.</summary>
    internal const int MaxProviderTerms = 10;

    private static volatile IReadOnlyList<string> _current = Array.Empty<string>();

    /// <summary>The terms every new or resumed lane is opened with.</summary>
    internal static IReadOnlyList<string> Current => _current;

    /// <summary>Rebuild from the signed-in account and the active profile.</summary>
    internal static void Refresh()
    {
        var profile = ProfileManager.Shared.ActiveProfile;
        _current = Build(SupabaseService.Shared.CurrentUser?.FullName ?? string.Empty, profile);
        AppLogger.STT.Info($"Live transcription vocabulary: {_current.Count} terms");
    }

    internal static IReadOnlyList<string> Build(string fullName, UserProfileModel profile)
    {
        try
        {
            return CoreMethods.SttKeyterms(
                fullName,
                MeetingModePolicy.KeytermCompany(profile.MeetingType, profile.CompanyName, profile.MeetingContext),
                profile.Role ?? string.Empty,
                profile.JobDescription ?? string.Empty,
                profile.ResumeText ?? string.Empty);
        }
        catch (Exception ex)
        {
            // Vocabulary is a hint; a core failure must never block a lane.
            AppLogger.STT.Warning($"Live transcription vocabulary unavailable: {ex.Message}");
            return Array.Empty<string>();
        }
    }

    /// <summary>
    /// <paramref name="text"/> with spellings of technical vocabulary terms fixed
    /// ("postgres QL" → "PostgreSQL"). Free and on this PC; names and ordinary words
    /// are never changed (<c>correct_transcript_vocabulary</c> in the shared core).
    /// </summary>
    internal static string Correct(string text)
    {
        var terms = _current;
        if (terms.Count == 0 || string.IsNullOrEmpty(text)) return text;
        try
        {
            return CoreMethods.CorrectTranscriptVocabulary(text, [.. terms]);
        }
        catch (Exception ex)
        {
            AppLogger.STT.Warning($"Vocabulary correction unavailable: {ex.Message}");
            return text;
        }
    }

    internal static void SetForTesting(IReadOnlyList<string> terms) => _current = terms;
}
