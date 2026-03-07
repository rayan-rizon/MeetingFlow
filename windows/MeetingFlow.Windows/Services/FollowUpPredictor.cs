using System;
using System.Collections.Generic;
using System.Linq;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Generates context-aware follow-up questions from the candidate's perspective.
/// Port of FollowUpPredictor.swift (macOS, 393 lines).
///
/// Prioritizes questions based on:
/// 1. Conversation context (what was just discussed)
/// 2. Candidate's role and industry
/// 3. Fallback topic-appropriate questions
/// </summary>
public sealed class FollowUpPredictor
{
    public static readonly FollowUpPredictor Shared = new();
    private readonly Random _rng = new();

    private FollowUpPredictor() { }

    /// <summary>
    /// Predict 3 follow-up questions based on the conversation context.
    /// </summary>
    public List<string> Predict(string lastTranscript, string lastResponse, string role)
    {
        var questions = new List<string>();

        // 1. Extract conversation-based questions
        var contextual = ExtractContextualQuestions(lastTranscript, lastResponse);
        questions.AddRange(contextual.Take(2));

        // 2. Role-specific questions
        var roleQuestions = GetRoleSpecificQuestions(role);
        var unused = roleQuestions.Where(q => !questions.Contains(q)).ToList();
        Shuffle(unused);
        questions.AddRange(unused.Take(3 - questions.Count));

        // 3. Fallback generic questions
        if (questions.Count < 3)
        {
            var fallback = GetFallbackQuestions();
            var unusedFallback = fallback.Where(q => !questions.Contains(q)).ToList();
            Shuffle(unusedFallback);
            questions.AddRange(unusedFallback.Take(3 - questions.Count));
        }

        return questions.Take(3).ToList();
    }

    // ── Contextual extraction ─────────────────────────────────

    private List<string> ExtractContextualQuestions(string transcript, string response)
    {
        var results = new List<string>();
        var lower = transcript.ToLowerInvariant();

        // Pattern: mentioned a technology → ask about experience
        var techKeywords = new[] { "python", "java", "react", "node", "aws", "docker",
            "kubernetes", "sql", "machine learning", "api", "microservices", "cloud",
            "ci/cd", "git", "agile", "scrum", "rest", "graphql", "typescript" };

        foreach (var tech in techKeywords)
        {
            if (lower.Contains(tech))
            {
                results.Add($"Could you walk me through your experience with {tech}?");
                break;
            }
        }

        // Pattern: mentioned a project → ask about challenges
        if (lower.Contains("project") || lower.Contains("built") || lower.Contains("developed"))
            results.Add("What was the most challenging part of that project?");

        // Pattern: mentioned team → ask about collaboration
        if (lower.Contains("team") || lower.Contains("collaborate") || lower.Contains("worked with"))
            results.Add("How did you handle disagreements within the team?");

        // Pattern: mentioned metrics → ask for details
        if (lower.Contains("improved") || lower.Contains("increased") || lower.Contains("reduced") || lower.Contains("optimized"))
            results.Add("Can you share specific metrics or outcomes from that improvement?");

        // Pattern: mentioned challenge → ask about learning
        if (lower.Contains("challenge") || lower.Contains("difficult") || lower.Contains("problem"))
            results.Add("What key takeaway did you learn from that experience?");

        return results;
    }

    // ── Role-specific banks ───────────────────────────────────

    private List<string> GetRoleSpecificQuestions(string role)
    {
        var lower = (role ?? "").ToLowerInvariant();

        if (lower.Contains("software") || lower.Contains("developer") || lower.Contains("engineer"))
        {
            return new List<string>
            {
                "How do you approach debugging complex production issues?",
                "What's your process for code review and quality assurance?",
                "How do you handle technical debt in your projects?",
                "Can you describe your ideal development workflow?",
                "How do you stay current with new technologies?",
                "What's your approach to system design and architecture?",
                "How do you handle competing priorities and deadlines?",
                "What testing strategies do you prefer?",
            };
        }

        if (lower.Contains("data") || lower.Contains("analyst") || lower.Contains("scientist"))
        {
            return new List<string>
            {
                "How do you handle messy or incomplete datasets?",
                "What's your approach to communicating data insights to non-technical stakeholders?",
                "Can you walk me through a data pipeline you've built?",
                "How do you validate your models or analyses?",
                "What tools and frameworks do you prefer for data work?",
            };
        }

        if (lower.Contains("product") || lower.Contains("manager") || lower.Contains("pm"))
        {
            return new List<string>
            {
                "How do you prioritize features when resources are limited?",
                "Can you describe a product decision backed by data?",
                "How do you handle stakeholder disagreements on product direction?",
                "What's your approach to user research and feedback?",
                "How do you measure product success?",
            };
        }

        if (lower.Contains("design") || lower.Contains("ux") || lower.Contains("ui"))
        {
            return new List<string>
            {
                "How do you balance user needs with business goals?",
                "Can you walk me through your design process?",
                "How do you incorporate accessibility into your designs?",
                "What's your approach to user testing?",
                "How do you handle feedback that contradicts your design instincts?",
            };
        }

        if (lower.Contains("market") || lower.Contains("digital") || lower.Contains("seo"))
        {
            return new List<string>
            {
                "How do you measure campaign ROI?",
                "What's your approach to content strategy?",
                "How do you stay ahead of algorithm changes?",
                "Can you describe a campaign that exceeded expectations?",
                "How do you balance organic and paid strategies?",
            };
        }

        if (lower.Contains("cyber") || lower.Contains("security") || lower.Contains("infosec"))
        {
            return new List<string>
            {
                "How do you stay current with emerging threats?",
                "Can you describe an incident response you led?",
                "What's your approach to security awareness training?",
                "How do you balance security with usability?",
                "What frameworks do you use for risk assessment?",
            };
        }

        // Generic
        return new List<string>
        {
            "What motivates you in your professional life?",
            "How do you handle feedback, both positive and constructive?",
            "Can you describe a situation where you had to learn quickly?",
            "What does success look like to you in this role?",
            "How do you prioritize your work when everything feels urgent?",
        };
    }

    private List<string> GetFallbackQuestions()
    {
        return new List<string>
        {
            "What aspect of this role excites you the most?",
            "How would your previous colleagues describe your work style?",
            "What's a professional achievement you're most proud of?",
            "How do you approach continuous learning?",
            "Where do you see yourself growing in the next few years?",
        };
    }

    private void Shuffle<T>(List<T> list)
    {
        for (int i = list.Count - 1; i > 0; i--)
        {
            int j = _rng.Next(i + 1);
            (list[i], list[j]) = (list[j], list[i]);
        }
    }
}
