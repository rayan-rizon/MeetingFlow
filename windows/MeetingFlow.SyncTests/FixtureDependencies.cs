// Cross-platform test boundaries: actual sync/profile/preferences logic; fake transport, encryption and UI dispatcher.
using System.ComponentModel;
using System.Text.Json.Nodes;
namespace Microsoft.UI.Dispatching {
    public sealed class DispatcherQueue {
        public static DispatcherQueue GetForCurrentThread() => new();
        public bool TryEnqueue(Action action) => true; // Tests drive sync explicitly, without background UI callbacks.
    }
}
namespace MeetingFlow.WinUI.Services {
    internal static class AppConfig {
        public static string AppDataDirectory = Path.Combine(Path.GetTempPath(), "mf-sync-tests-" + Guid.NewGuid());
        public static string CacheDirectory => Path.Combine(AppDataDirectory, "cache");
        public static string SessionsDirectory => Path.Combine(AppDataDirectory, "sessions");
        public static string ProfilesFilePath => Path.Combine(AppDataDirectory, "profiles.json");
        public const string PrimaryGeminiModel = "openai/gpt-6-luna";
        public static string[] PlanAnswerModels = [PrimaryGeminiModel];
        public static string[] PremiumPlanAnswerModels = [PrimaryGeminiModel];
        public const int PromptCompanyNameMaxCharacters = 80;
        public const double GenerationTemperature = 0.7;
        public const int MaxOutputTokens = 2048;
    }
    internal static class ReferenceDocumentStore {
        public static void DeleteDocuments(string scopeId, Guid profileId) { }
    }
    internal static class OverlayLayoutPolicy
    {
        public const double DefaultWidth = 800;
        public static string? Normalize(string? value) => string.IsNullOrWhiteSpace(value) ? null : value.Trim().ToLowerInvariant();
    }
    internal static class OverlayLayoutStyles
    {
        public static string Normalize(string? value) => string.IsNullOrWhiteSpace(value) ? "classic" : value.Trim().ToLowerInvariant();
    }
    internal static class OverlayReadability
    {
        public const string DarkAppearance = "dark";
        public const string SystemAppearance = "system";
        public static string NormalizeAppearance(string? value) => string.IsNullOrWhiteSpace(value) ? DarkAppearance : value.Trim().ToLowerInvariant();
    }
    internal static class LocalDataProtection {
        public sealed record Opened(byte[] Data, bool WasPlaintext = false);
        public static Opened ReadFile(string path, string context) => new(File.ReadAllBytes(path));
        public static void WriteFile(string path, byte[] data, string context) { Directory.CreateDirectory(Path.GetDirectoryName(path)!); File.WriteAllBytes(path, data); }
    }
    internal static class AppLogger { public static Log Core = new(); internal class Log { public void Info(string message) { } public void Error(string message, Exception? ex = null) { } } }
    internal sealed class ConversationContextManager { public static readonly ConversationContextManager Shared = new(); public void InvalidateSystemPromptCache() { } }
    internal sealed class SavedProfileSlotException : Exception { }
    internal sealed class SubscriptionService : INotifyPropertyChanged {
        public static readonly SubscriptionService Shared = new();
        public bool IsFreePlan { get; set; }
        public bool CanCreateProfile => !IsFreePlan;
        public event PropertyChangedEventHandler? PropertyChanged { add { } remove { } }
    }
    internal sealed class SupabaseService {
        public sealed record User(string Id);
        public static readonly SupabaseService Shared = new();
        public User? CurrentUser { get; set; }
        public bool IsAuthenticated => CurrentUser is not null;
        public bool FailNetwork { get; set; }
        public TaskCompletionSource<List<BasicSyncRecord>>? PendingRead;
        private readonly Dictionary<string, Dictionary<string, BasicSyncRecord>> _accounts = new();
        public Dictionary<string, BasicSyncRecord> Cloud => _accounts.TryGetValue(CurrentUser!.Id, out var records) ? records : _accounts[CurrentUser.Id] = new();
        public Task ReleaseSavedProfileSlotAsync(Guid id) => Task.CompletedTask;
        public Task ClaimSavedProfileSlotAsync(Guid id) => Task.CompletedTask;
        public Task<List<BasicSyncRecord>> ReadBasicSyncAsync(string user) {
            if (FailNetwork) throw new IOException("Offline");
            if (PendingRead is not null) return PendingRead.Task;
            return Task.FromResult(Cloud.Values.Select(Clone).ToList());
        }
        public Task<BasicSyncRecord> WriteBasicSyncAsync(string user, string key, long revision, JsonObject payload, bool deleted) {
            if (FailNetwork) throw new IOException("Offline");
            if (CurrentUser?.Id != user) throw new Exception("Account changed");
            if ((Cloud.GetValueOrDefault(key)?.Revision ?? 0) != revision) throw new Exception("Conflict");
            var record = new BasicSyncRecord { Key = key, Revision = revision + 1, Payload = payload.DeepClone().AsObject(), Deleted = deleted };
            Cloud[key] = record;
            return Task.FromResult(Clone(record));
        }
        public static BasicSyncRecord Clone(BasicSyncRecord row) => new() { Key = row.Key, Revision = row.Revision, Payload = row.Payload.DeepClone().AsObject(), Deleted = row.Deleted };
    }
}

namespace uniffi.meeting_flow_core {
    internal static class MeetingFlowCoreMethods {
        public static string ProfileAnswerContext(string meetingContext, string extraContext, bool isInterview) =>
            string.IsNullOrWhiteSpace(meetingContext) ? extraContext : $"{meetingContext}\n\n{extraContext}";
    }
}
