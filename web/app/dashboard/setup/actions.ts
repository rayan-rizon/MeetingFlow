"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { MEETING_TYPES } from "./constants";

export type ContextProfileState = {
  status: "idle" | "success" | "error";
  message: string;
};

/** Resume text is the largest field; cap it so a paste cannot blow up the row. */
const MAX_RESUME = 20_000;
const MAX_TEXT = 8_000;

function text(form: FormData, key: string, max = MAX_TEXT): string {
  const value = form.get(key);
  return typeof value === "string" ? value.trim().slice(0, max) : "";
}

export async function saveContextProfile(
  _prev: ContextProfileState,
  formData: FormData,
): Promise<ContextProfileState> {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();

  if (!user) {
    return { status: "error", message: "Your session expired. Sign in again." };
  }

  const meetingType = text(formData, "meeting_type", 64);
  if (!MEETING_TYPES.includes(meetingType as (typeof MEETING_TYPES)[number])) {
    return { status: "error", message: "Pick a valid meeting type." };
  }

  const jobPostUrl = text(formData, "job_post_url", 500);
  if (jobPostUrl && !/^https?:\/\//i.test(jobPostUrl)) {
    return {
      status: "error",
      message: "The job post link must start with http:// or https://",
    };
  }

  const { error } = await supabase.from("user_setup_profiles").upsert(
    {
      user_id: user.id,
      role: text(formData, "role", 160) || "Software Engineer",
      experience_level: text(formData, "experience_level", 64) || "Mid-Level",
      company_name: text(formData, "company_name", 160),
      job_description: text(formData, "job_description"),
      job_post_url: jobPostUrl,
      resume_text: text(formData, "resume_text", MAX_RESUME),
      extra_context: text(formData, "extra_context"),
      meeting_type: meetingType,
      interview_language: text(formData, "interview_language", 8) || "en",
      updated_at: new Date().toISOString(),
    },
    { onConflict: "user_id" },
  );

  if (error) {
    return {
      status: "error",
      message: error.message || "Could not save your context profile.",
    };
  }

  revalidatePath("/dashboard/setup");
  revalidatePath("/dashboard");

  return { status: "success", message: "Context profile saved." };
}
