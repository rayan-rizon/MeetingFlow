using System.Text.RegularExpressions;
namespace MeetingFlow.WinUI.Services;
internal static class TranscriptSegmentReconciliation {
 internal static bool MatchesCombined(string text, IEnumerable<string> segments) {
  string Normalize(string s) => string.Join(" ", Regex.Matches(s.ToLowerInvariant(), @"[\p{L}\p{N}]+").Select(m => m.Value));
  string candidate = Normalize(text);
  if (candidate.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length < 6) return false;
  var parts = segments.TakeLast(6).Select(Normalize).Where(s => s.Length > 0).ToArray();
  for (int start = 0; start < parts.Length - 1; start++)
   for (int end = start + 2; end <= parts.Length; end++)
    if (string.Join(" ", parts[start..end]) == candidate) return true;
  return false;
 }
}
