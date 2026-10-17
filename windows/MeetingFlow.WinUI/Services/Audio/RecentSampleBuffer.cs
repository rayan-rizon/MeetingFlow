using System;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Lock-protected circular buffer retaining only the newest fixed number of
/// samples. Appends never shift the retained audio, keeping work bounded on the
/// real-time capture path.
///
/// Port of <c>RecentSampleBuffer.swift</c> (macOS). Used as the Flux resume
/// pre-roll: a lane that stays quiet for an hour costs the same memory as one
/// quiet for a second.
/// </summary>
internal sealed class RecentSampleBuffer
{
    private readonly object _gate = new();
    private readonly int _capacity;
    private readonly float[] _storage;
    private int _startIndex;
    private int _count;

    internal RecentSampleBuffer(int capacity)
    {
        _capacity = Math.Max(0, capacity);
        _storage = new float[_capacity];
    }

    /// <summary>
    /// Append a capture buffer, dropping the oldest samples if it overflows.
    ///
    /// Written as at most two contiguous range copies rather than a per-sample
    /// loop: a chunk carries thousands of samples several times a second, all of
    /// it inside the lock on the capture path.
    /// </summary>
    internal void Append(ReadOnlySpan<float> incoming)
    {
        if (_capacity == 0 || incoming.IsEmpty) return;

        lock (_gate)
        {
            if (incoming.Length >= _capacity)
            {
                incoming[^_capacity..].CopyTo(_storage);
                _startIndex = 0;
                _count = _capacity;
                return;
            }

            int writeStart = (_startIndex + _count) % _capacity;
            int firstRun = Math.Min(incoming.Length, _capacity - writeStart);
            incoming[..firstRun].CopyTo(_storage.AsSpan(writeStart, firstRun));
            if (firstRun < incoming.Length)
            {
                incoming[firstRun..].CopyTo(_storage.AsSpan(0, incoming.Length - firstRun));
            }

            // Overwriting the oldest samples pushes the read cursor forward by
            // exactly the amount that overflowed.
            int overflow = Math.Max(0, _count + incoming.Length - _capacity);
            _startIndex = (_startIndex + overflow) % _capacity;
            _count = Math.Min(_count + incoming.Length, _capacity);
        }
    }

    /// <summary>Take everything retained, oldest first, and reset.</summary>
    internal float[] Drain()
    {
        lock (_gate)
        {
            if (_count == 0) return [];

            var drained = new float[_count];
            int firstRun = Math.Min(_count, _capacity - _startIndex);
            _storage.AsSpan(_startIndex, firstRun).CopyTo(drained);
            if (firstRun < _count)
            {
                _storage.AsSpan(0, _count - firstRun).CopyTo(drained.AsSpan(firstRun));
            }

            _startIndex = 0;
            _count = 0;
            return drained;
        }
    }

    // Keep 300 ms before the first non-silent sample and all subsequent audio.
    // Far below VAD: this removes digital silence, not quiet speech.
    internal static float[] ResumeAudio(float[] samples, int leadInSamples = 4_800)
    {
        int firstAudio = Array.FindIndex(samples, sample => !(float.IsFinite(sample) && Math.Abs(sample) <= .00001f));
        if (firstAudio < 0) firstAudio = samples.Length;
        int start = Math.Max(0, firstAudio - Math.Max(0, leadInSamples));
        return start == 0 ? samples : samples[start..];
    }

    internal void Clear()
    {
        lock (_gate)
        {
            _startIndex = 0;
            _count = 0;
        }
    }
}
