using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Deterministic offline fallback for follow-up suggestions.
/// Uses recent conversation turns, role, and meeting type so the app has
/// grounded suggestions immediately, even before the lightweight LLM refresh returns.
/// </summary>
public sealed class FollowUpPredictor
{
    public sealed record SilenceSuggestion(string Text, SilenceSuggestionKind Kind);

    public enum SilenceSuggestionKind
    {
        Question,
        Reply,
        Clarification
    }

    public static readonly FollowUpPredictor Shared = new();

    private static readonly TextInfo TitleCase = CultureInfo.InvariantCulture.TextInfo;
    private static readonly HashSet<string> StopWords = new(StringComparer.OrdinalIgnoreCase)
    {
        "a", "an", "and", "are", "be", "can", "did", "do", "for", "from", "how",
        "i", "if", "in", "is", "it", "me", "my", "of", "on", "or", "the", "this",
        "to", "we", "what", "when", "where", "who", "why", "with", "would", "you",
        "your", "right", "now", "there", "their", "they", "them", "about"
    };

    private static readonly (string Phrase, string Anchor)[] PhraseAnchors =
    [
        ("right now", "current status"),
        ("current status", "current status"),
        ("next step", "next steps"),
        ("next steps", "next steps"),
        ("not replying", "response"),
        ("no reply", "response"),
        ("follow up", "follow-up"),
        ("follow-up", "follow-up"),
        ("timeline", "timeline"),
        ("tomorrow", "tomorrow"),
        ("today", "today"),
        ("plan", "plan"),
        ("priority", "priority"),
        ("prioritize", "priority"),
        ("reply", "response"),
        ("respond", "response"),
        ("status", "current status"),
        ("team", "team"),
        ("role", "role"),
        ("project", "project"),
        ("deadline", "deadline")
    ];

    private static readonly Dictionary<string, string> TopicQuestions = new(StringComparer.OrdinalIgnoreCase)
    {
        ["react"] = "Is the frontend mostly React, or are other frameworks involved too?",
        ["swift"] = "How much Swift modernization work is happening right now?",
        ["python"] = "What parts of the workflow rely most on Python?",
        ["java"] = "What kind of Java platform work would I be closest to?",
        ["kubernetes"] = "How mature is the Kubernetes setup today?",
        ["docker"] = "Is the environment fully containerized or only certain services?",
        ["aws"] = "Which AWS services matter most in day-to-day work?",
        ["azure"] = "How central is Azure to the current platform strategy?",
        ["gcp"] = "What parts of the stack are currently on GCP?",
        ["api"] = "How much ownership would this role have over API decisions?",
        ["microservices"] = "How distributed is the system today versus a few core services?",
        ["database"] = "What are the main database constraints the team works around?",
        ["sql"] = "Are there any major data or query optimization efforts underway?",
        ["architecture"] = "How much influence would I have on architecture decisions here?",
        ["performance"] = "What performance targets matter most for this work?",
        ["security"] = "How early does security get involved in delivery decisions?",
        ["ci/cd"] = "What does the CI/CD flow look like from commit to release?",
        ["agile"] = "How closely does the team actually follow Agile in practice?",
        ["scrum"] = "How well is the current sprint rhythm working for the team?",
        ["stakeholder"] = "How much direct stakeholder interaction would this role have?",
        ["deadline"] = "How does the team handle tight deadlines without degrading quality?",
        ["remote"] = "How does the team operate across remote or hybrid work?",
    };

