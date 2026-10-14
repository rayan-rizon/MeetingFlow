using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Linq;
using System.Numerics;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Perceptual fingerprint of a screen capture, used to recognise that the user
/// captured a window that has not visibly changed. Port of macOS
/// <c>CaptureSignature</c>: a difference hash over a 17×16 grey grid (256 bits),
/// where two captures match when at most <see cref="MatchThreshold"/> bits
/// differ. Hashing the JPEG bytes would hash redraw noise (a blinking caret),
/// and quantising before hashing flips on boundaries; a gradient hash with a
/// bit tolerance avoids both.
/// </summary>
public sealed class CaptureSignature : IEquatable<CaptureSignature>
{
    public const int GridWidth = 17;
    public const int GridHeight = 16;

    /// <summary>Intermediate size before the grid, so a 2560 px capture is area-averaged rather than aliased.</summary>
    public const int ThumbnailMaxPixelSize = 128;

    /// <summary>How many of the 256 bits may differ and still count as the same screen.</summary>
    public const int MatchThreshold = 4;

    public static int BitCount => GridHeight * (GridWidth - 1);

    /// <summary>Difference-hash bits, row-major, packed into 64-bit words (MSB first).</summary>
    public IReadOnlyList<ulong> Words { get; }

    /// <summary>Fingerprint of an already-reduced grid: row-major, <see cref="GridWidth"/> × <see cref="GridHeight"/> grey samples.</summary>
    public CaptureSignature(byte[] grayGrid)
    {
        if (grayGrid is null || grayGrid.Length != GridWidth * GridHeight)
            throw new ArgumentException($"expected a {GridWidth}x{GridHeight} grid", nameof(grayGrid));

        var words = new List<ulong>();
        ulong current = 0;
        int filled = 0;

        for (int row = 0; row < GridHeight; row++)
        {
            for (int column = 0; column < GridWidth - 1; column++)
            {
                byte left = grayGrid[row * GridWidth + column];
                byte right = grayGrid[row * GridWidth + column + 1];
                current = (current << 1) | (left > right ? 1UL : 0UL);
                filled++;
                if (filled == 64)
                {
                    words.Add(current);
                    current = 0;
                    filled = 0;
                }
            }
        }
        if (filled > 0) words.Add(current << (64 - filled));
        Words = words;
    }

    /// <summary>Number of bits that differ between two fingerprints.</summary>
    public int DistanceTo(CaptureSignature other)
    {
        int distance = 0;
        int count = Math.Min(Words.Count, other.Words.Count);
        for (int index = 0; index < count; index++)
            distance += BitOperations.PopCount(Words[index] ^ other.Words[index]);
        return distance;
    }

    /// <summary>Whether both captures show the same screen, allowing for redraw noise.</summary>
    public bool Matches(CaptureSignature other) => DistanceTo(other) <= MatchThreshold;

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
    public const double MaxAgeSeconds = 90;

    /// <summary>Most readings retained.</summary>
    public const int Limit = 24;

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
            for (int index = _entries.Count - 1; index >= 0; index--)
            {
                var entry = _entries[index];
                var age = (at - entry.ReadAt).TotalSeconds;
                if (entry.Signature.Matches(signature) && age <= MaxAgeSeconds && age >= 0)
                    return entry.Reading;
            }
            return null;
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
}
