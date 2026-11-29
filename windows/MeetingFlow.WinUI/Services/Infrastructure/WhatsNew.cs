using System.Text.Json;
using System.Text.Json.Serialization;

namespace MeetingFlow.WinUI.Services;

/// <summary>One change line in a release's notes.</summary>
public sealed record ReleaseChange(
    [property: JsonPropertyName("kind")] string Kind,
    [property: JsonPropertyName("text")] string Text)
{
    /// <summary>Label shown beside the line. Unknown kinds fall back to "New".</summary>
    public string Label => Kind switch { "improved" => "Better", "fixed" => "Fixed", _ => "New" };
}

/// <summary>
/// One release's notes. They come from <c>ReleaseNotes.json</c>, the same file the
/// macOS app bundles (<c>Sources/MeetingFlow/Resources</c>), so a release is
/// described once. Add the entry for a version before building that version.
/// </summary>
public sealed record ReleaseNotes(
    [property: JsonPropertyName("version")] string Version,
    [property: JsonPropertyName("title")] string Title,
    [property: JsonPropertyName("summary")] string Summary,
    [property: JsonPropertyName("changes")] IReadOnlyList<ReleaseChange> Changes)
{
    /// <summary>Adapts the shared release title when rendered on Windows.</summary>
    public string WindowsTitle =>
        Title.Replace(" for Mac", " for Windows", StringComparison.OrdinalIgnoreCase);

    public static IReadOnlyList<ReleaseNotes> Parse(string json)
    {
        try { return JsonSerializer.Deserialize<List<ReleaseNotes>>(json) ?? []; }
        catch (JsonException) { return []; }
    }

    public static IReadOnlyList<ReleaseNotes> LoadBundled()
    {
        try
        {
            string path = Path.Combine(AppContext.BaseDirectory, "ReleaseNotes.json");
            return File.Exists(path) ? Parse(File.ReadAllText(path)) : [];
        }
        catch (IOException) { return []; }
    }
}

/// <summary>Decides whether a launch should show "What's New". macOS parity: <c>WhatsNewPolicy</c>.</summary>
public static class WhatsNewPolicy
{
    /// <param name="existingInstall">Setup was finished before this launch.</param>
    /// <param name="lastSeen">Version recorded at the previous launch; null on a first install.</param>
    /// <returns><c>Show</c>: the notes to display, or null. <c>Record</c>: move the stored version to <paramref name="current"/>.</returns>
    public static (ReleaseNotes? Show, bool Record) Decide(
        string? lastSeen, string current, IReadOnlyList<ReleaseNotes> notes, bool existingInstall = false)
    {
        if (string.IsNullOrWhiteSpace(lastSeen))
        {
            // Fresh install: setup covers it. Existing install: first run of a build with this
            // feature, so the person has never been shown what changed.
            return (existingInstall ? notes.FirstOrDefault(n => n.Version == current) : null, true);
        }
        if (!Version.TryParse(current, out var now)) return (null, false);
        if (!Version.TryParse(lastSeen, out var before)) return (null, true);
        if (now <= before) return (null, false);                         // same version, or a downgrade
        return (notes.FirstOrDefault(n => n.Version == current), true);
    }
}
