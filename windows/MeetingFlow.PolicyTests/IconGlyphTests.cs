using System.Text.RegularExpressions;
using Xunit;

namespace MeetingFlow.PolicyTests;

// AppIcon draws an unknown glyph string as text, so "lock-simple" without the ph: prefix shows as a row of
// missing-glyph boxes (seen next to "Secure checkout" and "~35 h of meetings").
public sealed class IconGlyphTests
{
    // Every mapped symbol must be drawable: a name missing from the library and the hand-drawn set fell back to
    // the Segoe font, a thinner design than every other icon (8 code points did, 2026-12-06).
    [Fact]
    public void EveryMappedSymbolIsInTheLibraryOrHandDrawn()
    {
        var source = File.ReadAllText(Path.Combine(Root(), "Controls", "AppIcon.cs"));
        var custom = Regex.Matches(source, @"\[""([a-z0-9-]+)""\]\s*=\s*""M").Select(m => m.Groups[1].Value).ToHashSet();
        var missing = Regex.Matches(source, @"=\s*new\(""([a-z0-9-]+)""")
            .Select(m => m.Groups[1].Value)
            .Where(n => !custom.Contains(n) && !MeetingFlow.WinUI.Controls.AppIconLibrary.Bold.ContainsKey(n))
            .Distinct().ToList();
        Assert.True(missing.Count == 0, "symbols with no drawing: " + string.Join(", ", missing));
        foreach (var codePoint in new[] { "E765", "E930", "E8FD", "E8D2", "E787", "E706", "E8EF" })
            Assert.Contains($"[\"\\u{codePoint}\"]", source);
    }

    [Fact]
    public void EveryPhosphorReferenceExistsInAllBundledWeights()
    {
        var missing = new List<string>();
        foreach (var file in Directory.EnumerateFiles(Root(), "*", SearchOption.AllDirectories)
                     .Where(f => Path.GetExtension(f) is ".cs" or ".xaml")
                     .Where(f => !f.Split(Path.DirectorySeparatorChar).Any(p => p is "bin" or "obj")))
        {
            var source = Regex.Replace(File.ReadAllText(file), @"//[^\r\n]*", "");
            foreach (Match match in Regex.Matches(source, """["']ph:([a-z0-9-]+)["']"""))
            {
                var glyph = match.Groups[1].Value;
                var name = glyph.EndsWith("-fill", StringComparison.Ordinal) ? glyph[..^5] : glyph;
                if (!MeetingFlow.WinUI.Controls.AppIconLibrary.Regular.ContainsKey(name)
                    || !MeetingFlow.WinUI.Controls.AppIconLibrary.Bold.ContainsKey(name)
                    || !MeetingFlow.WinUI.Controls.AppIconLibrary.Fill.ContainsKey(name))
                    missing.Add($"{Path.GetFileName(file)}: {glyph}");
            }
        }
        Assert.True(missing.Count == 0, "missing bundled icons: " + string.Join(", ", missing.Distinct()));
    }

    private static string Root()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Views"))) dir = dir.Parent;
        return Path.Combine(dir!.FullName, "MeetingFlow.WinUI");
    }

    [Fact]
    public void EveryNamedGlyphResolvesToAnIcon()
    {
        var root = Root();
        var map = Regex.Matches(File.ReadAllText(Path.Combine(root, "Controls", "AppIcon.cs")), "\\[\"([a-z-]+)\"\\] = (?:new|\"M)")
            .Select(m => m.Groups[1].Value).ToHashSet();
        var bad = new List<string>();
        foreach (var file in Directory.EnumerateFiles(root, "*.xaml", SearchOption.AllDirectories)
                     .Where(f => !f.Contains($"{Path.DirectorySeparatorChar}obj{Path.DirectorySeparatorChar}") && !f.Contains($"{Path.DirectorySeparatorChar}bin{Path.DirectorySeparatorChar}")))
        {
            foreach (Match m in Regex.Matches(File.ReadAllText(file), "<controls:AppIcon[^>]*?Glyph=\"([a-z][a-z0-9-]*)\""))
            {
                var g = m.Groups[1].Value;
                if (!map.Contains(g) && !(g.EndsWith("-fill", StringComparison.Ordinal) && map.Contains(g[..^5])))
                    bad.Add($"{Path.GetFileName(file)}: {g}");
            }
        }
        Assert.True(bad.Count == 0, "unresolved icon names: " + string.Join(", ", bad));
    }
}

// A theme brush defined in a Grid's own Resources is not visible to that Grid's own properties, only to its
// children. The onboarding root used {ThemeResource ObBg} for its own Background, so the window failed to
// construct ("Cannot find a Resource with the Name/Key ObBg") and the first-run wizard never opened.
public sealed class OnboardingResourceScopeTests
{
    [Fact]
    public void RootDoesNotUseABrushDefinedInItsOwnResources()
    {
        var path = Path.Combine(AppContext.BaseDirectory, "OnboardingWindow.xaml");
        var doc = System.Xml.Linq.XDocument.Load(path);
        System.Xml.Linq.XNamespace x = "http://schemas.microsoft.com/winfx/2006/xaml";
        var window = doc.Root!;
        var content = window.Elements().First();
        var resources = content.Elements().FirstOrDefault(e => e.Name.LocalName == "Grid.Resources");
        if (resources is null) return;
        var keys = resources.Descendants().Select(e => e.Attribute(x + "Key")?.Value).Where(k => k is not null).ToHashSet();
        foreach (var attr in content.Attributes())
            foreach (var key in keys)
                Assert.False(attr.Value.Contains($"Resource {key}}}", StringComparison.Ordinal),
                    $"{content.Name.LocalName}.{attr.Name.LocalName} uses {key} from its own Resources");
    }
}

// macOS selects a reply mode with an orange disc and a white mark; WinUI's default radio is system blue.
public sealed class SettingsRadioBrandTests
{
    [Fact]
    public void SettingsRadiosUseTheBrandOrange()
    {
        var xaml = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "SettingsWindow.xaml"));
        foreach (var key in new[] { "RadioButtonOuterEllipseCheckedFill", "RadioButtonOuterEllipseCheckedStroke", "RadioButtonCheckGlyphFill" })
            Assert.Contains($"x:Key=\"{key}\"", xaml);
        Assert.Contains("x:Key=\"RadioButtonOuterEllipseCheckedFill\" Color=\"#FF5500\"", xaml);
    }
}