    private static readonly Dictionary<string, string[]> MeetingTypeQuestions = new(StringComparer.OrdinalIgnoreCase)
    {
        ["Interview"] = new[]
        {
            "What does success look like in the first few months?",
            "What tends to differentiate the strongest people in this role?",
        },
        ["Business Meeting"] = new[]
        {
            "Which outcome matters most from this discussion?",
            "What risk should we de-risk first?",
        },
        ["Casual Conversation"] = new[]
        {
            "What part of this matters most to you?",
            "What's the most useful next step from here?",
        },
        ["Presentation/Speech"] = new[]
        {
            "Which part would be most useful to go deeper on?",
            "What usually creates the most follow-up questions here?",
        },
        ["Networking Event"] = new[]
        {
            "What kind of work are you most focused on lately?",
            "What would be worth staying in touch about?",
        },
        ["Sales / Client Meeting"] = new[]
        {
            "What would make this feel like a successful outcome for you?",
            "What's the main blocker you're trying to solve right now?",
        },
        ["Team Sync / Standup"] = new[]
        {
            "What's the highest-priority blocker we should resolve next?",
            "Which decision needs alignment before we move?",
        },
        ["1:1 Meeting"] = new[]
        {
            "What's most important for us to align on today?",
            "Where would feedback or support be most useful right now?",
        },
        ["Brainstorming / Ideation"] = new[]
        {
            "Which direction feels strongest to explore next?",
            "What constraint should we optimize around first?",
        },
        ["Project Planning"] = new[]
        {
            "Which dependency is most likely to affect the timeline?",
            "What should we lock down before execution starts?",
        },
        ["Training / Workshop"] = new[]
        {
            "Which part would be most helpful to practice live?",
            "Where do people usually get stuck when applying this?",
        },
        ["Customer Support / Success"] = new[]
        {
            "What outcome would feel fully resolved for you?",
            "Is there one part of the issue path we should verify next?",
        },
    };

    private static readonly HashSet<string> GenericInterviewSilenceFillers = new(StringComparer.OrdinalIgnoreCase)
    {
        "What should I know about the team that's not in the job description?",
        "What's the next step in the interview process?",
        "Is there anything else you'd like me to elaborate on?",
    };

    private FollowUpPredictor() { }

    /// <summary>
    /// Predict context-grounded follow-up questions without randomness.
    /// </summary>
    public List<string> Predict(
        IReadOnlyList<ConversationTurn> history,
        string role,
        string meetingType,
        string companyName,
        int maxResults = AppConfig.PrefetchMaxConcurrent)
    {
        var recentTurns = history
            .Where(IsUsefulTurn)
            .Where(turn => !SpeakerEquals(turn, "ai"))
            .TakeLast(AppConfig.FollowUpContextTurns)
            .ToList();

        var questions = new List<string>();
        var displayRole = ToDisplayRole(role);
        var focusTurn = recentTurns.LastOrDefault();
        var lastInterviewer = recentTurns.LastOrDefault(turn => SpeakerEquals(turn, "interviewer"))?.Text ?? string.Empty;
        var lastCandidate = recentTurns.LastOrDefault(turn => SpeakerEquals(turn, "candidate"))?.Text ?? string.Empty;
        var anchors = ExtractAnchorTerms(recentTurns);
        var contextual = GenerateContextualQuestions(recentTurns, focusTurn, lastInterviewer, lastCandidate, displayRole, anchors);

        questions.AddRange(contextual);
        questions.AddRange(GetRoleSpecificQuestions(role));

        var isThinContext = recentTurns.Count < 2 && anchors.Count == 0;
        if (questions.Count == 0 && isThinContext)
        {
            questions.AddRange(GetMeetingTypeQuestions(meetingType, companyName));
        }

        if (questions.Count < maxResults && (isThinContext || contextual.Count == 0))
        {
            questions.AddRange(GetFallbackQuestions());
        }

        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        return questions
            .Where(question => seen.Add(question))
            .Take(maxResults)
            .ToList();
    }

