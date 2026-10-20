import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { BasicSyncUpgrade } from "@/components/app/basic-sync-upgrade";
import { PageHead } from "@/components/console/kit";
import { getBasicSyncPageData } from "@/lib/basic-sync-page";
import { ProfilesSyncEditor } from "../profiles-sync-editor";

export const metadata: Metadata = {
  title: "Edit profile",
  robots: { index: false, follow: false },
};

export default async function EditProfilePage({
  params,
}: {
  params: Promise<{ profileId: string }>;
}) {
  const { profileId } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(profileId)) notFound();

  const data = await getBasicSyncPageData(`/dashboard/profiles/${profileId}`);
  if (!data.paid) return <BasicSyncUpgrade />;

  const profileKey = `profile:${profileId}`;
  const profile = data.rows.find(
    (row) => row.record_key === profileKey && !row.deleted,
  );
  if (!profile) notFound();

  return (
    <div className="mf-stagger max-w-5xl space-y-5">
      <ProfilesSyncEditor
        heading={
          <PageHead
            eyebrow="Profiles"
            title={String(profile.payload.profileName || "Edit profile")}
            description="Update the context and response style used for this role."
          />
        }
        key={`${data.userId}:${profileKey}:${profile.revision}`}
        userId={data.userId}
        initialRows={data.rows}
        initialError={data.error}
        mode="editor"
        profileKey={profileKey}
      />
    </div>
  );
}
