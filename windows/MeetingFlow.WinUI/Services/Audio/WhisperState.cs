using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using Microsoft.UI.Dispatching;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Observable download/load state for the on-device Whisper model.
/// Windows parity with macOS <c>WhisperState</c> (WhisperEngine.swift) — drives the
/// download chip in the overlay and the progress card in Settings.
///
/// <see cref="WhisperService"/> writes to <see cref="Shared"/> from a background thread;
/// PropertyChanged is marshalled onto the UI DispatcherQueue so x:Bind updates are
/// UI-thread safe (same pattern as <see cref="EventBus"/>).
/// </summary>
public sealed class WhisperState : INotifyPropertyChanged
{
    public static readonly WhisperState Shared = new();
    private WhisperState() { }

    /// <summary>Capture the main DispatcherQueue on first use from the UI thread.</summary>
    private static DispatcherQueue? _dispatcher;
    public static void Initialize(DispatcherQueue dispatcher) => _dispatcher = dispatcher;

    private OfflineModelPhase _phase;
    private string _failureMessage = string.Empty;
    public OfflineModelPhase Phase { get => _phase; set => Set(ref _phase, value); }
    public string FailureMessage { get => _failureMessage; set { if (Set(ref _failureMessage, value)) Raise(nameof(HasFailure)); } }
    public bool HasFailure => !string.IsNullOrEmpty(FailureMessage);
    private bool _canRepairDownload;
    /// <summary>The model downloaded but would not open: re-downloading it may fix that (macOS parity).</summary>
    public bool CanRepairDownload { get => _canRepairDownload; set => Set(ref _canRepairDownload, value); }
    private bool _isDownloading;
    private double _downloadProgress;
    private string _downloadMessage = string.Empty;
    private bool _isModelReady;

    /// <summary>True while the model is downloading or loading (not yet usable).</summary>
    public bool IsDownloading
    {
        get => _isDownloading;
        set
        {
            if (Set(ref _isDownloading, value))
            {
                Raise(nameof(Headline));
            }
        }
    }

    /// <summary>Download fraction in the range 0..1. Reaches 1 during the load phase.</summary>
    public double DownloadProgress
    {
        get => _downloadProgress;
        set
        {
            if (Set(ref _downloadProgress, value))
            {
                Raise(nameof(PercentText));
                Raise(nameof(IsLoadingPhase));
                Raise(nameof(ShowPercent));
                Raise(nameof(Headline));
            }
        }
    }

    /// <summary>Human-readable status line (e.g. "Downloading… 42%", "Loading model…").</summary>
    public string DownloadMessage
    {
        get => _downloadMessage;
        set => Set(ref _downloadMessage, value);
    }

    /// <summary>True once the model has finished downloading + loading and can transcribe.</summary>
    public bool IsModelReady
    {
        get => _isModelReady;
        set => Set(ref _isModelReady, value);
    }

    /// <summary>Bytes are in; the model is loading/pre-warming (indeterminate phase).</summary>
    public bool IsLoadingPhase => _downloadProgress >= 1.0;

    /// <summary>Whether the numeric percentage should be shown (hidden during the load phase).</summary>
    public bool ShowPercent => _downloadProgress < 1.0;

    /// <summary>"42%" style label, hidden during the load phase.</summary>
    public string PercentText => $"{(int)(_downloadProgress * 100)}%";

    /// <summary>Title shown next to the progress indicator.</summary>
    public string Headline => IsLoadingPhase ? "Loading model…" : "Downloading model";

    // ── INotifyPropertyChanged (UI-thread marshalled) ─────────
    public event PropertyChangedEventHandler? PropertyChanged;

    private bool Set<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        Raise(name);
        return true;
    }

    private void Raise(string? name)
    {
        var dq = _dispatcher;
        if (dq is null || dq.HasThreadAccess)
        {
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
        }
        else
        {
            dq.TryEnqueue(() => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name)));
        }
    }
}
