import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { emptySetupProfile, languageOptions, meetingTypes } from "@/lib/types";

export async function PUT(request: Request) {
  const supabase = await createClient();
  const {
    data: { user }
  } = await supabase.auth.getUser();

  if (!user) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  const body = (await request.json()) as Partial<typeof emptySetupProfile>;
  const allowedLanguages = new Set(languageOptions.map((item) => item.value));
  const allowedMeetingTypes = new Set(meetingTypes);

  const payload = {
    user_id: user.id,
    role: (body.role ?? emptySetupProfile.role).trim(),
    experience_level: (body.experience_level ?? emptySetupProfile.experience_level).trim(),
    company_name: (body.company_name ?? "").trim(),
    job_description: (body.job_description ?? "").trim(),
    job_post_url: (body.job_post_url ?? "").trim(),
    resume_text: (body.resume_text ?? "").trim(),
    extra_context: (body.extra_context ?? "").trim(),
    meeting_type: allowedMeetingTypes.has(body.meeting_type ?? "")
      ? body.meeting_type
      : emptySetupProfile.meeting_type,
    interview_language: allowedLanguages.has(body.interview_language ?? "")
      ? body.interview_language
      : emptySetupProfile.interview_language
  };

  if (!payload.role || !payload.experience_level) {
    return NextResponse.json(
      { error: "Role and experience level are required." },
      { status: 400 }
    );
  }

  const { error } = await supabase.from("user_setup_profiles").upsert(payload, {
    onConflict: "user_id"
  });

  if (error) {
    return NextResponse.json({ error: error.message }, { status: 500 });
  }

  return NextResponse.json({ ok: true });
}
