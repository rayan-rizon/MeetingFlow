using System;
using System.Collections.Generic;
using System.Linq;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Session-owned capture results. Generation tokens prevent an analysis that
/// finishes after stop/reset from entering the next meeting's report.
/// </summary>
internal sealed class SessionCaptureStore
{
    internal static readonly SessionCaptureStore Shared = new();
    private readonly object _gate = new();
    private readonly List<ReportCapture> _captures = new();
    private long _generation;
    private bool _active;
    public long Generation { get { lock (_gate) return _generation; } }

    public void Begin()
    {
        lock (_gate) { _generation++; _active = true; _captures.Clear(); }
    }

    public void Record(long generation, ReportCapture capture)
    {
        lock (_gate)
        {
            if (!_active || generation != _generation) return;
            int index = _captures.FindIndex(item => item.Id == capture.Id);
            if (index >= 0) _captures[index] = capture;
            else _captures.Add(capture);
        }
    }

    public List<ReportCapture> Finish()
    {
        lock (_gate)
        {
            _active = false;
            _generation++;
            var result = _captures.ToList();
            _captures.Clear();
            return result;
        }
    }
}
