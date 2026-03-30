export type SetupProfile = {
  role: string;
  experience_level: string;
  company_name: string;
  job_description: string;
  job_post_url: string;
  resume_text: string;
  extra_context: string;
  meeting_type: string;
  interview_language: string;
};

export const emptySetupProfile: SetupProfile = {
  role: "Software Engineer",
  experience_level: "Mid-Level",
  company_name: "",
  job_description: "",
  job_post_url: "",
  resume_text: "",
  extra_context: "",
  meeting_type: "Interview",
  interview_language: "en"
};

export const meetingTypes = [
  "Interview",
  "Business Meeting",
  "Client / Support Call",
  "Presentation / Workshop",
  "Casual Conversation",
  "Brainstorming / Ideation",
  "General"
];

export const languageOptions = [
  { value: "en", label: "English" },
  { value: "es", label: "Spanish" },
  { value: "fr", label: "French" },
  { value: "de", label: "German" },
  { value: "ja", label: "Japanese" },
  { value: "zh", label: "Chinese (Simplified)" },
  { value: "hi", label: "Hindi" },
  { value: "pt", label: "Portuguese" },
  { value: "ar", label: "Arabic" },
  { value: "ko", label: "Korean" },
  { value: "it", label: "Italian" },
  { value: "nl", label: "Dutch" },
  { value: "ru", label: "Russian" },
  { value: "tr", label: "Turkish" },
  { value: "pl", label: "Polish" },
  { value: "sv", label: "Swedish" },
  { value: "da", label: "Danish" },
  { value: "no", label: "Norwegian" },
  { value: "fi", label: "Finnish" },
  { value: "bn", label: "Bengali" }
];
