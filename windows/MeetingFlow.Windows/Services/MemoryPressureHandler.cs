using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Responds to system memory pressure to protect stability.
/// - Warning: trim response cache to 128MB, pause prefetching
/// - Critical: clear cache entirely, unload Whisper model
/// Port of MemoryPressureHandler.swift (macOS).
/// </summary>
public sealed class MemoryPressureHandler
{
    public static readonly MemoryPressureHandler Shared = new();

    private Timer? _checkTimer;
    private readonly object _lock = new();
    private bool _isHandlingPressure;
    private MemoryPressureLevel _currentLevel = MemoryPressureLevel.Normal;
    private const int CheckIntervalMs = 30_000; // Check every 30 seconds

    public MemoryPressureLevel CurrentLevel
    {
        get { lock (_lock) { return _currentLevel; } }
    }

    private MemoryPressureHandler() { }

    /// <summary>Start monitoring memory pressure.</summary>
    public void Start()
    {
        _checkTimer?.Dispose();
        _checkTimer = new Timer(_ => CheckMemoryPressure(), null,
            TimeSpan.FromSeconds(10),
            TimeSpan.FromMilliseconds(CheckIntervalMs));
        AppLogger.Core.Info("MemoryPressureHandler started");
    }

    /// <summary>Stop monitoring.</summary>
    public void Stop()
    {
        _checkTimer?.Dispose();
        _checkTimer = null;
        AppLogger.Core.Info("MemoryPressureHandler stopped");
    }

    private void CheckMemoryPressure()
    {
        try
        {
            var memStatus = new MEMORYSTATUSEX();
            memStatus.dwLength = (uint)Marshal.SizeOf<MEMORYSTATUSEX>();

            if (!GlobalMemoryStatusEx(ref memStatus))
                return;

            var usagePercent = memStatus.dwMemoryLoad;

            // Also check process working set
            using var process = Process.GetCurrentProcess();
            var processMemoryMb = process.WorkingSet64 / (1024 * 1024);

            if (usagePercent >= 90 || processMemoryMb > AppConfig.TargetMemoryBudgetBytes / (1024 * 1024))
            {
                HandleCritical();
            }
            else if (usagePercent >= 80 || processMemoryMb > AppConfig.ReducedMemoryBudgetBytes / (1024 * 1024))
            {
                HandleWarning();
            }
            else
            {
                lock (_lock)
                {
                    if (_currentLevel != MemoryPressureLevel.Normal)
                    {
                        _currentLevel = MemoryPressureLevel.Normal;
                        EventBus.Shared.PublishMemoryPressureChanged(MemoryPressureLevel.Normal);
                    }
                }
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Debug($"Memory pressure check failed: {ex.Message}");
        }
    }

    private void HandleWarning()
    {
        lock (_lock)
        {
            if (_isHandlingPressure) return;
            _isHandlingPressure = true;
            _currentLevel = MemoryPressureLevel.Warning;
        }

        AppLogger.Core.Warning("Memory pressure: WARNING — trimming cache");
        EventBus.Shared.PublishMemoryPressureChanged(MemoryPressureLevel.Warning);

        ThreadPool.QueueUserWorkItem(_ =>
        {
            try
            {
                ResponseCache.Shared.TrimToSize(AppConfig.ReducedMemoryBudgetBytes);
            }
            catch (Exception ex)
            {
                AppLogger.Core.Debug($"Cache trim failed: {ex.Message}");
            }
            finally
            {
                lock (_lock) { _isHandlingPressure = false; }
            }
        });
    }

    private void HandleCritical()
    {
        lock (_lock)
        {
            if (_isHandlingPressure) return;
            _isHandlingPressure = true;
            _currentLevel = MemoryPressureLevel.Critical;
        }

        AppLogger.Core.Error("Memory pressure: CRITICAL — clearing cache");
        EventBus.Shared.PublishMemoryPressureChanged(MemoryPressureLevel.Critical);

        ThreadPool.QueueUserWorkItem(_ =>
        {
            try
            {
                ResponseCache.Shared.Clear();
            }
            catch (Exception ex)
            {
                AppLogger.Core.Debug($"Cache clear failed: {ex.Message}");
            }
            finally
            {
                lock (_lock) { _isHandlingPressure = false; }
            }
        });
    }

    // Win32 interop for memory status
    [StructLayout(LayoutKind.Sequential)]
    private struct MEMORYSTATUSEX
    {
        public uint dwLength;
        public uint dwMemoryLoad;
        public ulong ullTotalPhys;
        public ulong ullAvailPhys;
        public ulong ullTotalPageFile;
        public ulong ullAvailPageFile;
        public ulong ullTotalVirtual;
        public ulong ullAvailVirtual;
        public ulong ullAvailExtendedVirtual;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GlobalMemoryStatusEx(ref MEMORYSTATUSEX lpBuffer);
}
