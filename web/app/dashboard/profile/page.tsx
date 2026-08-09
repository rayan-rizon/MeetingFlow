import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { SectionHeader } from "@/components/ui/primitives";
import { displayName, getAccountSnapshot, initialsFor } from "@/lib/account";
import { AccountForm } from "./account-form";

export const metadata: Metadata = {
  title: "Account",
  robots: { index: false, follow: false },
};

export default async function ProfilePage() {
  const snapshot = await getAccountSnapshot();
  if (!snapshot) redirect("/sign-in?next=/dashboard/profile");

  const { user } = snapshot;

  return (
    <div className="max-w-3xl space-y-6">
      <SectionHeader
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
    </div>
  );
}
