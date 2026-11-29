using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;
using Microsoft.Windows.ApplicationModel.DynamicDependency;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI;

public static class Program
{
    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool AllowSetForegroundWindow(uint processId);

    [STAThread]
    public static void Main(string[] args)
    {
        Velopack.VelopackApp.Build().Run();

#if !SELF_CONTAINED_DISTRIBUTION
        try
        {
            Bootstrap.Initialize(0x00010008);
        }
        catch (Exception ex)
        {
            File.WriteAllText(Path.Combine(Path.GetTempPath(), "mf_bootstrap.txt"), ex.ToString());
            return;
        }
#endif

        AppDomain.CurrentDomain.UnhandledException += (_, e) =>
        {
            if (e.ExceptionObject is Exception exception)
                CrashReporter.Capture(exception);
            File.WriteAllText(Path.Combine(Path.GetTempPath(), "mf_unhandled.txt"), e.ExceptionObject?.ToString() ?? "null");
        };

        WinRT.ComWrappersSupport.InitializeComWrappers();

        // Single-instance guard: meetingflow:// callbacks spawn a new process — redirect
        // activation args to the already-running instance instead of starting a second App.
        var mainInstance = AppInstance.FindOrRegisterForKey("main");
        if (!mainInstance.IsCurrent)
        {
            var activationArgs = AppInstance.GetCurrent().GetActivatedEventArgs();
            try
            {
                // The browser grants foreground rights to the process it launches.
                // Pass those rights to the instance that owns the app window.
                if (UrlSchemeRegistrar.IsOpenAppActivation(App.TryExtractActivationUri(activationArgs)))
                    AllowSetForegroundWindow(mainInstance.ProcessId);

                mainInstance.RedirectActivationToAsync(activationArgs).AsTask().GetAwaiter().GetResult();
            }
            finally
            {
                // Release WinAppSDK bootstrap resources so the protocol-handler process exits
                // cleanly and the browser is not left waiting on an abruptly killed process.
#if !SELF_CONTAINED_DISTRIBUTION
                Bootstrap.Shutdown();
#endif
            }
            return;
        }

        Application.Start(_ =>
        {
            var context = new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread());
            SynchronizationContext.SetSynchronizationContext(context);
            CrashReporter.Initialize();
            new App();
        });
    }
}