    public List<SilenceSuggestion> PredictSilence(
        IReadOnlyList<ConversationTurn> history,
        string role,
        string meetingType,
        int maxResults = AppConfig.PrefetchMaxConcurrent)
    {
        var recentTurns = history
            .Where(IsUsefulTurn)
            .Where(turn => !SpeakerEquals(turn, "ai"))
            .TakeLast(AppConfig.FollowUpContextTurns)
            .ToList();

        bool hasCandidateParticipation = recentTurns.Any(turn => SpeakerEquals(turn, "candidate"));
        if (!hasCandidateParticipation)
        {
            return new List<SilenceSuggestion>();
        }

        if (string.Equals(meetingType, "Interview", StringComparison.OrdinalIgnoreCase))
        {
            return Predict(history, role, meetingType, companyName: string.Empty, maxResults)
                .Where(question => HasHiringContext(recentTurns, role) || !GenericInterviewSilenceFillers.Contains(question))
                .Select(question => new SilenceSuggestion(question, SilenceSuggestionKind.Question))
                .ToList();
        }

        var displayRole = ToDisplayRole(role);
        var focusTurn = recentTurns.LastOrDefault();
        var anchors = ExtractAnchorTerms(recentTurns);
        var suggestions = new List<SilenceSuggestion>();

        if (focusTurn is not null)
        {
            if (SpeakerEquals(focusTurn, "interviewer"))
            {
                suggestions.AddRange(GenerateAdaptiveSilenceReplies(focusTurn.Text, displayRole, anchors));
            }
            else if (SpeakerEquals(focusTurn, "candidate"))
            {
                suggestions.AddRange(GenerateCandidateLedQuestions(focusTurn.Text, displayRole, anchors)
                    .Select(question => new SilenceSuggestion(question, SilenceSuggestionKind.Question)));
            }
        }

        return suggestions
            .DistinctBy(item => item.Text, StringComparer.OrdinalIgnoreCase)
            .Take(maxResults)
            .ToList();
    }

    private static List<string> GenerateContextualQuestions(
        IReadOnlyList<ConversationTurn> recentTurns,
        ConversationTurn? focusTurn,
        string lastInterviewer,
        string lastCandidate,
        string displayRole,
        IReadOnlyList<string> anchors)
    {
        var questions = new List<string>();

        if (focusTurn is not null)
        {
            if (SpeakerEquals(focusTurn, "candidate"))
            {
                questions.AddRange(GenerateCandidateLedQuestions(focusTurn.Text, displayRole, anchors));
            }
            else if (SpeakerEquals(focusTurn, "interviewer"))
            {
                questions.AddRange(GenerateConversationQuestions(lastInterviewer, lastCandidate, displayRole));
            }
        }

        questions.AddRange(GenerateTopicQuestions(recentTurns, displayRole, anchors));
        return questions;
    }

    private static List<string> GenerateCandidateLedQuestions(string text, string displayRole, IReadOnlyList<string> anchors)
    {
        var lowered = (text ?? string.Empty).ToLowerInvariant();
        var questions = new List<string>();

        if (ContainsAny(lowered, "when", "timeline", "tomorrow", "schedule", "next step", "next steps"))
        {
            questions.Add("What timeline should I expect from here?");
            questions.Add("What would be the most useful thing to clarify about next steps?");
        }

        if (ContainsAny(lowered, "right now", "currently", "status", "doing"))
        {
            questions.Add("What is the current status from your side?");
            questions.Add("What should I understand about what's happening right now?");
        }

        if (ContainsAny(lowered, "reply", "respond", "response", "follow up", "follow-up", "not replying"))
        {
            questions.Add("Is there any blocker preventing a response right now?");
            questions.Add("What's the best way to follow up from here?");
        }

        if (ContainsAny(lowered, "plan", "approach", "handle", "work through"))
        {
            questions.Add("What would a good plan look like from here?");
            questions.Add("Which step should come first?");
        }

        if (ContainsAny(lowered, "priority", "prioritize", "urgent"))
        {
            questions.Add("What should I prioritize first?");
            questions.Add("Which item matters most to resolve next?");
        }

        if (ContainsAny(lowered, "team", "manager", "collaborat", "stakeholder"))
        {
            questions.Add("Who should I stay aligned with on this next?");
            questions.Add("How should this be coordinated across the team?");
        }

        if (ContainsAny(lowered, "api", "system", "database", "architecture", "code", "deploy"))
        {
            questions.Add("Which technical constraint matters most for the next step?");
            questions.Add($"How hands-on would I be with the implementation details as a {displayRole}?");
        }

        if (questions.Count == 0 && anchors.Count > 0)
        {
            questions.AddRange(AnchorDrivenQuestions(anchors[0], displayRole));
        }

        return questions;
    }

