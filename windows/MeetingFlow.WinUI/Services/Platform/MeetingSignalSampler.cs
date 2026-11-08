using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32;
using CoreMeetingSignals = uniffi.meeting_flow_core.MeetingSignals;
using CoreObservedWindow = uniffi.meeting_flow_core.ObservedWindow;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Reads the permission-free signals the shared core turns into "a call is on"
/// (macOS MeetingSignalSampler).
///
/// - Which apps hold the microphone: Windows records it per app under
///   CapabilityAccessManager\ConsentStore\microphone; a LastUsedTimeStop of 0
///   means the app is capturing right now. No permission, no prompt.
/// - Running processes and visible top-level window titles: Windows lets any
///   desktop app read these.
/// </summary>
internal static class MeetingSignalSampler
{
    private const string ConsentStore = @"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone";

    public static CoreMeetingSignals Sample()
    {
        var own = Environment.ProcessPath is { } path ? Path.GetFileName(path) : "MeetingFlow.exe";
        var mic = MicrophoneUsers().Where(p => !string.Equals(Path.GetFileName(p), own, StringComparison.OrdinalIgnoreCase)).ToList();
        return new CoreMeetingSignals(
            micProcesses: mic,
            runningProcesses: RunningProcesses(),
            windows: Windows(),
            micInUse: mic.Count > 0);
    }

    /// <summary>Executable paths (unpackaged) or package names currently using the microphone.</summary>
    public static List<string> MicrophoneUsers()
    {
        var users = new List<string>();
        try
        {
            using var root = Registry.CurrentUser.OpenSubKey(ConsentStore);
            if (root is null) return users;
            Collect(root, users);
            using var unpackaged = root.OpenSubKey("NonPackaged");
            if (unpackaged is not null) Collect(unpackaged, users);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Microphone usage read failed: {ex.Message}");
        }
        return users;
    }

    private static void Collect(RegistryKey parent, List<string> users)
    {
        foreach (var name in parent.GetSubKeyNames())
        {
            if (name == "NonPackaged") continue;
            using var key = parent.OpenSubKey(name);
            if (key?.GetValue("LastUsedTimeStop") is long stop && stop == 0
                && key.GetValue("LastUsedTimeStart") is long start && start > 0)
            {
                // Unpackaged apps are stored as their path with '#' for '\'.
                users.Add(name.Replace('#', '\\'));
            }
        }
    }

    private static List<string> RunningProcesses()
    {
        var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var process in Process.GetProcesses())
        {
            try { names.Add(process.ProcessName + ".exe"); }
            catch { /* exited */ }
            finally { process.Dispose(); }
        }
        return names.ToList();
    }

    private static List<CoreObservedWindow> Windows()
    {
        var windows = new List<CoreObservedWindow>();
        var ownPid = (uint)Environment.ProcessId;
        var names = new Dictionary<uint, string>();
        EnumWindows((hwnd, _) =>
        {
            if (!IsWindowVisible(hwnd)) return true;
            var length = GetWindowTextLength(hwnd);
            if (length == 0) return true;
            GetWindowThreadProcessId(hwnd, out var pid);
            if (pid == ownPid) return true;
            var text = new StringBuilder(length + 1);
            GetWindowText(hwnd, text, text.Capacity);
            if (!names.TryGetValue(pid, out var owner))
            {
                try { using var p = Process.GetProcessById((int)pid); owner = p.ProcessName + ".exe"; }
                catch { owner = string.Empty; }
                names[pid] = owner;
            }
            windows.Add(new CoreObservedWindow(owner: owner, title: text.ToString()));
            return true;
        }, IntPtr.Zero);
        return windows;
    }

    private delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(IntPtr hwnd);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetWindowText(IntPtr hwnd, StringBuilder text, int maxCount);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetWindowTextLength(IntPtr hwnd);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint processId);
}
