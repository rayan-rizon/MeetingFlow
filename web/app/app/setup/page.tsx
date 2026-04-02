import { SetupForm } from "@/components/app/setup-form";
import { createClient } from "@/lib/supabase/server";
import { emptySetupProfile } from "@/lib/types";

export default async function SetupPage() {
  const supabase = await createClient();
  const { data } = await supabase
    .from("user_setup_profiles")
    .select(
      "role,experience_level,company_name,job_description,job_post_url,resume_text,extra_context,meeting_type,interview_language"
    )
    .maybeSingle();

  return (
    <div className="space-y-6">
      <div className="max-w-3xl space-y-3">
        <p className="text-xs font-semibold uppercase tracking-[0.3em] text-ember-300">
          Setup Profile
        </p>
        <h2 className="font-display text-4xl tracking-tight text-white">
          Save the context that actually changes answer quality.
        </h2>
        <p className="text-base leading-8 text-slate-300">
          This release syncs one setup profile per user. It is intentionally
          narrow and aligned to the native app’s existing interview setup model.
        </p>
      </div>
      <SetupForm initialProfile={{ ...emptySetupProfile, ...data }} />
    </div>
  );
}
