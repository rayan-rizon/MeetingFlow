import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { BasicSyncUpgrade } from "@/components/app/basic-sync-upgrade";
import { PageHead } from "@/components/console/kit";
import { getBasicSyncPageData } from "@/lib/basic-sync-page";
import { newSyncProfile } from "@/lib/basic-sync";
import { ProfilesSyncEditor } from "../profiles-sync-editor";

export const metadata: Metadata = {
  title: "New profile",
  robots: { index: false, follow: false },
};

export default async function NewProfilePage({
  searchParams,
}: {
  searchParams: Promise<{ duplicate?: string }>;
}) {
  const duplicateId = (await searchParams).duplicate;
  if (duplicateId && !/^[0-9a-f-]{36}$/i.test(duplicateId)) notFound();

  const data = await getBasicSyncPageData("/dashboard/profiles/new");
  if (!data.paid) return <BasicSyncUpgrade />;

  const source = duplicateId
    ? data.rows.find(
        (row) => row.record_key === `profile:${duplicateId}` && !row.deleted,
      )
    : null;
  if (duplicateId && !source) notFound();

  const initialDraft = source
    ? {
        ...structuredClone(source.payload),
        id: crypto.randomUUID(),
        profileName: `Copy of ${source.payload.profileName || "Untitled profile"}`,
      }
    : newSyncProfile(crypto.randomUUID());

  return (
    <div className="mf-stagger max-w-5xl space-y-5">
      <ProfilesSyncEditor
        heading={
          <PageHead
            eyebrow="Profiles"
            title={source ? "Duplicate profile" : "Create a profile"}
            description="Add the role and context you want Meeting Flow to use for this profile."
          />
        }
        key={`${data.userId}:${initialDraft.id}`}
        userId={data.userId}
        initialRows={data.rows}
        initialError={data.error}
        mode="editor"
        initialDraft={initialDraft}
      />
    </div>
  );
}
