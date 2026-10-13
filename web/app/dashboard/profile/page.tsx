import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { PageHead } from "@/components/console/kit";
import { displayName, getAccountSnapshot, initialsFor } from "@/lib/account";
import { AccountForm } from "./account-form";
import { PurchasePreferences } from "./purchase-preferences";
import { createClient } from "@/lib/supabase/server";
import { requireSupabaseData } from "@/lib/supabase/result";

export const metadata: Metadata = {
  title: "Account",
  robots: { index: false, follow: false },
};

export default async function ProfilePage() {
  const snapshot = await getAccountSnapshot();
  if (!snapshot) redirect("/sign-in?next=/dashboard/profile");

  const { user } = snapshot;
  const db = await createClient();
  const preferences = requireSupabaseData(await db.from("purchase_tracking_preferences")
    .select("analytics,marketing").eq("user_id", user.id).maybeSingle(), "load purchase measurement preferences");

  return (
    <div className="mf-stagger max-w-3xl space-y-4">
      <PageHead
        eyebrow="Settings"
        title="Account"
        description="Your identity, password and the controls for closing the account."
      />
      <AccountForm
        initialName={displayName(user)}
        email={user.email ?? ""}
        emailVerified={Boolean(user.email_confirmed_at)}
        initials={initialsFor(user)}
      />
      <PurchasePreferences initialAnalytics={preferences?.analytics ?? false} initialMarketing={preferences?.marketing ?? false} />
    </div>
  );
}
