using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using uniffi.meeting_flow_core;

namespace MeetingFlow.PolicyTests;

internal static class NativeCoreSetup
{
    // Install before any parallel test class touches FFI. A class constructor
    // runs too late when another class is the first native caller.
    [ModuleInitializer]
    internal static void Initialize()
    {
        string? library = Environment.GetEnvironmentVariable("MEETING_FLOW_CORE_LIBRARY");
        if (string.IsNullOrWhiteSpace(library)) return; // Windows uses the copied DLL.
        NativeLibrary.SetDllImportResolver(typeof(MeetingFlowCoreMethods).Assembly,
            (name, _, _) => name == "meeting_flow_core" ? NativeLibrary.Load(library) : IntPtr.Zero);
    }
}
