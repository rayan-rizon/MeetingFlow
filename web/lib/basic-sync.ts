export type SyncPayload = Record<string, unknown>;
export type SyncRecord = { record_key: string; revision: number; payload: SyncPayload; deleted: boolean };
export const SYNC_SETTING_DEFAULTS = {
  selectedModel: "openai/gpt-6-luna",
  onboardingMeetingAudioLanguage: "English",
};
export const MEETING_TYPES = ["Interview", "Business Meeting", "Client / Support Call", "Presentation / Workshop", "Casual Conversation", "Brainstorming / Ideation", "General"];
export const TONES = ["Formal & Professional", "Friendly & Casual", "Highly Technical", "Executive/Strategic", "Balanced"];
export const LENGTHS = ["Concise & Direct", "Detailed & Thorough", "Comprehensive"];
export function newSyncProfile(id: string): SyncPayload {
  return { id, profileName: "New profile", industry: "Tech", role: "Software Engineer", experienceLevel: "Mid-Level",
    meetingType: "Interview", tone: "Balanced", length: "Detailed & Thorough", useBulletPoints: true, simpleLanguage: false,
    extraContext: "", resumeText: "", companyName: "", jobDescription: "", jobPostURL: "", interviewLanguage: "en",
    meetingContext: { goal: "", agenda: "", reference: "", boundaries: "" } };
}

/** Readable conflict fields, excluding opaque identifiers and unchanged context. */
export function syncConflictFields(local: SyncPayload, remote: SyncPayload | null) {
  const labels: Record<string, string> = { profileName: "Profile name", role: "Target role", industry: "Industry", experienceLevel: "Experience level",
    companyName: "Company", meetingType: "Meeting type", tone: "Response tone", length: "Response length", extraContext: "Additional context",
    resumeText: "CV / resume text", jobDescription: "Job description", jobPostURL: "Job post URL", interviewLanguage: "Answer language",
    useBulletPoints: "Use bullet points", simpleLanguage: "Use simple language", format: "Answer format", delivery: "Answer delivery", contextScope: "Conversation context", missingDetails: "Missing personal details", value: "Preference", goal: "Meeting goal", agenda: "Agenda", reference: "Reference", boundaries: "Boundaries" };
  function fields(payload: SyncPayload | null) {
    const result: Record<string, string> = {};
    for (const [key, value] of Object.entries(payload ?? {})) {
      if (key === "id") continue;
      if (["meetingContext", "answerPreferences"].includes(key) && value && typeof value === "object") {
        for (const [nested, text] of Object.entries(value)) result[labels[nested] ?? nested] = String(text);
      } else result[labels[key] ?? key] = typeof value === "boolean" ? (value ? "On" : "Off") : String(value ?? "");
    }
    return result;
  }
  const a = fields(local), b = fields(remote);
  return [...new Set([...Object.keys(a), ...Object.keys(b)])].filter(label => (a[label] ?? "") !== (b[label] ?? "")).map(label => ({ label, local: a[label] || "Empty", remote: b[label] || "Empty" }));
}
