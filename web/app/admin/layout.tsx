import type { Metadata } from "next";
import { AdminShell } from "@/components/admin/admin-shell";
import { AdminNotProvisionedError, requireAdmin, type AdminSession } from "@/lib/admin";
import { AdminSetupNotice } from "./setup-notice";

export const metadata: Metadata = {
  title: { default: "Admin", template: "%s | Admin" },
  robots: { index: false, follow: false },
};

async function loadSession(): Promise<AdminSession | null> {
  try {
    return await requireAdmin();
  } catch (error) {
    if (error instanceof AdminNotProvisionedError) {
      console.error("[admin] ADMIN_SETUP_REQUIRED: check role table and admin migrations");
      return null;
    }
    throw error;
  }
}

export default async function AdminLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  const session = await loadSession();

  if (!session) {
    return <AdminSetupNotice />;
  }

  return (
    <AdminShell userId={session.userId} email={session.email} role={session.role}>
      {children}
    </AdminShell>
  );
}
