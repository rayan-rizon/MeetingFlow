using System;
using System.Diagnostics;
using System.Threading;

namespace MeetingFlow.WinUI.Services;

// MemoryPressureLevel enum is defined in EventBus.cs

/// <summary>
/// Monitors GC pressure and system memory to trigger cache trims and pause prefetching.
/// </summary>
public sealed class MemoryPressureHandler : IDisposable
{
    public static readonly MemoryPressureHandler Shared = new();

    private Timer? _pollTimer;
    private MemoryPressureLevel _currentLevel = MemoryPressureLevel.Normal;
    private readonly long _warningThresholdBytes;
    private readonly long _criticalThresholdBytes;

    private MemoryPressureHandler()
    {
        var totalMemory = GC.GetGCMemoryInfo().TotalAvailableMemoryBytes;
        _warningThresholdBytes = (long)(totalMemory * 0.75);
        _criticalThresholdBytes = (long)(totalMemory * 0.90);

        _pollTimer = new Timer(CheckPressure, null, TimeSpan.FromSeconds(10), TimeSpan.FromSeconds(30));
    }

    public MemoryPressureLevel CurrentLevel => _currentLevel;

    private void CheckPressure(object? state)
    {
        try
        {
            var process = Process.GetCurrentProcess();
            var workingSet = process.WorkingSet64;
            var gcInfo = GC.GetGCMemoryInfo();
            var heapSize = gcInfo.HeapSizeBytes;

            MemoryPressureLevel newLevel;
            if (workingSet >= _criticalThresholdBytes || heapSize > _criticalThresholdBytes)
            {
                newLevel = MemoryPressureLevel.Critical;
            }
            else if (workingSet >= _warningThresholdBytes || heapSize > _warningThresholdBytes)
            {
                newLevel = MemoryPressureLevel.Warning;
            }
            else
            {
                newLevel = MemoryPressureLevel.Normal;
            }

            if (newLevel != _currentLevel)
            {
                _currentLevel = newLevel;
                AppLogger.Core.Info($"Memory pressure: {newLevel} (working set: {workingSet / 1024 / 1024}MB)");
                EventBus.Shared.PublishMemoryPressureChanged(newLevel);

                if (newLevel == MemoryPressureLevel.Warning)
                {
                    // macOS: trim the response cache to the reduced budget.
                    ResponseCache.Shared.TrimToSize(AppConfig.ReducedMemoryBudgetBytes);
                }
                else if (newLevel == MemoryPressureLevel.Critical)
                {
                    // macOS: clear the response cache entirely. The speech model is
                    // released by its owner on the same event.
                    ResponseCache.Shared.Clear();
                    GC.Collect(2, GCCollectionMode.Aggressive, true, true);
                    GC.WaitForPendingFinalizers();
                }
            }
        }
        catch { }
    }

    public void Dispose()
    {
        _pollTimer?.Dispose();
        _pollTimer = null;
    }
}
