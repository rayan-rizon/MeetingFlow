import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { SectionHeader } from "@/components/ui/primitives";
import { getAccountSnapshot } from "@/lib/account";
import { createClient } from "@/lib/supabase/server";
import {
  ContextProfileForm,
  type ContextProfile,
} from "./context-profile-form";

export const metadata: Metadata = {
  title: "Context profile",
  robots: { index: false, follow: false },
};

const EMPTY: ContextProfile = {
  role: "Software Engineer",
  experience_level: "Mid-Level",
  company_name: "",
  job_description: "",
  job_post_url: "",
  resume_text: "",
  extra_context: "",
  meeting_type: "Interview",
  interview_language: "en",
};

export default async function SetupPage() {
  const snapshot = await getAccountSnapshot();
  if (!snapshot) redirect("/sign-in?next=/dashboard/setup");

  const supabase = await createClient();
  const { data } = await supabase
    .from("user_setup_profiles")
    .select(
      "role,experience_level,company_name,job_description,job_post_url,resume_text,extra_context,meeting_type,interview_language",
    )
    .eq("user_id", snapshot.user.id)
    .maybeSingle();

  const profile: ContextProfile = { ...EMPTY, ...(data ?? {}) };

  return (
    <div className="space-y-6">
      <SectionHeader
        eyebrow="Configuration"
        title="Context profile"
        description="Everything the assistant knows about you before a meeting starts. The desktop app pulls this profile at the start of each session."
      />
      <ContextProfileForm profile={profile} />
    </div>
  );
}
