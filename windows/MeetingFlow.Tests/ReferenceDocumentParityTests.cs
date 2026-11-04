using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using MeetingFlow.WinUI.Services;
using uniffi.meeting_flow_core;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// Parity with macOS ReferenceDocumentTests: text extraction on this PC and
/// passage retrieval in the shared core.
/// </summary>
public sealed class ReferenceDocumentParityTests
{
    private static MemoryStream Docx(params string[] paragraphs)
    {
        var buffer = new MemoryStream();
        using (var zip = new ZipArchive(buffer, ZipArchiveMode.Create, leaveOpen: true))
        {
            var body = string.Concat(paragraphs.Select(p => $"<w:p><w:r><w:t>{p}</w:t></w:r></w:p>"));
            using var writer = new StreamWriter(zip.CreateEntry("word/document.xml").Open());
            writer.Write($"<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>{body}</w:body></w:document>");
        }
        buffer.Position = 0;
        return buffer;
    }

    [Fact]
    public void WordAndTextFiles_AreReadOnDevice()
    {
        var text = ReferenceDocumentStore.ExtractText("pricing.docx",
            Docx("The Growth plan costs $199 per month.", "Onboarding takes two weeks."));
        Assert.Equal("The Growth plan costs $199 per month.\n\nOnboarding takes two weeks.", ReferenceDocumentStore.Cleaned(text));

        var markdown = new MemoryStream(Encoding.UTF8.GetBytes("# Notes\nDiscount   up to 15%"));
        Assert.Equal("# Notes\nDiscount up to 15%", ReferenceDocumentStore.Cleaned(ReferenceDocumentStore.ExtractText("notes.md", markdown)));

        Assert.Throws<System.InvalidOperationException>(() =>
            ReferenceDocumentStore.ExtractText("broken.pdf", new MemoryStream(Encoding.UTF8.GetBytes("not a pdf"))));
    }

    [Fact]
    public void Answers_GetOnlyThePassagesTheQuestionIsAbout()
    {
        using var library = new ReferenceLibrary(new System.Collections.Generic.List<ReferenceDocument>()
        {
            new ReferenceDocument("pricing.pdf", "The Growth plan costs $199 per month and includes SSO."),
            new ReferenceDocument("security.pdf", "Data is encrypted at rest with AES-256 and stored in Frankfurt."),
        });
        Assert.Equal(new[] { "security.pdf" },
            library.RelevantExcerpts("Where is our data stored?", 3).Select(e => e.document));
        Assert.Empty(library.RelevantExcerpts("How was your weekend?", 3));
        Assert.Equal(5, ReferenceDocumentStore.MaxDocuments);
    }
}