    private static List<SilenceSuggestion> GenerateAdaptiveSilenceReplies(string text, string displayRole, IReadOnlyList<string> anchors)
    {
        var lowered = (text ?? string.Empty).ToLowerInvariant();
        var anchor = anchors.FirstOrDefault()?.Replace("-", " ", StringComparison.Ordinal) ?? "that";
        var suggestions = new List<SilenceSuggestion>();

        if (ContainsAny(lowered, "plan", "approach", "handle", "work through", "priority", "prioritize"))
        {
            suggestions.Add(new SilenceSuggestion(
                "That makes sense. I would start with the highest-priority piece first.",
                SilenceSuggestionKind.Reply));
            suggestions.Add(new SilenceSuggestion(
                "Which part would you want to tackle first?",
                SilenceSuggestionKind.Question));
        }

        if (ContainsAny(lowered, "team", "manager", "collaborat", "stakeholder"))
        {
            suggestions.Add(new SilenceSuggestion(
                "That helps. I am trying to understand how coordination works in practice.",
                SilenceSuggestionKind.Clarification));
            suggestions.Add(new SilenceSuggestion(
                "Who would I work with most closely on that?",
                SilenceSuggestionKind.Question));
        }

        if (ContainsAny(lowered, "api", "system", "database", "architecture", "code", "deploy"))
        {
            suggestions.Add(new SilenceSuggestion(
                "That makes sense. Let me make sure I understand the technical constraint you are highlighting.",
                SilenceSuggestionKind.Clarification));
            suggestions.Add(new SilenceSuggestion(
                $"Can you say a bit more about how {anchor} shows up in practice?",
                SilenceSuggestionKind.Question));
        }

        if (ContainsAny(lowered, "when", "timeline", "tomorrow", "schedule", "next step", "next steps", "right now", "currently", "status"))
        {
            suggestions.Add(new SilenceSuggestion(
                "That is helpful context. I am thinking through how that affects the next step.",
                SilenceSuggestionKind.Reply));
            suggestions.Add(new SilenceSuggestion(
                "What should happen next from here?",
                SilenceSuggestionKind.Question));
        }

        if (suggestions.Count == 0 && !string.IsNullOrWhiteSpace(text))
        {
            suggestions.Add(new SilenceSuggestion(
                "That makes sense. I want to reflect back the main point before I add to it.",
                SilenceSuggestionKind.Reply));
            suggestions.Add(new SilenceSuggestion(
                $"Could you expand a bit on {anchor} so I respond more precisely?",
                SilenceSuggestionKind.Clarification));
        }

        return suggestions;
    }

    private static List<string> AnchorDrivenQuestions(string anchor, string displayRole)
        => anchor.ToLowerInvariant() switch
        {
            "tomorrow" or "today" or "timeline" or "next steps" =>
            [
                "What should I expect on the timeline from here?",
                "What would be the most useful next step to clarify?"
            ],
            "current status" or "status" =>
            [
                "What is the current status from your side?",
                "What should I understand about what's happening right now?"
            ],
            "response" or "reply" or "follow-up" =>
            [
                "Is there any blocker preventing a response right now?",
                "What's the best way to follow up from here?"
            ],
            "plan" or "priority" =>
            [
                "What would a good plan look like from here?",
                "Which step should I prioritize first?"
            ],
            "team" or "role" =>
            [
                "Who should I stay aligned with on this next?",
                $"How does this fit into the broader {displayRole} role?"
            ],
            _ =>
            [
                $"What should I understand about {anchor} from here?",
                $"What's the most useful next step around {anchor}?"
            ]
        };

