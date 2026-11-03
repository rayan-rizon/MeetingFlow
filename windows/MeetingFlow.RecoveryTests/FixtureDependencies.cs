// Test substitutes for non-portable UI/native boundaries; never used in production.
namespace Microsoft.UI.Dispatching { public class DispatcherQueue { public bool HasThreadAccess => true; public bool TryEnqueue(System.Action a) { a(); return true; } } }
namespace MeetingFlow.WinUI.Services {
public class AppPreferences { public static AppPreferences Shared = new(); public string MeetingAudioLanguage = "English"; public string SelectedWhisperModel = "base.en"; }
public enum MemoryPressureLevel { Normal, Warning, Critical }
public class MemoryPressureHandler { public static MemoryPressureHandler Shared = new(); public MemoryPressureLevel CurrentLevel; }
public class AppLogger { public static AppLogger STT = new(); public void Info(string s) {} public void Debug(string s) {} public void Error(string s, System.Exception ex) {} }
public record WarningEvent(string Source, string Message);
public class EventBus { public static EventBus Shared = new(); public int Warnings; public void PublishWarning(WarningEvent e) { Warnings++; } }
}
namespace uniffi.meeting_flow_core { public static class MeetingFlowCoreMethods { public static string MeetingAudioLanguageCode(string s) => "en"; public static string CompatibleWhisperModel(string s, string l) => s; } }
