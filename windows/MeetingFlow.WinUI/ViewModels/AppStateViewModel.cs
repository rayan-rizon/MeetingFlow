using CommunityToolkit.Mvvm.ComponentModel;
using MeetingFlow.WinUI.Models;
using System.IO;
using System.Linq;
using System.Collections.ObjectModel;
using System.Text.Json;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.ViewModels;

public partial class AppStateViewModel : ObservableObject
{
    private DateTime _sessionStartUtc;
    private System.Timers.Timer? _sessionTimerTicker;

    [ObservableProperty]
    private AppSection selectedSection = AppSection.Overlay;

    [ObservableProperty]
    private string headline = "Initializing runtime state...";

    [ObservableProperty]
    private string status = "Starting";

    [ObservableProperty]
    private string sessionTimer = "00:00:00";

    [ObservableProperty]
    private string latestPrompt = "Loading local question bank...";

    [ObservableProperty]
    private string latestResponse = "Preparing sample response guidance.";

    [ObservableProperty]
    private string currentUserEmail = "local@meetingflow";

    [ObservableProperty]
    private string authProvider = "Local profile";

    [ObservableProperty]
    private string activeModel = "Gemini 2.0 Flash";

    [ObservableProperty]
    private int questionBankCount;

    [ObservableProperty]
    private string dataSourcePath = string.Empty;

    [ObservableProperty]
    private bool localQuestionBankLoaded;

    public ObservableCollection<string> TranscriptItems { get; } = [];

    public ObservableCollection<string> FollowUpItems { get; } = [];

    public AppStateViewModel()
    {
        StartSessionClock();
        _ = LoadQuestionBankAsync();
    }

    public void StartSessionClock()
    {
        _sessionStartUtc = DateTime.UtcNow;
        _sessionTimerTicker?.Stop();
        _sessionTimerTicker?.Dispose();

        _sessionTimerTicker = new System.Timers.Timer(1000)
        {
            AutoReset = true,
            Enabled = true
        };

        _sessionTimerTicker.Elapsed += (_, _) => UpdateSessionTimer();
        UpdateSessionTimer();
    }

    public void UpdateSessionTimer()
    {
        var elapsed = DateTime.UtcNow - _sessionStartUtc;
        SessionTimer = $"{(int)elapsed.TotalHours:00}:{elapsed.Minutes:00}:{elapsed.Seconds:00}";
    }

    public async Task LoadQuestionBankAsync()
    {
        try
        {
            var filePath = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "questions.json"));
            DataSourcePath = filePath;

            if (!File.Exists(filePath))
            {
                throw new FileNotFoundException("Question bank not found.", filePath);
            }

            var json = await File.ReadAllTextAsync(filePath);
            var items = JsonSerializer.Deserialize<List<QuestionItem>>(json, new JsonSerializerOptions
            {
                PropertyNameCaseInsensitive = true
            }) ?? [];

            if (items.Count == 0)
            {
                throw new InvalidDataException("Question bank is empty.");
            }

            var first = items[0];
            Headline = "Question bank ready";
            Status = "Listening";
            LatestPrompt = first.Question;
            LatestResponse = first.Answer;
            QuestionBankCount = items.Count;
            LocalQuestionBankLoaded = true;

            TranscriptItems.Clear();
            FollowUpItems.Clear();

            foreach (var item in items.Take(3))
            {
                var category = ToDisplayCategory(item.Category);
                var candidateSnippet = item.Answer.Length > 92
                    ? item.Answer[..92] + "..."
                    : item.Answer;

                TranscriptItems.Add($"Interviewer ({category}): {item.Question}");
                TranscriptItems.Add($"Candidate: {candidateSnippet}");
                FollowUpItems.Add(BuildFollowUpHint(item.Question, category));
            }
        }
        catch (Exception)
        {
            Headline = "Question bank unavailable";
            Status = "Offline";
            LatestPrompt = "Unable to load local prompts.";
            LatestResponse = "Working in fallback mode with no local question bank.";
            QuestionBankCount = 0;
            LocalQuestionBankLoaded = false;

            TranscriptItems.Clear();
            TranscriptItems.Add("Interviewer: Local prompt data is currently unavailable.");
            TranscriptItems.Add("Candidate: I can continue with general interview guidance in offline mode.");

            FollowUpItems.Clear();
            FollowUpItems.Add("Verify that questions.json is copied to the output directory.");
            FollowUpItems.Add("Rebuild the app and retry loading runtime state.");
        }
    }

    public static string ToDisplayCategory(string? category)
    {
        if (string.IsNullOrWhiteSpace(category))
        {
            return "General";
        }

        return char.ToUpperInvariant(category[0]) + category[1..].ToLowerInvariant();
    }

    public static string BuildFollowUpHint(string question, string category)
    {
        return $"{category}: answer '{question}' with clear impact, metrics, and one concise tradeoff.";
    }

    private sealed record QuestionItem(string Id, string Question, string Category, string Answer);
}