    private static List<string> GenerateConversationQuestions(string interviewerQuestion, string candidateAnswer, string displayRole)
    {
        var results = new List<string>();
        if (string.IsNullOrWhiteSpace(interviewerQuestion))
        {
            return results;
        }

        var question = interviewerQuestion.ToLowerInvariant();
        var answer = (candidateAnswer ?? string.Empty).ToLowerInvariant();

        if (ContainsAny(question, "challenge", "difficult", "struggle", "hard time"))
        {
            results.Add($"What's the biggest challenge the {displayRole} team is facing right now?");
            results.Add("How does the team usually handle unexpected setbacks?");
        }

        if (ContainsAny(question, "team", "collaborat", "cross-functional", "work with"))
        {
            results.Add($"How big is the {displayRole} team I'd be joining?");
            results.Add("What does collaboration look like day to day here?");
        }

        if (ContainsAny(question, "lead", "manag", "direct", "oversee"))
        {
            results.Add($"What's the management style like on the {displayRole} team?");
            results.Add($"How much autonomy would I have as a {displayRole}?");
        }

        if (ContainsAny(question, "fail", "mistake", "went wrong", "regret"))
        {
            results.Add("How does the team handle mistakes when something goes wrong?");
            results.Add("What does the incident response process look like here?");
        }

        if (ContainsAny(question, "success", "proud", "achievement", "accomplish"))
        {
            results.Add($"What does success look like for a {displayRole} after six months?");
            results.Add("How are strong outcomes recognized on the team?");
        }

        if (ContainsAny(question, "design", "architect", "build", "system", "implement"))
        {
            results.Add("What's the current stack or tooling I'd be working with?");
            results.Add("Is there room to propose new tools or approaches when needed?");
        }

        if (question.Contains("why", StringComparison.OrdinalIgnoreCase) && ContainsAny(question, "role", "company", "position", "leaving"))
        {
            results.Add("What do people enjoy most about working here?");
            results.Add($"What's the growth path for a {displayRole} here?");
        }

        if (ContainsAny(answer, "project", "built", "developed", "launched"))
        {
            results.Add($"Are there similar projects planned that I'd get to work on as a {displayRole}?");
        }

        if (ContainsAny(answer, "learn", "improve", "grow", "training"))
        {
            results.Add("How does the team support learning and skill development?");
        }

        if (ContainsAny(answer, "reduced", "increased", "improved", "percent", "%"))
        {
            results.Add("What metrics does the team track most closely?");
        }

        return results;
    }

    private static List<string> GenerateTopicQuestions(IReadOnlyList<ConversationTurn> history, string displayRole, IReadOnlyList<string> anchors)
    {
        var combined = string.Join(" ", history
            .Where(IsUsefulTurn)
            .Select(turn => turn.Text.ToLowerInvariant()));

        var questions = new List<string>();
        foreach (var pair in TopicQuestions)
        {
            if (combined.Contains(pair.Key, StringComparison.OrdinalIgnoreCase))
            {
                questions.Add(pair.Value);
            }
        }

        if (combined.Contains("architecture", StringComparison.OrdinalIgnoreCase)
            || combined.Contains("api", StringComparison.OrdinalIgnoreCase)
            || combined.Contains("database", StringComparison.OrdinalIgnoreCase))
        {
            questions.Add($"How much ownership would I have over core technical decisions as a {displayRole}?");
        }

        foreach (var anchor in anchors)
        {
            if (TopicQuestions.TryGetValue(anchor, out var question))
            {
                questions.Add(question);
            }
        }

        return questions;
    }

