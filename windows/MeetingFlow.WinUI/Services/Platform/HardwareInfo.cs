using System;
using System.Management;
using System.Runtime.InteropServices;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Detects hardware capabilities (CPU family, GPU availability, RAM)
/// for hardware-aware model selection and compute optimization.
/// </summary>
public sealed class HardwareInfo
{
    public static readonly HardwareInfo Current = new();

    public enum CpuFamily { IntelCore, AmdRyzen, AmdOther, Arm64, Unknown }
    public enum ComputeTier { Low = 0, Medium = 1, High = 2 }

    public CpuFamily Cpu { get; }
    public bool HasDedicatedGpu { get; }
    public bool IsArm64 { get; }
    public int PhysicalMemoryGB { get; }
    public int ProcessorCount { get; }
    public ComputeTier Tier { get; }
    public string CpuBrand { get; }

    private HardwareInfo()
    {
        ProcessorCount = Environment.ProcessorCount;
        IsArm64 = RuntimeInformation.ProcessArchitecture == Architecture.Arm64;
        PhysicalMemoryGB = (int)(GC.GetGCMemoryInfo().TotalAvailableMemoryBytes / (1024L * 1024 * 1024));
        CpuBrand = DetectCpuBrand();

        if (IsArm64)
            Cpu = CpuFamily.Arm64;
        else if (CpuBrand.Contains("Intel", StringComparison.OrdinalIgnoreCase))
            Cpu = CpuFamily.IntelCore;
        else if (CpuBrand.Contains("Ryzen", StringComparison.OrdinalIgnoreCase))
            Cpu = CpuFamily.AmdRyzen;
        else if (CpuBrand.Contains("AMD", StringComparison.OrdinalIgnoreCase))
            Cpu = CpuFamily.AmdOther;
        else
            Cpu = CpuFamily.Unknown;

        HasDedicatedGpu = DetectDedicatedGpu();
        Tier = DeriveComputeTier();

        AppLogger.Core.Info(
            $"HardwareInfo: {CpuBrand} | GPU={HasDedicatedGpu} | RAM={PhysicalMemoryGB}GB | " +
            $"cores={ProcessorCount} | tier={Tier}");
    }

    public string RecommendedWhisperModel => Tier switch
    {
        ComputeTier.High => "small",
        ComputeTier.Medium => "base.en",
        _ => "tiny.en"
    };

    public bool CanPrefetch => Tier >= ComputeTier.Medium && PhysicalMemoryGB >= 8;

    private ComputeTier DeriveComputeTier()
    {
        if (ProcessorCount >= 8 && PhysicalMemoryGB >= 16)
            return ComputeTier.High;
        if (HasDedicatedGpu && PhysicalMemoryGB >= 8)
            return ComputeTier.High;
        if (ProcessorCount >= 4 && PhysicalMemoryGB >= 8)
            return ComputeTier.Medium;
        return ComputeTier.Low;
    }

    private static string DetectCpuBrand()
    {
        try
        {
            using var searcher = new ManagementObjectSearcher("SELECT Name FROM Win32_Processor");
            foreach (var obj in searcher.Get())
                return obj["Name"]?.ToString() ?? "Unknown";
        }
        catch { }
        return "Unknown";
    }

    private static bool DetectDedicatedGpu()
    {
        try
        {
            using var searcher = new ManagementObjectSearcher(
                "SELECT AdapterCompatibility, AdapterRAM FROM Win32_VideoController");
            foreach (var obj in searcher.Get())
            {
                var compat = obj["AdapterCompatibility"]?.ToString() ?? "";
                var ram = Convert.ToInt64(obj["AdapterRAM"] ?? 0);
                if (ram > 512 * 1024 * 1024 &&
                    (compat.Contains("NVIDIA", StringComparison.OrdinalIgnoreCase) ||
                     compat.Contains("AMD", StringComparison.OrdinalIgnoreCase) ||
                     compat.Contains("ATI", StringComparison.OrdinalIgnoreCase)))
                    return true;
            }
        }
        catch { }
        return false;
    }
}
