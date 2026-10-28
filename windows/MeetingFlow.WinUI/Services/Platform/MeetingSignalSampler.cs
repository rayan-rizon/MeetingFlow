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

/// <summary>
/// Reads the call app's own mute button through UI Automation (macOS
/// CallMuteReader uses Accessibility). Windows needs no permission for this.
/// Zoom names it "Mute audio"/"Unmute audio", Teams "Mute (Ctrl+Shift+M)"/
/// "Unmute (Ctrl+Shift+M)", Webex "Mute"/"Unmute". Browsers are not read; a
/// browser call reports Unknown and the microphone keeps transcribing.
/// </summary>
internal static class CallMuteReader
{
    internal static readonly string[] CallProcesses = ["zoom", "ms-teams", "teams", "webex", "ciscocollabhost", "atmgr"];

    /// <summary>Labels of candidate mute buttons. Runs cross-process COM; call off the UI thread.</summary>
    public static List<string> Labels(int budget = 1500)
    {
        var labels = new List<string>();
        try
        {
            var automation = (IUIAutomation)new CUIAutomation();
            foreach (var process in Process.GetProcesses())
            {
                using (process)
                {
                    string name;
                    try { name = process.ProcessName; } catch { continue; }
                    if (!CallProcesses.Contains(name, StringComparer.OrdinalIgnoreCase)) continue;
                    IntPtr hwnd;
                    try { hwnd = process.MainWindowHandle; } catch { continue; }
                    if (hwnd == IntPtr.Zero) continue;
                    var root = automation.ElementFromHandle(hwnd);
                    if (root is null) continue;
                    labels.AddRange(ButtonLabels(automation, root, budget));
                }
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Call mute read failed: {ex.Message}");
        }
        return labels;
    }

    private const int UIA_ButtonControlTypeId = 50000;
    private const int UIA_CheckBoxControlTypeId = 50002;

    private static IEnumerable<string> ButtonLabels(IUIAutomation automation, IUIAutomationElement root, int budget)
    {
        var walker = automation.ControlViewWalker;
        var queue = new Queue<IUIAutomationElement>();
        queue.Enqueue(root);
        var visited = 0;
        while (queue.Count > 0 && visited < budget)
        {
            var element = queue.Dequeue();
            visited++;
            int type;
            string? label;
            try { type = element.CurrentControlType; label = element.CurrentName; }
            catch { continue; }
            if (type is UIA_ButtonControlTypeId or UIA_CheckBoxControlTypeId)
            {
                if (!string.IsNullOrWhiteSpace(label)
                    && (label.Contains("mute", StringComparison.OrdinalIgnoreCase) || label.Contains("microphone", StringComparison.OrdinalIgnoreCase)))
                {
                    yield return label;
                }
                continue;
            }
            IUIAutomationElement? child = null;
            try { child = walker.GetFirstChildElement(element); } catch { }
            while (child is not null)
            {
                queue.Enqueue(child);
                try { child = walker.GetNextSiblingElement(child); } catch { child = null; }
            }
        }
    }

    // Minimal UIAutomationClient COM surface (no interop assembly dependency).
    [ComImport, Guid("ff48dba4-60ef-4201-aa87-54103eef594e")]
    private class CUIAutomation { }

    [ComImport, Guid("30cbe57d-d9d0-452a-ab13-7ac5ac4825ee"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IUIAutomation
    {
        int CompareElements(IUIAutomationElement el1, IUIAutomationElement el2);
        int CompareRuntimeIds(IntPtr runtimeId1, IntPtr runtimeId2);
        IUIAutomationElement GetRootElement();
        IUIAutomationElement ElementFromHandle(IntPtr hwnd);
        IUIAutomationElement ElementFromPoint(System.Drawing.Point pt);
        IUIAutomationElement GetFocusedElement();
        IUIAutomationElement GetRootElementBuildCache(IntPtr cacheRequest);
        IUIAutomationElement ElementFromHandleBuildCache(IntPtr hwnd, IntPtr cacheRequest);
        IUIAutomationElement ElementFromPointBuildCache(System.Drawing.Point pt, IntPtr cacheRequest);
        IUIAutomationElement GetFocusedElementBuildCache(IntPtr cacheRequest);
        IUIAutomationTreeWalker CreateTreeWalker(IntPtr pCondition);
        IUIAutomationTreeWalker ControlViewWalker { get; }
    }

    [ComImport, Guid("4042c624-389c-4afc-a630-9df854a541fc"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IUIAutomationTreeWalker
    {
        IUIAutomationElement GetParentElement(IUIAutomationElement element);
        IUIAutomationElement GetFirstChildElement(IUIAutomationElement element);
        IUIAutomationElement GetLastChildElement(IUIAutomationElement element);
        IUIAutomationElement GetNextSiblingElement(IUIAutomationElement element);
    }

    [ComImport, Guid("d22108aa-8ac5-49a5-837b-37bbb3d7591e"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IUIAutomationElement
    {
        void SetFocus();
        IntPtr GetRuntimeId();
        IntPtr FindFirst(int scope, IntPtr condition);
        IntPtr FindAll(int scope, IntPtr condition);
        IntPtr FindFirstBuildCache(int scope, IntPtr condition, IntPtr cacheRequest);
        IntPtr FindAllBuildCache(int scope, IntPtr condition, IntPtr cacheRequest);
        IntPtr BuildUpdatedCache(IntPtr cacheRequest);
        [return: MarshalAs(UnmanagedType.Struct)] object GetCurrentPropertyValue(int propertyId);
        [return: MarshalAs(UnmanagedType.Struct)] object GetCurrentPropertyValueEx(int propertyId, int ignoreDefaultValue);
        [return: MarshalAs(UnmanagedType.Struct)] object GetCachedPropertyValue(int propertyId);
        [return: MarshalAs(UnmanagedType.Struct)] object GetCachedPropertyValueEx(int propertyId, int ignoreDefaultValue);
        IntPtr GetCurrentPatternAs(int patternId, ref Guid riid);
        IntPtr GetCachedPatternAs(int patternId, ref Guid riid);
        [return: MarshalAs(UnmanagedType.IUnknown)] object GetCurrentPattern(int patternId);
        [return: MarshalAs(UnmanagedType.IUnknown)] object GetCachedPattern(int patternId);
        IUIAutomationElement GetCachedParent();
        IntPtr GetCachedChildren();
        int CurrentProcessId { get; }
        int CurrentControlType { get; }
        string CurrentLocalizedControlType { [return: MarshalAs(UnmanagedType.BStr)] get; }
        string CurrentName { [return: MarshalAs(UnmanagedType.BStr)] get; }
    }
}