    private static List<string> ExtractAnchorTerms(IReadOnlyList<ConversationTurn> turns)
    {
        var combined = string.Join(" ", turns.Select(turn => turn.Text)).ToLowerInvariant();
        var anchors = new List<string>();

        foreach (var (phrase, anchor) in PhraseAnchors)
        {
            if (combined.Contains(phrase, StringComparison.OrdinalIgnoreCase))
            {
                anchors.Add(anchor);
            }
        }

        var focusText = turns.LastOrDefault()?.Text?.ToLowerInvariant() ?? combined;
        var tokens = focusText
            .Split([' ', '\t', '\r', '\n', '.', ',', ';', ':', '!', '?', '-', '/', '(', ')', '[', ']'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Where(token => token.Length >= 4)
            .Where(token => !StopWords.Contains(token))
            .Take(4);

        anchors.AddRange(tokens);
        return anchors
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .ToList();
    }

    private static List<string> GetRoleSpecificQuestions(string role)
    {
        var lower = (role ?? string.Empty).ToLowerInvariant();

        if (lower.Contains("software") || lower.Contains("developer") || lower.Contains("engineer"))
        {
            return new List<string>
            {
                "What does the code review process look like?",
                "How often does the team ship to production?",
            };
        }

        if (lower.Contains("data") || lower.Contains("analyst") || lower.Contains("scientist"))
        {
            return new List<string>
            {
                "What data infrastructure does the team rely on most?",
                "How are analyses or models evaluated in practice?",
            };
        }

        if (lower.Contains("product") || lower.Contains("manager") || lower.Contains("pm"))
        {
            return new List<string>
            {
                "How are product priorities decided here?",
                "How much customer interaction would this role have?",
            };
        }

        if (lower.Contains("design") || lower.Contains("ux") || lower.Contains("ui"))
        {
            return new List<string>
            {
                "What does the design process look like here?",
                "Is there an existing design system I'd be working within?",
            };
        }

        if (lower.Contains("market") || lower.Contains("digital") || lower.Contains("seo"))
        {
            return new List<string>
            {
                "Which marketing channels are performing best right now?",
                "How does the team measure campaign success here?",
            };
        }

        if (lower.Contains("cyber") || lower.Contains("security") || lower.Contains("infosec"))
        {
            return new List<string>
            {
                "How does the team handle incident response today?",
                "What security frameworks or controls matter most here?",
            };
        }

        return new List<string>
        {
            "What does success look like in this role?",
            "How does the team usually prioritize when everything feels urgent?",
        };
    }

    private static List<string> GetMeetingTypeQuestions(string meetingType, string companyName)
    {
        var questions = MeetingTypeQuestions.TryGetValue(meetingType ?? string.Empty, out var items)
            ? items.ToList()
            : new List<string>();

        if (!string.IsNullOrWhiteSpace(companyName))
        {
            questions.Add($"How is the team thinking about the next stage at {companyName}?");
        }

        return questions;
    }

    private static List<string> GetFallbackQuestions()
    {
        return new List<string>
        {
            "What would be the most useful next step from here?",
            "What context would help move this conversation forward faster?",
            "What should I understand about the team or process that isn't obvious yet?",
        };
    }

    private static bool HasHiringContext(IReadOnlyList<ConversationTurn> history, string role)
    {
        var combined = string.Join(" ", history.Select(turn => turn.Text).Append(role ?? string.Empty)).ToLowerInvariant();
        string[] hiringSignals =
        [
            "interview", "job", "role", "position", "hiring",
            "team", "manager", "company", "process", "offer", "candidate"
        ];

        return hiringSignals.Any(combined.Contains);
    }

    private static bool IsUsefulTurn(ConversationTurn turn)
    {
        var text = (turn.Text ?? string.Empty).Trim();
        if (text.Length < 12)
        {
            return false;
        }

        return text.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length >= 4
            || TopicQuestions.Keys.Any(topic => text.Contains(topic, StringComparison.OrdinalIgnoreCase));
    }

    private static bool SpeakerEquals(ConversationTurn turn, string expected)
        => string.Equals(turn.Speaker, expected, StringComparison.OrdinalIgnoreCase);

    private static bool ContainsAny(string text, params string[] tokens)
        => tokens.Any(token => text.Contains(token, StringComparison.OrdinalIgnoreCase));

    private static string ToDisplayRole(string role)
    {
        var normalized = (role ?? string.Empty).Trim().ToLowerInvariant();
        if (string.IsNullOrWhiteSpace(normalized))
        {
            return "team";
        }

        return TitleCase.ToTitleCase(normalized);
    }
}
