using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Linq;
using uniffi.meeting_flow_core;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Perceptual fingerprint of a screen capture, used to recognise that the user
/// captured a window that has not visibly changed: a difference hash over a
/// 17×16 grey grid (256 bits), where two captures match when at most
/// <see cref="MatchThreshold"/> bits differ. Hashing the JPEG bytes would hash
/// redraw noise (a blinking caret), and quantising before hashing flips on
/// boundaries; a gradient hash with a bit tolerance avoids both.
///
/// The hash and the match rule are the shared core's (<c>capture_signature.rs</c>),
/// the same functions macOS calls; this class draws the grey grid with GDI+.
/// </summary>
public sealed class CaptureSignature : IEquatable<CaptureSignature>
{
    private static readonly CaptureGrid Grid = MeetingFlowCoreMethods.CaptureGrid();

    public static int GridWidth { get; } = (int)Grid.width;
    public static int GridHeight { get; } = (int)Grid.height;

    /// <summary>Intermediate size before the grid, so a 2560 px capture is area-averaged rather than aliased.</summary>
    public static int ThumbnailMaxPixelSize { get; } = (int)Grid.thumbnailMaxPixelSize;

    /// <summary>How many of the 256 bits may differ and still count as the same screen.</summary>
    public static int MatchThreshold { get; } = (int)MeetingFlowCoreMethods.CaptureSignatureMatchThreshold();

    public static int BitCount => GridHeight * (GridWidth - 1);

    /// <summary>Difference-hash bits, row-major, packed into 64-bit words (MSB first).</summary>
    public IReadOnlyList<ulong> Words => _words;
    private readonly List<ulong> _words;

    /// <summary>Fingerprint of an already-reduced grid: row-major, <see cref="GridWidth"/> × <see cref="GridHeight"/> grey samples.</summary>
    public CaptureSignature(byte[] grayGrid)
    {
        _words = (grayGrid is null ? null : MeetingFlowCoreMethods.CaptureSignatureWords(grayGrid))
            ?? throw new ArgumentException($"expected a {GridWidth}x{GridHeight} grid", nameof(grayGrid));
    }

    /// <summary>Number of bits that differ between two fingerprints.</summary>
    public int DistanceTo(CaptureSignature other) =>
        (int)MeetingFlowCoreMethods.CaptureSignatureDistance(_words, other._words);

    /// <summary>Whether both captures show the same screen, allowing for redraw noise.</summary>
    public bool Matches(CaptureSignature other) => MeetingFlowCoreMethods.CaptureSignaturesMatch(_words, other._words);

    public bool Equals(CaptureSignature? other) =>
        other is not null && Words.SequenceEqual(other.Words);

    public override bool Equals(object? obj) => Equals(obj as CaptureSignature);

    public override int GetHashCode()
    {
        var hash = new HashCode();
        foreach (var word in Words) hash.Add(word);
        return hash.ToHashCode();
    }

    // ── Pixel reduction ───────────────────────────────────────────────────

    /// <summary>Fingerprint of a base64 JPEG, or null if it cannot be decoded (the caller must then skip the cache).</summary>
    public static CaptureSignature? FromBase64Jpeg(string base64)
    {
        try
        {
            using var stream = new MemoryStream(Convert.FromBase64String(base64));
            using var image = Image.FromStream(stream);
            return FromImage(image);
        }
        catch
        {
            return null;
        }
    }

    /// <summary>Fingerprint a captured image before JPEG encoding.</summary>
    public static CaptureSignature? FromImage(Image image)
    {
        try
        {
            var grid = GrayGrid(image);
            return grid is null ? null : new CaptureSignature(grid);
        }
        catch
        {
            return null;
        }
    }

    /// <summary>Two-stage reduction (thumbnail, then grid): one stage would alias.</summary>
    internal static byte[]? GrayGrid(Image source)
    {
        if (source.Width <= 0 || source.Height <= 0) return null;

        double scale = Math.Min(1.0, (double)ThumbnailMaxPixelSize / Math.Max(source.Width, source.Height));
        int thumbWidth = Math.Max(1, (int)Math.Round(source.Width * scale));
        int thumbHeight = Math.Max(1, (int)Math.Round(source.Height * scale));

        using var thumbnail = new Bitmap(thumbWidth, thumbHeight);
        using (var graphics = Graphics.FromImage(thumbnail))
        {
            graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
            graphics.PixelOffsetMode = PixelOffsetMode.HighQuality;
            graphics.DrawImage(source, 0, 0, thumbWidth, thumbHeight);
        }

        using var grid = new Bitmap(GridWidth, GridHeight);
        using (var graphics = Graphics.FromImage(grid))
        {
            graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
            graphics.PixelOffsetMode = PixelOffsetMode.HighQuality;
            graphics.DrawImage(thumbnail, 0, 0, GridWidth, GridHeight);
        }

        var samples = new byte[GridWidth * GridHeight];
        for (int y = 0; y < GridHeight; y++)
        {
            for (int x = 0; x < GridWidth; x++)
            {
                var pixel = grid.GetPixel(x, y);
                samples[y * GridWidth + x] = (byte)((299 * pixel.R + 587 * pixel.G + 114 * pixel.B) / 1000);
            }
        }
        return samples;
    }
}

/// <summary>
/// Remembers what the model read off each screen this session, so capturing a
/// window that has not changed does not pay for a second vision request. A hit
/// must be both visually similar and recent: a perceptual hash cannot see a
/// single figure changing in a table, so the freshness window bounds how stale
/// any displayed reading can be. Port of macOS <c>CaptureReadingCache</c>.
/// </summary>
public sealed class CaptureReadingCache<T> where T : class
{
    /// <summary>Longest a reading may be reused (seconds).</summary>
    public static double MaxAgeSeconds { get; } = MeetingFlowCoreMethods.CaptureReadingMaxAgeS();

    /// <summary>Most readings retained.</summary>
    public static int Limit { get; } = (int)MeetingFlowCoreMethods.CaptureReadingLimit();

    private readonly record struct Entry(CaptureSignature Signature, T Reading, DateTime ReadAt);

    private readonly List<Entry> _entries = new();
    private readonly object _lock = new();

    public int Count { get { lock (_lock) return _entries.Count; } }

    /// <summary>
    /// The most recent reading of this screen, if one is both similar enough and
    /// recent enough to trust. Searched newest-first: if a screen changed and
    /// changed back, the latest reading is the right one to reuse.
    /// </summary>
    public T? Reading(CaptureSignature signature, DateTime? now = null)
    {
        var at = now ?? DateTime.UtcNow;
        lock (_lock)
        {
            // Shared core rule: the newest stored reading of a matching screen read
            // no more than MaxAgeSeconds ago.
            var stamps = _entries
                .Select(entry => new CaptureReadingStamp(@words: entry.Signature.Words.ToList(), @readAtS: Seconds(entry.ReadAt)))
                .ToList();
            return MeetingFlowCoreMethods.CaptureReadingIndex(stamps, signature.Words.ToList(), Seconds(at)) is { } index
                ? _entries[(int)index].Reading
                : null;
        }
    }

    public void Store(T reading, CaptureSignature signature, DateTime? now = null)
    {
        lock (_lock)
        {
            _entries.Add(new Entry(signature, reading, now ?? DateTime.UtcNow));
            if (_entries.Count > Limit)
                _entries.RemoveRange(0, _entries.Count - Limit);
        }
    }

    public void RemoveAll()
    {
        lock (_lock) _entries.Clear();
    }

    private static double Seconds(DateTime time) => time.Ticks / (double)TimeSpan.TicksPerSecond;
}
