import type { Metadata } from "next";
import { BasicSyncUpgrade } from "@/components/app/basic-sync-upgrade";
import { PageHead } from "@/components/console/kit";
import { getBasicSyncPageData } from "@/lib/basic-sync-page";
import { ProfilesSyncEditor } from "./profiles-sync-editor";

export const metadata: Metadata = {
  title: "Profiles",
  robots: { index: false, follow: false },
};

export default async function ProfilesPage() {
  const data = await getBasicSyncPageData("/dashboard/profiles");
  return (
    <div className="mf-stagger max-w-5xl space-y-5">
      <PageHead
        eyebrow="Workspace"
        title="Interview profiles"
        description="Prepare role-specific context once, then keep it ready across your devices."
      />
      {data.paid ? (
        <ProfilesSyncEditor
          key={data.userId}
          userId={data.userId}
          allowedModels={data.allowedModels}
          initialRows={data.rows}
          initialError={data.error}
          mode="profiles"
        />
      ) : (
        <BasicSyncUpgrade />
      )}
    </div>
  );
}
