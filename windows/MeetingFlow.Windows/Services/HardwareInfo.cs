using System;
using System.Linq;
using System.Management;
using System.Runtime.InteropServices;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Detects hardware capabilities (CPU family, GPU availability, RAM)
/// to enable hardware-aware model selection and compute optimization.
/// Port of HardwareInfo.swift (macOS).
/// </summary>
public sealed class HardwareInfo
{
    // ── Singleton ──────────────────────────────────────────────
    public static readonly HardwareInfo Current = new();

    // ── CPU Family ─────────────────────────────────────────────
    public enum CpuFamily
    {
        IntelCore,
        AmdRyzen,
        AmdOther,
        Arm64,
        Unknown
    }

    // ── Compute Tier ───────────────────────────────────────────
    public enum ComputeTier
    {
        Low = 0,
        Medium = 1,
        High = 2
    }

    // ── Properties ─────────────────────────────────────────────

    public CpuFamily Cpu { get; }
    public bool HasDedicatedGpu { get; }
    public bool IsArm64 { get; }
    public int PhysicalMemoryGB { get; }
    public int ProcessorCount { get; }
    public ComputeTier Tier { get; }
    public string CpuBrand { get; }

    // ── Init ───────────────────────────────────────────────────

    private HardwareInfo()
    {
        ProcessorCount = Environment.ProcessorCount;
        IsArm64 = RuntimeInformation.ProcessArchitecture == Architecture.Arm64;

        // Physical memory
        PhysicalMemoryGB = (int)(GC.GetGCMemoryInfo().TotalAvailableMemoryBytes / (1024L * 1024 * 1024));

        // CPU brand string
        CpuBrand = DetectCpuBrand();

        // CPU family
        if (IsArm64)
        {
            Cpu = CpuFamily.Arm64;
        }
        else if (CpuBrand.Contains("Intel", StringComparison.OrdinalIgnoreCase))
        {
            Cpu = CpuFamily.IntelCore;
        }
        else if (CpuBrand.Contains("Ryzen", StringComparison.OrdinalIgnoreCase))
        {
            Cpu = CpuFamily.AmdRyzen;
        }
        else if (CpuBrand.Contains("AMD", StringComparison.OrdinalIgnoreCase))
        {
            Cpu = CpuFamily.AmdOther;
        }
        else
        {
            Cpu = CpuFamily.Unknown;
        }

        // GPU detection
        HasDedicatedGpu = DetectDedicatedGpu();

        // Compute tier
        Tier = DeriveComputeTier();

        AppLogger.Core.Info(
            $"HardwareInfo: {CpuBrand} | GPU={HasDedicatedGpu} | RAM={PhysicalMemoryGB}GB | " +
            $"cores={ProcessorCount} | tier={Tier}");
    }

    // ── Recommendations ────────────────────────────────────────

    /// Recommended Whisper model based on device capability.
    public string RecommendedWhisperModel => Tier switch
    {
        ComputeTier.High => "small",
        ComputeTier.Medium => "base.en",
        _ => "tiny.en"
    };

    /// Whether the device can comfortably run background prefetching.
    public bool CanPrefetch => Tier >= ComputeTier.Medium && PhysicalMemoryGB >= 8;

    // ── Private Helpers ────────────────────────────────────────

    private ComputeTier DeriveComputeTier()
    {
        // High: 8+ cores AND 16+ GB RAM, or dedicated GPU
        if (ProcessorCount >= 8 && PhysicalMemoryGB >= 16)
            return ComputeTier.High;

        if (HasDedicatedGpu && PhysicalMemoryGB >= 8)
            return ComputeTier.High;

        // Medium: 4+ cores and 8+ GB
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
            {
                return obj["Name"]?.ToString() ?? "Unknown";
            }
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

                // Dedicated GPUs typically have ≥1GB VRAM and are NVIDIA/AMD
                if (ram > 512 * 1024 * 1024 &&
                    (compat.Contains("NVIDIA", StringComparison.OrdinalIgnoreCase) ||
                     compat.Contains("AMD", StringComparison.OrdinalIgnoreCase) ||
                     compat.Contains("ATI", StringComparison.OrdinalIgnoreCase)))
                {
                    return true;
                }
            }
        }
        catch { }

        return false;
    }
}
