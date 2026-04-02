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
    <div className="space-y-4">
      <div className="max-w-2xl space-y-1">
        <p className="text-[9px] font-black uppercase tracking-[0.2em] text-ember-400">
          Setup Profile
        </p>
        <h2 className="font-display font-medium text-2xl tracking-tight text-white">
          Meeting Context Configuration
        </h2>
        <p className="text-[13px] leading-relaxed text-slate-400">
          Sync your professional role, company, and goals to customize the intelligence layer. 
          This profile tailors the insights extracted by the native AI during interviews or calls.
        </p>
      </div>
      <SetupForm initialProfile={{ ...emptySetupProfile, ...data }} />
    </div>
  );
}
