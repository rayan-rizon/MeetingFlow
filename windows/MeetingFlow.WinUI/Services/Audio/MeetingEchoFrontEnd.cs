using System;
using System.Linq;
using System.Threading;
using uniffi.meeting_flow_core;

namespace MeetingFlow.WinUI.Services;

/// <summary>The same bounded AEC worker used by macOS, before any STT model.</summary>
internal sealed class MeetingEchoFrontEnd : IDisposable
{
    private int _enabled;
    private readonly AcousticEchoProcessor _core = new(false);
    internal MeetingEchoFrontEnd(bool neuralEnabled = false)
    {
        _core.SetNeuralEnabled(neuralEnabled);
    }
    internal void SetNeuralEnabled(bool enabled) => _core.SetNeuralEnabled(enabled);
    internal void SetEnabled(bool enabled)
    {
        Volatile.Write(ref _enabled, enabled ? 1 : 0);
        _core.SetEnabled(enabled);
    }
    internal void Reset() => _core.Reset();
    internal void Render(AudioChunk chunk)
    {
        if (Volatile.Read(ref _enabled) == 0 || chunk.CaptureEndMs == 0) return;
        _core.PushRender(chunk.Samples.ToList(), chunk.CaptureEndMs);
    }
    internal AudioChunk Capture(AudioChunk chunk)
    {
        if (Volatile.Read(ref _enabled) == 0 || chunk.CaptureEndMs == 0) return chunk;
        var result = _core.ProcessCapture(chunk.Samples.ToList(), chunk.CaptureEndMs);
        if (!result.processed) return chunk;
        var samples = result.samples.ToArray();
        double squares = samples.Sum(sample => (double)sample * sample);
        return chunk with { Samples = samples, RMSEnergy = (float)Math.Sqrt(squares / samples.Length), EchoProcessed = true };
    }
    public void Dispose() => _core.Dispose();
}
