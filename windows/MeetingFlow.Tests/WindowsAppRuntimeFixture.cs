using Microsoft.Windows.ApplicationModel.DynamicDependency;

namespace MeetingFlow.Tests;

// Initialize after discovery, outside the generated module initializer. Keep
// the runtime in the package graph for the lifetime of this test process.
public sealed class WindowsAppRuntimeFixture
{
    private static readonly Lazy<bool> Initialized = new(() =>
    {
        Console.WriteLine("Initializing Windows App SDK 1.8 for WinUI tests.");
        Bootstrap.Initialize(0x00010008);
        WinRT.ComWrappersSupport.InitializeComWrappers();
        Console.WriteLine("Windows App SDK initialized.");
        return true;
    });

    public WindowsAppRuntimeFixture() => _ = Initialized.Value;
}
