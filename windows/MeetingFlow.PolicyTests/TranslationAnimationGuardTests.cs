using System.Text.RegularExpressions;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// A composition visual has no "Translation" property until SetIsTranslationEnabled runs for its element.
/// Stopping, starting or setting it before then throws "The specified property was not found or cannot be
/// animated". Measured live on Windows (2026-12-06): AnswerSkeleton.Stop and ShimmerStatusLine.Settle
/// threw it when an answer started, so the answer was abandoned, and again on every meeting stop.
public sealed class TranslationAnimationGuardTests
{
    private static string WinUiRoot()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Views"))) dir = dir.Parent;
        return Path.Combine(dir!.FullName, "MeetingFlow.WinUI");
    }

    private static readonly Regex MethodStart = new(@"^\s*(?:private|public|internal|protected)[^;=]*\([^;]*$", RegexOptions.Multiline);
    private static readonly Regex TouchesTranslation = new(@"(?<!Properties\.)(StopAnimation|StartAnimation)\(""Translation|(?<!Properties\.)Properties\.InsertVector3\(""Translation");

    [Fact]
    public void TranslationIsEnabledBeforeItIsTouched()
    {
        var failures = new List<string>();
        foreach (var file in Directory.GetFiles(WinUiRoot(), "*.cs", SearchOption.AllDirectories))
        {
            if (file.Contains($"{Path.DirectorySeparatorChar}obj{Path.DirectorySeparatorChar}") || file.Contains($"{Path.DirectorySeparatorChar}bin{Path.DirectorySeparatorChar}")) continue;
            var text = File.ReadAllText(file);
            foreach (Match touch in TouchesTranslation.Matches(text))
            {
                var methodStart = MethodStart.Matches(text).Where(m => m.Index < touch.Index).Select(m => m.Index).DefaultIfEmpty(0).Max();
                var before = text[methodStart..touch.Index];
                if (!before.Contains("SetIsTranslationEnabled"))
                    failures.Add($"{Path.GetFileName(file)} line {text[..touch.Index].Count(c => c == '\n') + 1}");
            }
        }
        Assert.True(failures.Count == 0, "Translation touched before SetIsTranslationEnabled: " + string.Join(", ", failures));
    }
}
